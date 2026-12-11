import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'tables.dart';

part 'database.g.dart';

const _idxItemsWanted =
    'CREATE INDEX idx_pl_items_wanted ON playlist_items(wanted_id)';
const _idxPlaysAt = 'CREATE INDEX idx_plays_at ON plays(played_at)';
const _idxPlaysTrack = 'CREATE INDEX idx_plays_track ON plays(track_id)';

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
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  factory AppDatabase.file(File f) =>
      AppDatabase(NativeDatabase.createInBackground(f));

  factory AppDatabase.memory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 10;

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
        onUpgrade: (m, from, to) async {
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
            await m.addColumn(playlistItems, playlistItems.targetHlc);
            await m.addColumn(playlistItems, playlistItems.wantedId);
            await customStatement(_idxItemsWanted);
          }
          if (from < 4) {
            // M3 quality upgrade: a track can change its file.
            await m.addColumn(tracks, tracks.originalHash);
          }
          if (from < 5) {
            // M4 play history.
            await m.createTable(plays);
            await customStatement(_idxPlaysAt);
            await customStatement(_idxPlaysTrack);
            // Before this version, plays pulled from updated peers were
            // skipped as an unknown entity while the watermark moved on:
            // pull everything again (the merge is idempotent).
            await customStatement(
                'UPDATE peers SET last_synced_seq_from_them = 0');
          }
          if (from < 6) {
            // Playlist cover colours.
            await m.addColumn(playlists, playlists.coverHlc);
            await m.addColumn(playlists, playlists.coverStyle);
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
              await m.addColumn(animeSources, animeSources.checkHlc);
              await m.addColumn(animeRequests, animeRequests.progressHlc);
            }
          }
          if (from < 10) {
            // After 0.7.9: Music and Anime sync apart, each from its own position
            // in each peer's change log, starting where the one sync was.
            await m.createTable(peerDomains);
            // (sync_log was created with this column when coming from <2.)
            if (from >= 2) await m.addColumn(syncLog, syncLog.domain);
            await customStatement(
                'INSERT INTO peer_domains (device_id, domain, seq_from_them) '
                "SELECT device_id, 'music', last_synced_seq_from_them "
                'FROM peers');
            await customStatement(
                'INSERT INTO peer_domains (device_id, domain, seq_from_them) '
                "SELECT device_id, 'anime', last_synced_seq_from_them "
                'FROM peers');
          }
        },
        beforeOpen: (details) async {
          if (executor.dialect == SqlDialect.sqlite) {
            await customStatement('PRAGMA journal_mode=WAL');
          }
          // Deliberately no foreign_keys pragma: synced tables have no FKs.
        },
      );
}
