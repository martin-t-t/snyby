import 'package:snyby/data/db/database.dart';

/// Turns a database built with today's schema back into the 0.9.14 (v12)
/// layout: no TV & Movies. Rows are kept.
Future<void> downgradeToV12(AppDatabase db) async {
  for (final t in [
    'tv_titles',
    'tv_episodes',
    'tv_files',
    'tv_watch',
    'tv_requests',
    'tv_feeds'
  ]) {
    await db.customStatement('DROP TABLE $t');
  }
  await db.customStatement('PRAGMA user_version = 12');
}

/// Turns a database built with today's schema back into the 0.9.10 (v11)
/// layout: songs not measured. Rows are kept.
Future<void> downgradeToV11(AppDatabase db) async {
  await downgradeToV12(db);
  await db.customStatement('ALTER TABLE tracks DROP COLUMN loudness_hlc');
  await db.customStatement('ALTER TABLE tracks DROP COLUMN loudness');
  await db.customStatement('PRAGMA user_version = 11');
}

/// Turns a database built with today's schema back into the 0.8.4 (v10)
/// layout: no iPhone Music library matches. Rows are kept.
Future<void> downgradeToV10(AppDatabase db) async {
  await downgradeToV11(db);
  await db.customStatement('DROP TABLE device_library_matches');
  await db.customStatement('PRAGMA user_version = 10');
}

/// Turns a database built with today's schema back into the 0.7.2 (v9)
/// layout: one sync, its position in `peers`. Rows are kept.
Future<void> downgradeToV9(AppDatabase db) async {
  await downgradeToV10(db);
  await db.customStatement('DROP TABLE peer_domains');
  await db.customStatement('ALTER TABLE sync_log DROP COLUMN domain');
  await db.customStatement('PRAGMA user_version = 9');
}

/// Turns a database built with today's schema back into the 0.7.1 (v8)
/// layout: anime feeds and requests in one sync group. Rows are kept.
Future<void> downgradeToV8(AppDatabase db) async {
  await downgradeToV9(db);
  await db.customStatement('ALTER TABLE anime_sources DROP COLUMN check_hlc');
  await db
      .customStatement('ALTER TABLE anime_requests DROP COLUMN progress_hlc');
  await db.customStatement('PRAGMA user_version = 8');
}

/// Turns a database built with today's schema back into the 0.7.0 (v7)
/// layout: no episode tables. Rows are kept.
Future<void> downgradeToV7(AppDatabase db) async {
  await downgradeToV9(db);
  for (final t in [
    'anime_episodes',
    'anime_watch',
    'anime_sources',
    'anime_requests'
  ]) {
    await db.customStatement('DROP TABLE $t');
  }
  await db.customStatement('PRAGMA user_version = 7');
}

/// Turns a database built with today's schema back into the 0.6 (v6)
/// layout: no anime tables. Rows are kept.
Future<void> downgradeToV6(AppDatabase db) async {
  await downgradeToV7(db);
  await db.customStatement('DROP TABLE anime_shows');
  await db.customStatement('DROP TABLE anime_settings');
  await db.customStatement('PRAGMA user_version = 6');
}

/// Turns a database built with today's schema back into the 0.5 (v5)
/// layout: playlists without cover colours. Rows are kept.
Future<void> downgradeToV5(AppDatabase db) async {
  await downgradeToV6(db);
  await db.customStatement('ALTER TABLE playlists DROP COLUMN cover_style');
  await db.customStatement('ALTER TABLE playlists DROP COLUMN cover_hlc');
  await db.customStatement('PRAGMA user_version = 5');
}

/// Turns a database built with today's schema back into the M3 (v4) layout:
/// no `plays`. Rows are kept.
Future<void> downgradeToV4(AppDatabase db) async {
  await downgradeToV5(db);
  await db.customStatement('DROP INDEX idx_plays_at');
  await db.customStatement('DROP INDEX idx_plays_track');
  await db.customStatement('DROP TABLE plays');
  await db.customStatement('PRAGMA user_version = 4');
}

/// Turns a database built with today's schema back into the M2 (v2) layout:
/// no `wanted_songs`, `playlist_items` without its v3 columns, `tracks`
/// without its v4 column. Rows are kept.
Future<void> downgradeToV2(AppDatabase db) async {
  await downgradeToV4(db);
  await db.customStatement('ALTER TABLE tracks DROP COLUMN original_hash');
  await db.customStatement('DROP TABLE wanted_songs');
  await db.customStatement('DROP INDEX idx_pl_items_wanted');
  await db.customStatement('ALTER TABLE playlist_items RENAME TO pl_old');
  await db.customStatement('CREATE TABLE playlist_items ('
      'id TEXT NOT NULL, hlc TEXT NOT NULL, '
      'deleted INTEGER NOT NULL DEFAULT 0 CHECK ("deleted" IN (0, 1)), '
      'playlist_id TEXT NOT NULL, track_id TEXT NOT NULL, '
      'position TEXT NOT NULL, PRIMARY KEY (id))');
  await db.customStatement(
      'INSERT INTO playlist_items (id, hlc, deleted, playlist_id, track_id, '
      'position) SELECT id, hlc, deleted, playlist_id, track_id, position '
      'FROM pl_old');
  await db.customStatement('DROP TABLE pl_old');
  await db.customStatement(
      'CREATE INDEX idx_pl_items ON playlist_items(playlist_id, position)');
  await db.customStatement('PRAGMA user_version = 2');
}
