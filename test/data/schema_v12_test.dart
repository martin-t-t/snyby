import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/open_database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/peer_repository.dart';
import 'package:snyby/player/loudness.dart';

import 'old_schema.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_v12_'));
  tearDown(() => tmp.delete(recursive: true));

  test('upgrading a 0.9.10 (v11) database: songs can be measured, and the '
      'music is pulled again', () async {
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    final t = await LibraryRepository(db, HlcClock('d'), deviceId: 'd')
        .createTrack(const NewTrack(
            contentHash: 'h1', title: 'T', fileExt: 'mp3', fileSize: 1));
    final peers = PeerRepository(db);
    await peers.savePeer(
        deviceId: 'dev-b',
        name: 'Phone',
        certDer: Uint8List.fromList([1]),
        certFingerprint: 'b' * 64);
    await peers.setSeqFromThem('dev-b', 'music', 10);
    await peers.setSeqFromThem('dev-b', 'anime', 20);
    await downgradeToV11(db);
    await db.close();

    db = await openAppDatabase(file);
    try {
      final repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
      expect((await repo.trackById(t.id))!.loudness, isNull);
      await repo.setLoudness({t.id: const Loudness(-8, 0, 'h1')});
      expect((await repo.trackById(t.id))!.loudness, '-8.0|0.0|h1');
      expect(await PeerRepository(db).seqFromThem('dev-b', 'music'), 0);
      expect(await PeerRepository(db).seqFromThem('dev-b', 'anime'), 20);
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });
}
