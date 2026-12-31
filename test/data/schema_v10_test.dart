import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/peer_repository.dart';

import 'old_schema.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_v10_'));
  tearDown(() => tmp.delete(recursive: true));

  test('upgrading a 0.7.x (v9) database starts Anime sync where the one '
      'sync was; Music starts over (v12)', () async {
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    final peers = PeerRepository(db);
    await peers.savePeer(
        deviceId: 'dev-b',
        name: 'Phone',
        certDer: Uint8List.fromList([1]),
        certFingerprint: 'b' * 64);
    await peers.setLastSyncedSeq('dev-b', 42);
    await peers.log(SyncLogKind.received, 'From Phone: 3 change(s)',
        peerId: 'dev-b');
    await downgradeToV9(db);
    await db.close();

    db = AppDatabase.file(file);
    try {
      final repo = PeerRepository(db);
      expect(await repo.seqFromThem('dev-b', 'music'), 0);
      expect(await repo.seqFromThem('dev-b', 'anime'), 42);
      expect((await repo.domainState('dev-b', 'music'))!.seqSent, 0);
      final log = await repo.watchLog(domain: 'anime').first;
      expect(log.single.domain, isNull); // about both: shown in both
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });

  test('a new certificate starts both syncs over', () async {
    final db = AppDatabase.memory();
    try {
      final peers = PeerRepository(db);
      await peers.savePeer(
          deviceId: 'dev-b',
          name: 'Phone',
          certDer: Uint8List.fromList([1]),
          certFingerprint: 'b' * 64);
      await peers.setSeqFromThem('dev-b', 'music', 10);
      await peers.setSeqFromThem('dev-b', 'anime', 20);
      await peers.savePeer(
          deviceId: 'dev-b',
          name: 'Phone',
          certDer: Uint8List.fromList([1]),
          certFingerprint: 'b' * 64);
      expect(await peers.seqFromThem('dev-b', 'music'), 10);
      expect(await peers.seqFromThem('dev-b', 'anime'), 20);
      await peers.savePeer(
          deviceId: 'dev-b',
          name: 'Phone',
          certDer: Uint8List.fromList([2]),
          certFingerprint: 'c' * 64);
      expect(await peers.seqFromThem('dev-b', 'music'), 0);
      expect(await peers.seqFromThem('dev-b', 'anime'), 0);
    } finally {
      await db.close();
    }
  });
}
