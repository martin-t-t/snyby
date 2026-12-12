import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/open_database.dart';
import 'package:snyby/data/repo/peer_repository.dart';

import 'old_schema.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_db_'));
  tearDown(() => tmp.delete(recursive: true));

  Future<void> addPeer(AppDatabase db) async {
    final peers = PeerRepository(db);
    await peers.savePeer(
        deviceId: 'dev-b',
        name: 'Phone',
        certDer: Uint8List.fromList([1]),
        certFingerprint: 'b' * 64);
    await peers.setLastSyncedSeq('dev-b', 42);
  }

  test('a damaged file does not open; put aside, a new one does', () async {
    final file = File(p.join(tmp.path, 'snyby.db'))
      ..writeAsStringSync('this is not a database' * 100);

    await expectLater(openAppDatabase(file), throwsA(anything));
    // Its WAL goes with it (SQLite may have dropped one it could not use).
    File('${file.path}-wal').writeAsStringSync('wal');

    final aside =
        await setAsideDatabase(file, now: DateTime(2026, 12, 12, 10, 30));
    expect(p.basename(aside), startsWith('snyby.db.broken-2026-12-12T10-30'));
    // Kept, never deleted.
    expect(File(aside).readAsStringSync(), startsWith('this is not'));
    expect(File('$aside-wal').readAsStringSync(), 'wal');
    expect(file.existsSync(), isFalse);
    expect(File('${file.path}-wal').existsSync(), isFalse);

    final db = await openAppDatabase(file);
    await db.close();
  });

  test('an upgrade that fails changes nothing, and runs again next time',
      () async {
    final file = File(p.join(tmp.path, 'snyby.db'));
    var db = AppDatabase.file(file);
    await addPeer(db);
    await downgradeToV9(db);
    // Makes the upgrade fail half-way (after its first steps).
    await db.customStatement('ALTER TABLE peers RENAME TO peers_away');
    await db.close();

    await expectLater(openAppDatabase(file), throwsA(anything));

    List<String>? syncLogColumns;
    var hasPeerDomains = true;
    db = AppDatabase(NativeDatabase(file, setup: (raw) {
      syncLogColumns = [
        for (final r in raw.select('PRAGMA table_info(sync_log)'))
          r['name'] as String,
      ];
      hasPeerDomains = raw
          .select("SELECT name FROM sqlite_master WHERE name = 'peer_domains'")
          .isNotEmpty;
      raw.execute('ALTER TABLE peers_away RENAME TO peers');
    }));
    try {
      expect(await PeerRepository(db).seqFromThem('dev-b', 'music'), 42);
      // The failed upgrade was rolled back as a whole.
      expect(syncLogColumns, isNot(contains('domain')));
      expect(hasPeerDomains, isFalse);
    } finally {
      await db.close();
    }
  });

  test('an upgrade cut short before its version was saved runs again',
      () async {
    final file = File(p.join(tmp.path, 'snyby.db'));
    var db = AppDatabase.file(file);
    await addPeer(db);
    // Every step of the v10 upgrade done, the version not saved.
    await PeerRepository(db).setSeqFromThem('dev-b', 'music', 42);
    await PeerRepository(db).setSeqFromThem('dev-b', 'anime', 42);
    await db.customStatement('PRAGMA user_version = 9');
    await db.close();

    db = await openAppDatabase(file);
    try {
      final rows =
          await db.customSelect('SELECT * FROM peer_domains').get();
      expect(rows, hasLength(2));
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
    } finally {
      await db.close();
    }
  });
}
