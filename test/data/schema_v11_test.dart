import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/open_database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

import 'old_schema.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_v11_'));
  tearDown(() => tmp.delete(recursive: true));

  test('upgrading a 0.8.4 (v10) database adds the iPhone Music library '
      'matches; the library is kept', () async {
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    final repo = LibraryRepository(db, HlcClock('dev-i'), deviceId: 'dev-i');
    final t = await repo.createTrack(const NewTrack(
        contentHash: 'h1', title: 'T', fileExt: 'mp3', fileSize: 1));
    await downgradeToV10(db);
    await db.close();

    db = await openAppDatabase(file);
    try {
      expect((await db.select(db.tracks).getSingle()).id, t.id);
      await db.into(db.deviceLibraryMatches).insert(
          DeviceLibraryMatchesCompanion.insert(
              trackId: t.id,
              contentHash: 'h1',
              persistentId: const Value('42'),
              matchedAt: 1));
      final m = await db.select(db.deviceLibraryMatches).getSingle();
      expect((m.persistentId, m.neverMatch), ('42', false));
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });

  test('an upgrade to v11 cut short before its version was saved runs again',
      () async {
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    await db.select(db.deviceLibraryMatches).get();
    await db.customStatement('PRAGMA user_version = 10');
    await db.close();

    db = await openAppDatabase(file);
    try {
      expect(await db.select(db.deviceLibraryMatches).get(), isEmpty);
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });

  test('matches are local only: no sync entity, and a peer cannot send one',
      () async {
    expect(SyncEntity.all, isNot(contains('device_library_matches')));
    final db = AppDatabase.memory();
    try {
      final r = await Merger(db, HlcClock('dev-i')).apply([
        ChangeRow(
          seq: 1,
          entity: 'device_library_matches',
          entityId: 't1',
          hlc: const Hlc(1000, 0, 'dev-a').toString(),
          originDevice: 'dev-a',
          payload: const {
            'trackId': 't1',
            'contentHash': 'h1',
            'persistentId': '42',
            'neverMatch': false,
            'matchedAt': 1,
          },
        ),
      ], fromPeer: 'dev-a');
      expect(r.applied, 0);
      expect(await db.select(db.deviceLibraryMatches).get(), isEmpty);
    } finally {
      await db.close();
    }
  });
}
