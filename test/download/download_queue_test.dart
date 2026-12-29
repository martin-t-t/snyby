import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/download_queue.dart';
import 'package:snyby/download/youtube_downloader.dart';

import 'fake_queue_parts.dart';

DownloadException _e(DownloadErrorKind k) => DownloadException(k, k.name);

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late FakeDownloader dl;
  late FakeImporter imp;
  late DownloadQueue q;
  late DateTime now;

  DownloadQueue queue(
          {int concurrency = 2,
          Future<bool> Function(WantedSong song)? accept,
          bool handOffFailures = false,
          Duration failedRetry = Duration.zero}) =>
      DownloadQueue(
        repo: repo,
        downloader: dl,
        importer: imp,
        jobsRoot: Directory(p.join(tmp.path, 'jobs')),
        concurrency: concurrency,
        startGap: Duration.zero,
        accept: accept,
        handOffFailures: handOffFailures,
        failedRetry: failedRetry,
        now: () => now,
      );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_queue_');
    db = AppDatabase.memory();
    now = DateTime.utc(2026, 12, 8, 12);
    repo = LibraryRepository(db, HlcClock('pc'), deviceId: 'pc',
        nowMillis: () => now.millisecondsSinceEpoch);
    dl = FakeDownloader();
    imp = FakeImporter(repo);
    q = queue();
  });
  tearDown(() async {
    await q.dispose();
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<WantedSong> want(String title) => repo.addWanted(
      NewWanted(sourceKey: 'ytm:${title.padRight(11, '_')}', title: title));

  Future<String> stateOf(WantedSong w) async =>
      (await repo.wantedById(w.id))!.state;

  Future<void> until(FutureOr<bool> Function() ok) async {
    for (var i = 0; i < 200; i++) {
      if (await ok()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('condition never met');
  }

  test('a wanted song is downloaded, imported and resolved', () async {
    final pl = await repo.createPlaylist('Mix');
    final w = await want('One');
    await repo.addWantedToPlaylist(pl.id, w.id);
    await q.start();
    await until(() async => await stateOf(w) == WantedState.resolved);
    final tracks = await repo.watchPlaylistTracks(pl.id).first;
    expect(tracks.single.track.title, 'One');
    expect(imp.imported, ['audio of One']);
    await until(() => q.state.active.isEmpty);
    expect(Directory(p.join(tmp.path, 'jobs', w.id)).existsSync(), isFalse);
  });

  test('a queue that will try again by itself says it is waiting', () async {
    q = queue(failedRetry: const Duration(minutes: 5));
    dl.outcomes['One'] = [_e(DownloadErrorKind.failed)];
    await want('One');
    await q.start();
    await until(() => q.state.active.isEmpty && q.state.waiting);
    await q.stop();
  });

  test('each song downloaded is told, with its track (its cover)', () async {
    final told = <(String, String)>[];
    q.onDownloaded = (song, trackId) => told.add((song.id, trackId));
    final w = await want('One');
    await q.start();
    await until(() async => await stateOf(w) == WantedState.resolved);
    await until(() => told.isNotEmpty);
    expect(told.single, (w.id, (await repo.wantedById(w.id))!.resolvedTrackId));
  });

  test('a failing listener never fails the download', () async {
    q.onDownloaded = (_, _) => throw StateError('boom');
    final w = await want('One');
    await q.start();
    await until(() async => await stateOf(w) == WantedState.resolved);
    await until(() => q.state.active.isEmpty);
    expect(dl.started, ['One']);
    // Not counted as a failure.
    expect(await repo.pref('download_failures'), isNull);
  });

  test('two at a time, oldest first', () async {
    dl.autoOpen = false;
    final a = await want('A');
    now = now.add(const Duration(seconds: 1));
    await want('B');
    now = now.add(const Duration(seconds: 1));
    final c = await want('C');
    await q.start();
    await until(() => dl.started.length == 2);
    expect(dl.started, ['A', 'B']);
    expect(q.state.active, hasLength(2));
    expect((await repo.wantedById(a.id))!.claimedBy, 'pc');
    expect(await stateOf(c), WantedState.wanted);
    dl.open('A');
    await until(() => dl.started.length == 3);
    expect(dl.started.last, 'C');
  });

  test('an unavailable song is not found at once', () async {
    final w = await want('Gone');
    dl.outcomes['Gone'] = [_e(DownloadErrorKind.unavailable)];
    await q.start();
    await until(() async => await stateOf(w) == WantedState.notFound);
    expect(dl.started, ['Gone']);
    expect((await repo.wantedById(w.id))!.claimedBy, isNull);
  });

  test('other failures retry; the third one makes it not found', () async {
    final w = await want('Flaky');
    dl.outcomes['Flaky'] = List.filled(3, _e(DownloadErrorKind.failed), growable: true);
    await q.start();
    await until(() async => await stateOf(w) == WantedState.notFound);
    expect(dl.started, ['Flaky', 'Flaky', 'Flaky']);

    await q.retry(w.id);
    await until(() async => await stateOf(w) == WantedState.resolved);
  });

  test('a bot check pauses everything with growing back-off', () async {
    final w = await want('Song');
    dl.outcomes['Song'] = List.filled(5, _e(DownloadErrorKind.botCheck), growable: true);
    await q.start();
    await until(() => q.state.pausedUntil != null);
    // A short first step.
    expect(q.state.pausedUntil, now.add(const Duration(minutes: 2)));
    expect(q.state.pausedFor, DownloadErrorKind.botCheck);
    expect(q.state.reason, 'botCheck');
    expect(await stateOf(w), WantedState.wanted);

    await q.pump(); // still paused: nothing starts
    expect(dl.started, hasLength(1));

    for (final wait in const [
      Duration(minutes: 2),
      Duration(minutes: 10),
      Duration(minutes: 30),
      Duration(hours: 2),
    ]) {
      now = now.add(wait);
      await q.pump();
      await until(() => dl.started.length > 1 &&
          (q.state.pausedUntil != null || q.state.needsUser) &&
          q.state.active.isEmpty);
      dl.started.clear();
      dl.started.add('x');
    }
    expect(q.state.needsUser, isTrue);
    expect(q.state.paused, isTrue);

    q.resume();
    expect(q.state.reason, isNull);
    await until(() async => await stateOf(w) == WantedState.resolved);
  });

  test('a download that works starts the back-off over', () async {
    final a = await want('A');
    dl.outcomes['A'] = [_e(DownloadErrorKind.botCheck)];
    await q.start();
    await until(() => q.state.pausedUntil != null);
    expect(q.state.pausedUntil, now.add(const Duration(minutes: 2)));

    now = now.add(const Duration(minutes: 2));
    await q.pump();
    await until(() async => await stateOf(a) == WantedState.resolved);
    expect(q.state.pausedUntil, isNull);
    expect(q.state.reason, isNull);

    // The next refusal is a first step again, not the second.
    now = now.add(const Duration(minutes: 1));
    final b = await want('B');
    dl.outcomes['B'] = [_e(DownloadErrorKind.botCheck)];
    await until(() => q.state.pausedUntil != null);
    expect(q.state.pausedUntil, now.add(const Duration(minutes: 2)));
    expect(await stateOf(b), WantedState.wanted);
  });

  test('two songs refused at once count as one bot check', () async {
    dl.autoOpen = false;
    await want('A');
    now = now.add(const Duration(seconds: 1));
    await want('B');
    dl.outcomes['A'] = [_e(DownloadErrorKind.botCheck)];
    dl.outcomes['B'] = [_e(DownloadErrorKind.botCheck)];
    await q.start();
    await until(() => dl.started.length == 2);
    now = now.add(const Duration(seconds: 5));
    final refusedAt = now;
    dl.open('A');
    await until(() => q.state.pausedUntil != null);
    now = now.add(const Duration(seconds: 5));
    dl.open('B');
    await until(() => q.state.active.isEmpty);
    expect(q.state.pausedUntil, refusedAt.add(const Duration(minutes: 2)));
  });

  test('a network error pauses briefly, and says so', () async {
    await want('Net');
    dl.outcomes['Net'] = [_e(DownloadErrorKind.network)];
    await q.start();
    await until(() => q.state.pausedUntil != null);
    expect(q.state.pausedFor, DownloadErrorKind.network);
    expect(q.state.pausedUntil, now.add(const Duration(minutes: 1)));
  });

  test('a failed song waits before it is tried again', () async {
    await q.dispose();
    q = queue(failedRetry: const Duration(minutes: 1));
    final w = await want('Flaky');
    dl.outcomes['Flaky'] = [_e(DownloadErrorKind.failed)];
    await q.start();
    await until(() async =>
        dl.started.length == 1 &&
        q.state.active.isEmpty &&
        await stateOf(w) == WantedState.wanted);
    await q.pump();
    expect(dl.started, ['Flaky']); // not straight away
    expect(q.state.paused, isFalse); // and nothing else waits for it

    now = now.add(const Duration(minutes: 1));
    await q.pump();
    await until(() async => await stateOf(w) == WantedState.resolved);
    expect(dl.started, ['Flaky', 'Flaky']);
  });

  test('cancel stops the download and removes the song and its items',
      () async {
    dl.autoOpen = false;
    final pl = await repo.createPlaylist('Mix');
    final w = await want('Long');
    await repo.addWantedToPlaylist(pl.id, w.id);
    await q.start();
    await until(() => dl.started.isNotEmpty);
    await q.cancel(w.id);
    expect((await repo.wantedById(w.id))!.deleted, isTrue);
    expect(await repo.watchPlaylistRows(pl.id).first, isEmpty);
    expect(imp.imported, isEmpty);
    expect(Directory(p.join(tmp.path, 'jobs', w.id)).existsSync(), isFalse);
  });

  test('a song removed elsewhere during its download is discarded', () async {
    dl.autoOpen = false;
    final w = await want('Racy');
    await q.start();
    await until(() => dl.started.isNotEmpty);
    await repo.removeWanted(w.id); // as if synced from another device
    dl.open('Racy');
    await until(() => q.state.active.isEmpty);
    expect(imp.imported, isEmpty);
  });

  test('after a restart: own claims resume, orphan job dirs go', () async {
    final w = await want('Half');
    await repo.setWantedState(w.id, WantedState.downloading, claimedBy: 'pc');
    final orphan = Directory(p.join(tmp.path, 'jobs', 'old-job'));
    await File(p.join(orphan.path, 'part.webm')).create(recursive: true);
    await q.start();
    await until(() async => await stateOf(w) == WantedState.resolved);
    expect(orphan.existsSync(), isFalse);
  });

  test("another device's fresh claim is left alone; a stale one is taken",
      () async {
    final w = await want('Theirs');
    await repo.setWantedState(w.id, WantedState.downloading,
        claimedBy: 'other-pc');
    await q.start();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(dl.started, isEmpty);

    now = now.add(const Duration(minutes: 31));
    await q.pump();
    await until(() async => await stateOf(w) == WantedState.resolved);
  });

  test('pause and resume', () async {
    q.pause();
    final w = await want('Later');
    await q.start();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(dl.started, isEmpty);
    expect(q.state.userPaused, isTrue);
    q.resume();
    await until(() async => await stateOf(w) == WantedState.resolved);
  });

  group('iPhone (M3b)', () {
    test('only songs it accepts are taken; the rest wait', () async {
      await q.dispose();
      q = queue(accept: (w) async => w.title != 'Skip');
      final skip = await want('Skip');
      final take = await want('Take');
      await q.start();
      await until(() async => await stateOf(take) == WantedState.resolved);
      expect(dl.started, ['Take']);
      expect(await stateOf(skip), WantedState.wanted);
      expect((await repo.wantedById(skip.id))!.claimedBy, isNull);
    });

    test('a song it cannot get is left to the PC, not "not found"',
        () async {
      await q.dispose();
      q = queue(handOffFailures: true);
      final gone = await want('Gone');
      final flaky = await want('Flaky');
      dl.outcomes['Gone'] = [_e(DownloadErrorKind.unavailable)];
      dl.outcomes['Flaky'] =
          List.filled(3, _e(DownloadErrorKind.failed), growable: true);
      await q.start();
      await until(() async => (await q.deferred()).length == 2);
      expect(await stateOf(gone), WantedState.wanted);
      expect(await stateOf(flaky), WantedState.wanted);
      expect((await repo.wantedById(gone.id))!.claimedBy, isNull);
      // Never tried again here…
      await q.pump();
      expect(dl.started.where((t) => t == 'Gone'), hasLength(1));
      // …unless asked.
      await q.retry(gone.id);
      await until(() async => await stateOf(gone) == WantedState.resolved);
      expect(await q.deferred(), {flaky.id});
    });

    test('deferred songs (a big import) are left to the PC', () async {
      dl.autoOpen = false;
      final a = await want('A');
      final b = await want('B');
      await q.defer([b.id]);
      await q.start();
      await until(() => dl.started.isNotEmpty);
      expect(dl.started, ['A']);
      // Deferring a running download stops it and frees the claim.
      await q.defer([a.id]);
      await until(() => q.state.active.isEmpty);
      await until(() async =>
          (await repo.wantedById(a.id))!.claimedBy == null);
      expect(await stateOf(a), WantedState.wanted);
      expect(dl.started, ['A']);
    });
  });
}
