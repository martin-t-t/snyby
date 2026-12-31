import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'tables.dart';

part 'database.g.dart';

const _idxItemsWanted =
    'CREATE INDEX idx_pl_items_wanted ON playlist_items(wanted_id)';
const _idxPlaysAt = 'CREATE INDEX idx_plays_at ON plays(played_at)';
const _idxPlaysTrack = 'CREATE INDEX idx_plays_track ON plays(track_id)';

/// [sql] (`CREATE INDEX …`) that does nothing when the index exists.
String _ifMissing(String sql) =>
    sql.replaceFirst('CREATE INDEX ', 'CREATE INDEX IF NOT EXISTS ');

@DriftDatabase(tables: [
  Tracks,
  Playlists,
  PlaylistItems,
  TrackStats,
  TrackPlayCounts,
  Changes,
  LocalFiles,
  DevicePrefs,
  Peers,
  PeerDomains,
  TrustedDevices,
  RevokedDevices,
  SyncLog,
  WantedSongs,
  Plays,
  AnimeShows,
  AnimeSettings,
  AnimeEpisodes,
  AnimeWatch,
  AnimeSources,
  AnimeRequests,
  DeviceLibraryMatches,
  TvTitles,
  TvEpisodes,
  TvFiles,
  TvWatch,
  TvRequests,
  TvFeeds,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  factory AppDatabase.file(File f) =>
      AppDatabase(NativeDatabase.createInBackground(f));

  factory AppDatabase.memory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 13;

  /// Adds [column] to [table] unless it is there already (an upgrade that
  /// was cut short before the schema version was saved).
  Future<void> _addColumn(Migrator m, TableInfo<Table, dynamic> table,
      GeneratedColumn<Object> column) async {
    final cols = await customSelect(
            'PRAGMA table_info("${table.actualTableName}")')
        .get();
    if (cols.any((r) => r.read<String>('name') == column.name)) return;
    await m.addColumn(table, column);
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await customStatement(
              'CREATE INDEX idx_tracks_browse ON tracks(deleted, artist, album, disc_no, track_no)');
          await customStatement(
              'CREATE INDEX idx_tracks_hash ON tracks(content_hash)');
          await customStatement(
              'CREATE UNIQUE INDEX idx_changes_entity ON changes(entity, entity_id)');
          await customStatement(
              'CREATE INDEX idx_pl_items ON playlist_items(playlist_id, position)');
          await customStatement(
              'CREATE INDEX idx_local_files_hash ON local_files(content_hash)');
          await customStatement(_idxItemsWanted);
          await customStatement(_idxPlaysAt);
          await customStatement(_idxPlaysTrack);
        },
        // One transaction: a step that fails (disk full, a bug) leaves the
        // database as it was, and the next start upgrades it again. Steps
        // are also safe to run twice (tables and indexes if missing,
        // columns if missing, rows if missing).
        onUpgrade: (m, from, to) => transaction(() async {
            if (from < 2) {
              // M2: sync tables. Existing library tables are unchanged.
              await m.createTable(peers);
              await m.createTable(trustedDevices);
              await m.createTable(revokedDevices);
              await m.createTable(syncLog);
            }
            if (from < 3) {
              // M3: wanted songs; playlist items can wait for one.
              await m.createTable(wantedSongs);
              await _addColumn(m, playlistItems, playlistItems.targetHlc);
              await _addColumn(m, playlistItems, playlistItems.wantedId);
              await customStatement(_ifMissing(_idxItemsWanted));
            }
            if (from < 4) {
              // M3 quality upgrade: a track can change its file.
              await _addColumn(m, tracks, tracks.originalHash);
            }
            if (from < 5) {
              // M4 play history.
              await m.createTable(plays);
              await customStatement(_ifMissing(_idxPlaysAt));
              await customStatement(_ifMissing(_idxPlaysTrack));
              // Before this version, plays pulled from updated peers were
              // skipped as an unknown entity while the watermark moved on:
              // pull everything again (the merge is idempotent).
              await customStatement(
                  'UPDATE peers SET last_synced_seq_from_them = 0');
            }
            if (from < 6) {
              // Playlist cover colours.
              await _addColumn(m, playlists, playlists.coverHlc);
              await _addColumn(m, playlists, playlists.coverStyle);
            }
            if (from < 7) {
              // 0.7.0 Anime.
              await m.createTable(animeShows);
              await m.createTable(animeSettings);
              // Peers on 0.7.0 may have sent anime rows this device skipped
              // as unknown: pull everything again (the merge is idempotent).
              await customStatement(
                  'UPDATE peers SET last_synced_seq_from_them = 0');
            }
            if (from < 8) {
              // 0.7.1 Anime episodes.
              await m.createTable(animeEpisodes);
              await m.createTable(animeWatch);
              await m.createTable(animeSources);
              await m.createTable(animeRequests);
              await customStatement(
                  'UPDATE peers SET last_synced_seq_from_them = 0');
            }
            if (from < 9) {
              // 0.7.2: download progress and feed checks sync in their own
              // groups. (Created with the tables above when coming from <8.)
              if (from >= 8) {
                await _addColumn(m, animeSources, animeSources.checkHlc);
                await _addColumn(m, animeRequests, animeRequests.progressHlc);
              }
            }
            if (from < 10) {
              // After 0.7.9: Music and Anime sync apart, each from its own position
              // in each peer's change log, starting where the one sync was.
              await m.createTable(peerDomains);
              // (sync_log was created with this column when coming from <2.)
              if (from >= 2) await _addColumn(m, syncLog, syncLog.domain);
              await customStatement(
                  'INSERT OR IGNORE INTO peer_domains '
                  '(device_id, domain, seq_from_them) '
                  "SELECT device_id, 'music', last_synced_seq_from_them "
                  'FROM peers');
              await customStatement(
                  'INSERT OR IGNORE INTO peer_domains '
                  '(device_id, domain, seq_from_them) '
                  "SELECT device_id, 'anime', last_synced_seq_from_them "
                  'FROM peers');
            }
            if (from < 11) {
              // 0.8.5: songs of the iPhone's own Music library (local only).
              await m.createTable(deviceLibraryMatches);
            }
            if (from < 12) {
              // Even volume: how loud each song is.
              await _addColumn(m, tracks, tracks.loudnessHlc);
              await _addColumn(m, tracks, tracks.loudness);
              // An updated PC may have sent measures this device dropped as
              // unknown: pull the music again (the merge is idempotent).
              await customStatement('UPDATE peer_domains '
                  "SET seq_from_them = 0 WHERE domain = 'music'");
            }
            if (from < 13) {
              // TV & Movies. Its sync has no position yet with any device,
              // so it starts from the beginning of their logs.
              await m.createTable(tvTitles);
              await m.createTable(tvEpisodes);
              await m.createTable(tvFiles);
              await m.createTable(tvWatch);
              await m.createTable(tvRequests);
              await m.createTable(tvFeeds);
            }
          }),
        beforeOpen: (details) async {
          if (executor.dialect == SqlDialect.sqlite) {
            await customStatement('PRAGMA journal_mode=WAL');
          }
          // Deliberately no foreign_keys pragma: synced tables have no FKs.
        },
      );
}
