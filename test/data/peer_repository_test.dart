import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/peer_repository.dart';

void main() {
  late AppDatabase db;
  late PeerRepository peers;
  var now = 1000;

  setUp(() {
    now = 1000;
    db = AppDatabase.memory();
    peers = PeerRepository(db, nowMillis: () => now);
  });
  tearDown(() => db.close());

  Future<void> saveB({String fp = 'fp-b', String name = 'PC'}) =>
      peers.savePeer(
          deviceId: 'dev-b',
          name: name,
          certDer: Uint8List.fromList([1, 2, 3]),
          certFingerprint: fp);

  test('save, find by id and fingerprint, no change rows', () async {
    await saveB();
    final p = (await peers.peer('dev-b'))!;
    expect(p.name, 'PC');
    expect(p.lastSyncedSeqFromThem, 0);
    expect(p.pausedReason, isNull);
    expect((await peers.peerByFingerprint('fp-b'))!.deviceId, 'dev-b');
    expect(await db.select(db.changes).get(), isEmpty);
  });

  test('re-pair keeps progress for the same cert, resets it for a new one',
      () async {
    await saveB();
    await peers.setLastSyncedSeq('dev-b', 42);
    await saveB(name: 'Office PC');
    var p = (await peers.peer('dev-b'))!;
    expect(p.name, 'Office PC');
    expect(p.lastSyncedSeqFromThem, 42);
    await saveB(fp: 'fp-b2');
    p = (await peers.peer('dev-b'))!;
    expect(p.certFingerprint, 'fp-b2');
    expect(p.lastSyncedSeqFromThem, 0);
  });

  test('markSeen, pause and resume', () async {
    await saveB();
    now = 5000;
    await peers.markSeen('dev-b', '192.168.1.20:4433');
    await peers.pause('dev-b', 'bulk_delete', pendingDeletes: 120);
    var p = (await peers.peer('dev-b'))!;
    expect(p.lastSeen, 5000);
    expect(p.lastHost, '192.168.1.20:4433');
    expect(p.pausedReason, 'bulk_delete');
    expect(p.pendingDeletes, 120);
    await peers.resume('dev-b');
    p = (await peers.peer('dev-b'))!;
    expect(p.pausedReason, isNull);
    expect(p.pendingDeletes, 0);
  });

  test('removePeer deletes the row', () async {
    await saveB();
    await peers.removePeer('dev-b');
    expect(await peers.peer('dev-b'), isNull);
  });

  test('two peers cannot share a certificate fingerprint', () async {
    await saveB();
    await expectLater(
        peers.savePeer(
            deviceId: 'dev-c',
            name: 'Other',
            certDer: Uint8List(0),
            certFingerprint: 'fp-b'),
        throwsA(anything));
  });

  test('the sync log keeps only the newest rows', () async {
    for (var i = 0; i < kSyncLogKeep + 5; i++) {
      await peers.log(SyncLogKind.received, 'batch $i', peerId: 'dev-b');
    }
    final rows = await db.select(db.syncLog).get();
    expect(rows, hasLength(kSyncLogKeep));
    final newest = await peers.watchLog(limit: 1).first;
    expect(newest.single.summary, 'batch ${kSyncLogKeep + 4}');
    expect(newest.single.kind, SyncLogKind.received);
  });
}
