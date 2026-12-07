import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(tables: [
  Tracks,
  Playlists,
  PlaylistItems,
  TrackStats,
  TrackPlayCounts,
  Changes,
  LocalFiles,
  DevicePrefs,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  factory AppDatabase.file(File f) =>
      AppDatabase(NativeDatabase.createInBackground(f));

  factory AppDatabase.memory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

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
        },
        beforeOpen: (details) async {
          if (executor.dialect == SqlDialect.sqlite) {
            await customStatement('PRAGMA journal_mode=WAL');
          }
          // Deliberately no foreign_keys pragma: synced tables have no FKs.
        },
      );
}
