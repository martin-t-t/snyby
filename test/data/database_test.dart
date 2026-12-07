import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/db/database.dart';

void main() {
  test('creates schema with indexes', () async {
    final db = AppDatabase.memory();
    final rows = await db
        .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name LIKE 'idx_%'")
        .get();
    expect(
        rows.map((r) => r.read<String>('name')),
        containsAll([
          'idx_tracks_browse',
          'idx_tracks_hash',
          'idx_changes_entity',
          'idx_pl_items',
          'idx_local_files_hash',
        ]));
    await db.close();
  });

  test('browse/search text columns are case-insensitive', () async {
    final db = AppDatabase.memory();
    final sql = (await db
            .customSelect("SELECT sql FROM sqlite_master WHERE name='tracks'")
            .getSingle())
        .read<String>('sql');
    expect(sql, contains('COLLATE NOCASE'));
    await db.close();
  });
}
