import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/core/ids.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  var now = 1000;

  setUp(() {
    now = 1000;
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-a', nowMillis: () => now),
        deviceId: 'dev-a', nowMillis: () => now);
  });
  tearDown(() => db.close());

  NewTrack sample() => NewTrack(
      contentHash: 'a' * 64,
      title: 'Song',
      artist: 'Art',
      album: 'Alb',
      fileExt: 'mp3',
      fileSize: 10,
      durationMs: 1000);

  test('createTrack uses deterministic id and writes one change', () async {
    final t = await repo.createTrack(sample());
    expect(t.id, trackIdForHash('a' * 64));
    final changes = await db.select(db.changes).get();
    expect(changes, hasLength(1));
    expect(changes.single.entity, 'tracks');
    expect(changes.single.entityId, t.id);
    expect(changes.single.hlc, t.hlc);
    expect(changes.single.originDevice, 'dev-a');
  });

  test('same content on two devices yields the same track id', () async {
    final db2 = AppDatabase.memory();
    final repo2 = LibraryRepository(db2, HlcClock('dev-b', nowMillis: () => now),
        deviceId: 'dev-b');
    expect((await repo.createTrack(sample())).id,
        (await repo2.createTrack(sample())).id);
    await db2.close();
  });

  test('createTrack on a live track returns it unchanged', () async {
    final t = await repo.createTrack(sample());
    final again = await repo.createTrack(sample());
    expect(again.hlc, t.hlc);
    expect(await db.select(db.changes).get(), hasLength(1));
  });

  test('updateTrackTags bumps only tagsHlc; change row compacted with higher seq',
      () async {
    final t = await repo.createTrack(sample());
    final seq1 = (await db.select(db.changes).getSingle()).seq;
    now = 2000;
    final u = await repo.updateTrackTags(t.id, title: 'New');
    expect(u.title, 'New');
    expect(u.artist, 'Art');
    expect(Hlc.parse(u.tagsHlc).compareTo(Hlc.parse(t.tagsHlc)), greaterThan(0));
    expect(u.hlc, t.hlc);
    final changes = await db.select(db.changes).get();
    expect(changes, hasLength(1));
    expect(changes.single.seq, greaterThan(seq1));
    expect(changes.single.hlc, u.tagsHlc);
  });

  test('saving position does not touch favorite group', () async {
    final t = await repo.createTrack(sample());
    await repo.setFavorite(t.id, true);
    final fav1 = (await repo.statsFor(t.id))!.favoriteHlc;
    now = 5000;
    await repo.savePosition(t.id, 42000);
    final s = (await repo.statsFor(t.id))!;
    expect(s.favorite, isTrue);
    expect(s.favoriteHlc, fav1);
    expect(s.positionMs, 42000);
  });

  test('deleteTrack tombstones (row kept) and hides from queries', () async {
    final t = await repo.createTrack(sample());
    await repo.deleteTrack(t.id);
    expect((await repo.trackById(t.id))!.deleted, isTrue);
    expect(await repo.watchTracks().first, isEmpty);
  });

  test('re-creating a tombstoned track revives the same row', () async {
    final t = await repo.createTrack(sample());
    await repo.deleteTrack(t.id);
    now = 3000;
    final r = await repo.createTrack(sample());
    expect(r.id, t.id);
    expect(r.deleted, isFalse);
    expect(Hlc.parse(r.hlc).compareTo(Hlc.parse(t.hlc)), greaterThan(0));
  });

  test('findLiveTrackByHash ignores tombstones', () async {
    final t = await repo.createTrack(sample());
    expect((await repo.findLiveTrackByHash('a' * 64))!.id, t.id);
    await repo.deleteTrack(t.id);
    expect(await repo.findLiveTrackByHash('a' * 64), isNull);
  });

  test('incrementPlayCount sums per-device rows', () async {
    final t = await repo.createTrack(sample());
    await repo.incrementPlayCount(t.id);
    await repo.incrementPlayCount(t.id);
    expect(await repo.playCount(t.id), 2);
  });

  test('missing track throws and writes nothing', () async {
    await expectLater(
        repo.updateTrackTags('missing', title: 'x'), throwsA(isA<StateError>()));
    expect(await db.select(db.changes).get(), isEmpty);
  });

  test('failure after entity write rolls back both (atomicity)', () async {
    final t = await repo.createTrack(sample());
    repo.debugFailNextChangeInsert = true;
    await expectLater(repo.updateTrackTags(t.id, title: 'Boom'), throwsA(anything));
    expect((await repo.trackById(t.id))!.title, 'Song');
    expect(await db.select(db.changes).get(), hasLength(1));
  });

  test('clock is seeded from max persisted hlc (strictly greater after restart)',
      () async {
    final t = await repo.createTrack(sample());
    final clock2 = HlcClock('dev-a', nowMillis: () => 1);
    await LibraryRepository.seedClock(db, clock2);
    expect(clock2.send().compareTo(Hlc.parse(t.tagsHlc)), greaterThan(0));
  });

  test('search is case-insensitive and escapes LIKE wildcards', () async {
    await repo.createTrack(sample());
    expect(await repo.watchTracks(search: 'sOnG').first, hasLength(1));
    expect(await repo.watchTracks(search: '%').first, isEmpty);
  });

  test('playlists: add, reorder, remove, hide deleted tracks', () async {
    final a = await repo.createTrack(sample());
    final b = await repo.createTrack(NewTrack(
        contentHash: 'b' * 64, title: 'B', fileExt: 'mp3', fileSize: 1));
    final c = await repo.createTrack(NewTrack(
        contentHash: 'c' * 64, title: 'C', fileExt: 'mp3', fileSize: 1));
    final pl = await repo.createPlaylist('Mix');
    await repo.addToPlaylist(pl.id, a.id);
    await repo.addToPlaylist(pl.id, b.id);
    final ic = await repo.addToPlaylist(pl.id, c.id);
    await repo.movePlaylistItem(pl.id, ic.id, 0);
    var entries = await repo.watchPlaylistTracks(pl.id).first;
    expect(entries.map((e) => e.track.title), ['C', 'Song', 'B']);
    await repo.deleteTrack(b.id);
    entries = await repo.watchPlaylistTracks(pl.id).first;
    expect(entries.map((e) => e.track.title), ['C', 'Song']);
    await repo.removePlaylistItem(entries.first.item.id);
    entries = await repo.watchPlaylistTracks(pl.id).first;
    expect(entries.map((e) => e.track.title), ['Song']);
  });

  test('50k tracks: browse and search stay within budget', () async {
    await repo.debugBulkInsertTracks(50000);
    final ci = Platform.environment['CI'] == 'true';
    final sw = Stopwatch()..start();
    final all = await repo.watchTracks().first;
    expect(all, hasLength(50000));
    // Debug-mode (JIT) budget; release builds are several times faster.
    expect(sw.elapsedMilliseconds, lessThan(ci ? 6000 : 3000));
    sw.reset();
    final hits = await repo.watchTracks(search: 'artist 123').first;
    expect(hits, isNotEmpty);
    expect(sw.elapsedMilliseconds, lessThan(ci ? 1500 : 500));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
