import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/open_database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/peer_repository.dart';
import 'package:snyby/data/repo/tv_repository.dart';
import 'package:snyby/tv/catalog.dart';

import '../tv/tv_rows.dart';
import 'old_schema.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_v13_'));
  tearDown(() => tmp.delete(recursive: true));

  test('upgrading a 0.9.14 (v12) database: TV & Movies is there and empty, '
      'the rest is untouched', () async {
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
    await downgradeToV12(db);
    await db.close();

    db = await openAppDatabase(file);
    try {
      final repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
      expect(await repo.trackById(t.id), isNotNull);
      final p = PeerRepository(db);
      expect(await p.seqFromThem('dev-b', 'music'), 10);
      expect(await p.seqFromThem('dev-b', 'anime'), 20);
      // From the beginning of the other device's log.
      expect(await p.seqFromThem('dev-b', 'tv'), 0);

      final tv = TvRepository(repo);
      expect(await tv.list(), isEmpty);
      await tv.addByHand(kind: TvKind.series, name: 'Mine', seasons: [2]);
      expect((await tv.list()).single.name, 'Mine');
      await writeOtherTvRows(repo);
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });

  test('an upgrade cut short before its version was saved runs again',
      () async {
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    await db.customStatement('PRAGMA user_version = 12');
    await db.close();
    db = await openAppDatabase(file);
    try {
      expect(await db.select(db.tvTitles).get(), isEmpty);
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });
}
