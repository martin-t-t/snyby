import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'tables.dart';

part 'database.g.dart';

const _idxItemsWanted =
    'CREATE INDEX idx_pl_items_wanted ON playlist_items(wanted_id)';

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
  TrustedDevices,
  RevokedDevices,
  SyncLog,
  WantedSongs,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  factory AppDatabase.file(File f) =>
      AppDatabase(NativeDatabase.createInBackground(f));

  factory AppDatabase.memory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 4;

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
        },
        beforeOpen: (details) async {
          if (executor.dialect == SqlDialect.sqlite) {
            await customStatement('PRAGMA journal_mode=WAL');
          }
          // Deliberately no foreign_keys pragma: synced tables have no FKs.
        },
      );
}
