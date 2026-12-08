import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

const _hour = 3600 * 1000;

void main() {
  // A deletes, B receives. Both clocks share [now].
  var now = 1000;
  late AppDatabase dbA;
  late AppDatabase dbB;
  late LibraryRepository a;
  late Merger b;
  var watermark = 0;
  final ids = <String>[];

  /// What B's sync loop will do: pull A's changes after the watermark and
  /// advance it only when the page was applied.
  Future<MergeResult> pull() async {
    final rows = [
      for (final c in await dbA.select(dbA.changes).get()
        ..sort((x, y) => x.seq.compareTo(y.seq)))
        if (c.seq > watermark) ChangeRow.fromChange(c),
    ];
    final r = await b.apply(rows, fromPeer: 'dev-a');
    if (!r.paused && rows.isNotEmpty) watermark = rows.last.seq;
    return r;
  }

  Future<int> liveOnB() async =>
      (await (dbB.select(dbB.tracks)..where((t) => t.deleted.equals(false)))
              .get())
          .length;

  Future<void> deleteOnA(int from, int count) async {
    now += 1000;
    for (final id in ids.sublist(from, from + count)) {
      await a.deleteTrack(id);
    }
  }

  setUp(() async {
    now = 1000;
    watermark = 0;
    ids.clear();
    dbA = AppDatabase.memory();
    dbB = AppDatabase.memory();
    a = LibraryRepository(dbA, HlcClock('dev-a', nowMillis: () => now),
        deviceId: 'dev-a', nowMillis: () => now);
    b = Merger(dbB, HlcClock('dev-b', nowMillis: () => now),
        nowMillis: () => now);
    await b.peers.savePeer(
        deviceId: 'dev-a',
        name: 'PC',
        certDer: Uint8List(0),
        certFingerprint: 'fp-a');
    for (var i = 0; i < 120; i++) {
      final t = await a.createTrack(NewTrack(
          contentHash: i.toRadixString(16).padLeft(64, '0'),
          title: 'T$i',
          fileExt: 'mp3',
          fileSize: 1));
      ids.add(t.id);
    }
    await pull();
  });
  tearDown(() async {
    await dbA.close();
    await dbB.close();
  });

  test('up to 50 deletions in 24 h apply without asking', () async {
    await deleteOnA(0, 50);
    final r = await pull();
    expect(r.paused, isFalse);
    expect(r.tombstones, 50);
    expect(await liveOnB(), 70);
  });

  test('a page taking the count above 50 is held and the peer paused',
      () async {
    await deleteOnA(0, 51);
    final before = watermark;
    final r = await pull();
    expect(r.paused, isTrue);
    expect(r.blockedDeletes, 51);
    expect(await liveOnB(), 120); // nothing applied
    expect(watermark, before);
    final peer = (await b.peers.peer('dev-a'))!;
    expect(peer.pausedReason, PauseReason.bulkDelete);
    expect(peer.pendingDeletes, 51);

    // Still paused on the next round, even for harmless changes.
    now += 1000;
    await a.updateTrackTags(ids[100], title: 'Renamed');
    expect((await pull()).paused, isTrue);
  });

  test('the window is rolling: 30 + 30 within 24 h trips, after 24 h not',
      () async {
    await deleteOnA(0, 30);
    expect((await pull()).paused, isFalse);
    now += 2 * _hour;
    await deleteOnA(30, 30);
    expect((await pull()).blockedDeletes, 30);

    // Same situation, but the second batch comes a day later.
    await b.approveDeletes('dev-a');
    await pull();
    now += 25 * _hour;
    await deleteOnA(60, 30);
    final r = await pull();
    expect(r.paused, isFalse);
    expect(r.tombstones, 30);
  });

  test('approving applies the deletions and resumes sync', () async {
    await deleteOnA(0, 60);
    await pull();
    await b.approveDeletes('dev-a');
    final r = await pull();
    expect(r.paused, isFalse);
    expect(r.tombstones, 60);
    expect(await liveOnB(), 60);
    final peer = (await b.peers.peer('dev-a'))!;
    expect(peer.pausedReason, isNull);
    expect(peer.pendingDeletes, 0);

    // Approved deletions do not count against the next ones.
    await deleteOnA(60, 10);
    expect((await pull()).paused, isFalse);
  });

  test('rejecting keeps sync with that peer paused', () async {
    await deleteOnA(0, 60);
    await pull();
    await b.rejectDeletes('dev-a');
    final r = await pull();
    expect(r.paused, isTrue);
    expect(await liveOnB(), 120);
    final peer = (await b.peers.peer('dev-a'))!;
    expect(peer.pausedReason, PauseReason.bulkDeleteRejected);
    expect(peer.pendingDeletes, 60);
  });

  test('deletions from another peer have their own window', () async {
    await deleteOnA(0, 40);
    await pull();
    final count = await b.peers
        .deletionsSince('dev-other', now - Merger.bulkDeleteWindow.inMilliseconds);
    expect(count, 0);
    expect(
        await b.peers.deletionsSince(
            'dev-a', now - Merger.bulkDeleteWindow.inMilliseconds),
        40);
  });

  test('tombstones for rows B never had are not counted', () async {
    // 60 tracks created and deleted on A before B ever syncs them.
    for (var i = 200; i < 260; i++) {
      final t = await a.createTrack(NewTrack(
          contentHash: i.toRadixString(16).padLeft(64, '0'),
          title: 'Gone',
          fileExt: 'mp3',
          fileSize: 1));
      await a.deleteTrack(t.id);
    }
    final r = await pull();
    expect(r.paused, isFalse);
    expect(r.tombstones, 0);
  });
}
