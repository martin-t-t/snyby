import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/download_queue.dart';
import 'package:snyby/download/youtube_downloader.dart';

/// Scripted downloads: each song waits for its gate, then succeeds or
/// throws what [outcomes] says.
class FakeDownloader implements SongDownloader {
  final gates = <String, Completer<void>>{};
  final outcomes = <String, List<DownloadException?>>{};
  final started = <String>[];
  bool autoOpen = true;

  @override
  Future<File> fetch(WantedSong song, Directory jobDir,
      {void Function(DownloadProgress progress)? onProgress,
      Future<void>? cancel}) async {
    started.add(song.title);
    await jobDir.create(recursive: true);
    onProgress?.call(const DownloadProgress(50, 100));
    final gate = gates.putIfAbsent(song.title, Completer<void>.new);
    if (autoOpen && !gate.isCompleted) gate.complete();
    final stop = Completer<void>();
    unawaited(cancel?.then((_) {
      if (!stop.isCompleted) stop.complete();
    }));
    await Future.any([gate.future, stop.future]);
    if (stop.isCompleted) {
      throw DownloadException(DownloadErrorKind.cancelled, 'cancelled');
    }
    final list = outcomes[song.title];
    final e = list == null || list.isEmpty ? null : list.removeAt(0);
    if (e != null) throw e;
    final f = File(p.join(jobDir.path, '${song.title}.opus'));
    await f.writeAsString('audio of ${song.title}');
    return f;
  }

  void open(String title) =>
      gates.putIfAbsent(title, Completer<void>.new).complete();
}

class FakeImporter implements SongImporter {
  FakeImporter(this.repo);
  final LibraryRepository repo;
  final imported = <String>[];

  @override
  Future<String> importDownloaded(File file) async {
    final text = await file.readAsString();
    imported.add(text);
    final t = await repo.createTrack(NewTrack(
        contentHash: sha256.convert(utf8.encode(text)).toString(),
        title: p.basenameWithoutExtension(file.path),
        fileExt: 'opus',
        fileSize: text.length));
    return t.id;
  }
}

DownloadException _e(DownloadErrorKind k) => DownloadException(k, k.name);

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late FakeDownloader dl;
  late FakeImporter imp;
  late DownloadQueue q;
  late DateTime now;

  DownloadQueue queue({int concurrency = 2}) => DownloadQueue(
        repo: repo,
        downloader: dl,
        importer: imp,
        jobsRoot: Directory(p.join(tmp.path, 'jobs')),
        concurrency: concurrency,
        startGap: Duration.zero,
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
    dl.outcomes['Flaky'] = List.filled(3, _e(DownloadErrorKind.failed));
    await q.start();
    await until(() async => await stateOf(w) == WantedState.notFound);
    expect(dl.started, ['Flaky', 'Flaky', 'Flaky']);

    await q.retry(w.id);
    await until(() async => await stateOf(w) == WantedState.resolved);
  });

  test('a bot check pauses everything with growing back-off', () async {
    final w = await want('Song');
    dl.outcomes['Song'] = List.filled(4, _e(DownloadErrorKind.botCheck));
    await q.start();
    await until(() => q.state.pausedUntil != null);
    expect(q.state.pausedUntil, now.add(const Duration(minutes: 10)));
    expect(await stateOf(w), WantedState.wanted);

    await q.pump(); // still paused: nothing starts
    expect(dl.started, hasLength(1));

    for (final wait in const [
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
    await until(() async => await stateOf(w) == WantedState.resolved);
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
}
