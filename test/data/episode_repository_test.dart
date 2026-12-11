import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/peer_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

import 'old_schema.dart';

const _now = 1765400000000;

class Device {
  Device(this.id) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    eps = EpisodeRepository(repo, nowMillis: () => now);
    merger = Merger(db, clock, nowMillis: () => now);
  }

  final String id;
  int now = _now;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final EpisodeRepository eps;
  late final Merger merger;

  Future<List<ChangeRow>> changes() async => [
        for (final c in (await db.select(db.changes).get())
          ..sort((a, b) => a.seq.compareTo(b.seq)))
          ChangeRow.fromChange(c)
      ];

  Future<void> pull(Device from) async {
    final page = ChangeCodec.decodePage(
        ChangeCodec.encodePage(await from.changes(), nextAfter: 0, more: false),
        nowMillis: _now + 60000);
    expect(page.rejected, isEmpty, reason: '${page.rejected}');
    await merger.apply(page.changes, fromPeer: from.id);
  }
}

void main() {
  late Device pc;
  setUp(() => pc = Device('pc'));
  tearDown(() => pc.db.close());

  group('files', () {
    test('a file is recorded per device and episode, and replaced', () async {
      await pc.eps.addEpisodeFile(
          mediaId: 7, episode: 6, path: 'a.mkv', size: 10,
          source: EpisodeSource.folder);
      await pc.eps.addEpisodeFile(
          mediaId: 7, episode: 6, path: 'b.mkv', size: 20,
          source: EpisodeSource.link, releaseName: '[G] Show - 06.mkv');
      final rows = await pc.eps.watchEpisodes(7).first;
      expect(rows, hasLength(1));
      expect(rows.single.id, 'pc|7|6');
      expect(rows.single.path, 'b.mkv');
      expect(rows.single.source, 'link');
      expect((await pc.eps.fileHere(7, 6))!.size, 20);
    });

    test('removing forgets it, and the others hear of it', () async {
      final phone = Device('phone');
      addTearDown(phone.db.close);
      await pc.eps.addEpisodeFile(
          mediaId: 7, episode: 6, path: 'a.mkv', size: 10,
          source: EpisodeSource.folder);
      await phone.pull(pc);
      expect(await phone.eps.watchEpisodes(7).first, hasLength(1));
      // The phone has no file of its own for it.
      expect(await phone.eps.fileHere(7, 6), isNull);

      await pc.eps.removeEpisodeFile(7, 6);
      expect(await pc.eps.fileHere(7, 6), isNull);
      await phone.pull(pc);
      expect(await phone.eps.watchEpisodes(7).first, isEmpty);
    });

    test('filesHere filters by source and leaves other devices out', () async {
      final other = Device('pc2');
      addTearDown(other.db.close);
      await other.eps.addEpisodeFile(
          mediaId: 7, episode: 1, path: 'x.mkv', size: 1,
          source: EpisodeSource.folder);
      await pc.pull(other);
      await pc.eps.addEpisodeFile(
          mediaId: 7, episode: 2, path: 'y.mkv', size: 1,
          source: EpisodeSource.folder);
      await pc.eps.addEpisodeFile(
          mediaId: 7, episode: 3, path: 'z.mkv', size: 1,
          source: EpisodeSource.feed);
      expect([for (final f in await pc.eps.filesHere()) f.episode],
          unorderedEquals([2, 3]));
      expect(
          [
            for (final f in await pc.eps.filesHere(source: EpisodeSource.folder))
              f.episode
          ],
          [2]);
    });
  });

  group('positions', () {
    test('watched here at 90 %, and it stays watched', () async {
      var w = await pc.eps
          .savePosition(7, 6, positionMs: 600000, durationMs: 1400000);
      expect(w.watchedHere, isFalse);
      w = await pc.eps
          .savePosition(7, 6, positionMs: 1260000, durationMs: 1400000);
      expect(w.watchedHere, isTrue);
      w = await pc.eps.savePosition(7, 6, positionMs: 1000, durationMs: 1400000);
      expect(w.watchedHere, isTrue);
      expect((await pc.eps.position(7, 6))!.positionMs, 1000);
    });

    test('the ending chapter counts as watched', () async {
      final w = await pc.eps.savePosition(7, 6,
          positionMs: 1000000, durationMs: 1400000, ended: true);
      expect(w.watchedHere, isTrue);
    });

    test('the newest position wins across devices', () async {
      final phone = Device('phone');
      addTearDown(phone.db.close);
      await pc.eps.savePosition(7, 6, positionMs: 1000, durationMs: 1400000);
      await phone.pull(pc);
      phone.now = _now + 5000;
      await phone.eps
          .savePosition(7, 6, positionMs: 50000, durationMs: 1400000);
      await pc.pull(phone);
      expect((await pc.eps.position(7, 6))!.positionMs, 50000);
    });
  });

  group('watched by hand', () {
    test('marking keeps where you stopped; unmarking undoes it', () async {
      await pc.eps.savePosition(7, 6, positionMs: 60000, durationMs: 1400000);
      var w = await pc.eps.setWatched(7, 6, true);
      expect(w.watchedHere, isTrue);
      expect(w.positionMs, 60000);
      expect(w.durationMs, 1400000);
      w = await pc.eps.setWatched(7, 6, false);
      expect(w.watchedHere, isFalse);
      expect((await pc.eps.position(7, 6))!.positionMs, 60000);
    });

    test('an episode never played can be marked', () async {
      final w = await pc.eps.setWatched(7, 3, true);
      expect(w.watchedHere, isTrue);
      expect(w.positionMs, 0);
      expect(w.playedAt, _now);
      expect((await pc.eps.watchPositions(7).first).single.episode, 3);
    });

    test('a mark syncs to your other devices, and so does unmarking',
        () async {
      final phone = Device('phone');
      addTearDown(phone.db.close);
      await pc.eps.setWatched(7, 6, true);
      await phone.pull(pc);
      expect((await phone.eps.position(7, 6))!.watchedHere, isTrue);
      phone.now = _now + 5000;
      await phone.eps.setWatched(7, 6, false);
      await pc.pull(phone);
      expect((await pc.eps.position(7, 6))!.watchedHere, isFalse);
    });

    test('played to the end after unmarking: watched again', () async {
      await pc.eps.setWatched(7, 6, true);
      await pc.eps.setWatched(7, 6, false);
      final w = await pc.eps
          .savePosition(7, 6, positionMs: 1300000, durationMs: 1400000);
      expect(w.watchedHere, isTrue);
    });
  });

  group('files here', () {
    test('this device only, by show then episode, removals gone', () async {
      final other = Device('pc2');
      addTearDown(other.db.close);
      await other.eps.addEpisodeFile(
          mediaId: 1, episode: 1, path: 'o.mkv', size: 1,
          source: EpisodeSource.folder);
      await pc.pull(other);
      for (final (m, e) in [(9, 2), (3, 5), (9, 1), (3, 4)]) {
        await pc.eps.addEpisodeFile(
            mediaId: m, episode: e, path: '$m-$e.mkv', size: 1,
            source: EpisodeSource.feed);
      }
      await pc.eps.removeEpisodeFile(3, 4);
      expect([for (final f in await pc.eps.watchFilesHere().first) f.id],
          ['pc|3|5', 'pc|9|1', 'pc|9|2']);
    });
  });

  group('feeds', () {
    test('add, check, disable and remove', () async {
      final f = await pc.eps.addFeed(' My feed ', ' https://example.org/rss ');
      expect(f.name, 'My feed');
      expect(f.url, 'https://example.org/rss');
      await pc.eps.feedChecked(f.id, matches: 3);
      var all = await pc.eps.feeds();
      expect(all.single.matches, 3);
      expect(all.single.checkedAt, _now);
      expect(all.single.error, isNull);
      await pc.eps.feedChecked(f.id, matches: 0, error: 'HTTP 404');
      expect((await pc.eps.feeds()).single.error, 'HTTP 404');
      await pc.eps.setFeedEnabled(f.id, false);
      all = await pc.eps.feeds();
      expect(all.single.enabled, isFalse);
      await pc.eps.removeFeed(f.id);
      expect(await pc.eps.feeds(), isEmpty);
    });
  });

  group('requests', () {
    test('a request moves through its states and syncs', () async {
      final phone = Device('phone');
      addTearDown(phone.db.close);
      final r = await phone.eps.addRequest(
          kind: RequestKind.magnet,
          link: 'magnet:?xt=urn:btih:${'a' * 40}',
          title: 'Show - 06',
          mediaId: 7,
          episodes: [6]);
      expect(r.requestState, RequestState.waiting);
      expect(r.episodeList, [6]);
      expect(r.share, isNull);

      await pc.pull(phone);
      final waiting = await pc.eps.requestsIn({RequestState.waiting});
      expect(waiting.single.id, r.id);

      pc.now = _now + 1000;
      await pc.eps.updateRequest(r.id,
          state: RequestState.downloading,
          sizeBytes: 1000,
          doneBytes: 420,
          runBy: 'pc');
      var got = (await pc.eps.watchRequests().first).single;
      expect(got.requestState, RequestState.downloading);
      expect(got.share, closeTo(.42, 1e-9));
      expect(got.runBy, 'pc');

      await pc.eps.updateRequest(r.id,
          state: RequestState.failed, error: 'no peers');
      got = (await pc.eps.watchRequests().first).single;
      expect(got.error, 'no peers');
      expect(got.sizeBytes, 1000);
      await pc.eps.updateRequest(r.id,
          state: RequestState.waiting, clearError: true);
      got = (await pc.eps.watchRequests().first).single;
      expect(got.error, isNull);

      await phone.pull(pc);
      expect((await phone.eps.watchRequests().first).single.requestState,
          RequestState.waiting);
      await phone.eps.removeRequest(r.id);
      expect(await phone.eps.watchRequests().first, isEmpty);
    });
  });

  test('upgrading a 0.7.0 (v7) database adds the episode tables and pulls '
      'everything again from peers', () async {
    final tmp = await Directory.systemTemp.createTemp('snyby_v8_');
    addTearDown(() => tmp.delete(recursive: true));
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    final peers = PeerRepository(db);
    await peers.savePeer(
        deviceId: 'dev-b',
        name: 'Phone',
        certDer: Uint8List.fromList([1]),
        certFingerprint: 'b' * 64);
    await peers.setLastSyncedSeq('dev-b', 42);
    await downgradeToV7(db);
    await db.close();

    db = AppDatabase.file(file);
    try {
      final repo = LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a');
      final eps = EpisodeRepository(repo);
      expect(await eps.feeds(), isEmpty);
      await eps.addFeed('f', 'https://example.org/rss');
      expect(await eps.feeds(), hasLength(1));
      expect((await PeerRepository(db).peer('dev-b'))!.lastSyncedSeqFromThem,
          0);
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });
}
