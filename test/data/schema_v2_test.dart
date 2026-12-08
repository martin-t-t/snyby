import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';

import 'old_schema.dart';

const _v2Tables = ['peers', 'trusted_devices', 'revoked_devices', 'sync_log'];

Future<Set<String>> _tables(AppDatabase db) async => (await db
        .customSelect("SELECT name FROM sqlite_master WHERE type='table'")
        .get())
    .map((r) => r.read<String>('name'))
    .toSet();

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_v2_'));
  tearDown(() => tmp.delete(recursive: true));

  test('a fresh database has the sync tables', () async {
    final db = AppDatabase.memory();
    expect(db.schemaVersion, greaterThanOrEqualTo(2));
    expect(await _tables(db), containsAll(_v2Tables));
    await db.close();
  });

  test('upgrading an M1 (v1) database keeps the library and adds sync tables',
      () async {
    final file = File('${tmp.path}/library.db');

    // Build an M1 database: today's schema minus the v2 tables, at version 1.
    var db = AppDatabase.file(file);
    final repo = LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a');
    final track = await repo.createTrack(NewTrack(
        contentHash: 'a' * 64,
        title: 'Song',
        artist: 'Art',
        album: 'Alb',
        fileExt: 'mp3',
        fileSize: 10,
        durationMs: 1000));
    await downgradeToV2(db);
    for (final t in _v2Tables) {
      await db.customStatement('DROP TABLE $t');
    }
    await db.customStatement('PRAGMA user_version = 1');
    await db.close();

    db = AppDatabase.file(file);
    try {
      expect(await _tables(db), containsAll(_v2Tables));
      final tracks = await db.select(db.tracks).get();
      expect(tracks.single.id, track.id);
      expect(tracks.single.title, 'Song');
      final changes = await db.select(db.changes).get();
      expect(changes.single.entityId, track.id);
      expect(await db.select(db.peers).get(), isEmpty);
      expect(await db.select(db.trustedDevices).get(), isEmpty);
      expect(await db.select(db.revokedDevices).get(), isEmpty);
      expect(await db.select(db.syncLog).get(), isEmpty);
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });
}
