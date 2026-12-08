import 'package:drift/drift.dart';

/// `hlc` stamps the row's core group (creation fields + `deleted`). Tables with
/// several independently-edited field groups add one `<group>Hlc` column per
/// group; merges (M2) compare group by group so concurrent edits to different
/// groups never clobber each other.
///
/// No foreign keys on synced tables: in M2 a playlist item can legitimately
/// arrive before its track. Queries join only live rows instead.
mixin Synced on Table {
  TextColumn get id => text()();
  TextColumn get hlc => text()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  @override
  Set<Column> get primaryKey => {id};
}

class Tracks extends Table with Synced {
  // id = trackIdForHash(contentHash) — deterministic (lib/core/ids.dart)
  TextColumn get contentHash => text()();
  TextColumn get mediaKind => text().withDefault(const Constant('audio'))();
  TextColumn get fileExt => text()();
  IntColumn get fileSize => integer()();
  IntColumn get addedAt => integer()(); // epoch ms
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  // --- group "tags" ---
  TextColumn get tagsHlc => text()();
  TextColumn get title => text().customConstraint('NOT NULL COLLATE NOCASE')();
  TextColumn get artist =>
      text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  TextColumn get album =>
      text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  TextColumn get albumArtist =>
      text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  IntColumn get trackNo => integer().nullable()();
  IntColumn get discNo => integer().nullable()();
  IntColumn get year => integer().nullable()();
  TextColumn get genre =>
      text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  // --- group "mb" (written by the M3 MusicBrainz lookup) ---
  TextColumn get mbHlc => text().nullable()();
  TextColumn get mbRecordingId => text().nullable()();
}

class Playlists extends Table with Synced {
  TextColumn get name => text()();
  IntColumn get createdAt => integer()();
}

class PlaylistItems extends Table with Synced {
  TextColumn get playlistId => text()();
  TextColumn get trackId => text()();
  TextColumn get position => text()(); // fractional index
}

class TrackStats extends Table with Synced {
  // id == trackId
  // --- group "favorite" ---
  TextColumn get favoriteHlc => text().nullable()();
  BoolColumn get favorite => boolean().withDefault(const Constant(false))();
  // --- group "playback" (position saves must not clobber favorite) ---
  TextColumn get playbackHlc => text().nullable()();
  IntColumn get lastPlayedAt => integer().nullable()();
  IntColumn get positionMs => integer().withDefault(const Constant(0))();
}

/// Per-device counter rows; synced via changes, summed on read.
class TrackPlayCounts extends Table {
  TextColumn get trackId => text()();
  TextColumn get deviceId => text()();
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  TextColumn get hlc => text()();
  @override
  Set<Column> get primaryKey => {trackId, deviceId};
}

/// One row per entity (compacted): each write deletes the entity's previous row
/// and inserts a new one, so `seq` always increases; peers pull by `seq` (M2).
class Changes extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get entity => text()();
  TextColumn get entityId => text()();
  TextColumn get hlc => text()(); // max of the row's group HLCs
  TextColumn get payload => text()(); // full row JSON after the write
  TextColumn get originDevice => text()();
}

class LocalFiles extends Table {
  /// 'store': path RELATIVE to libraryRoot, POSIX separators.
  /// 'external': absolute path (Windows referenced folders only).
  TextColumn get path => text()();
  TextColumn get contentHash => text()();
  TextColumn get source => text()(); // 'store' | 'external'
  IntColumn get size => integer()();
  IntColumn get mtime => integer()();
  BoolColumn get missing => boolean().withDefault(const Constant(false))();

  /// Track was deleted by the user: keep the row so rescans skip (never revive) it.
  BoolColumn get excluded => boolean().withDefault(const Constant(false))();
  @override
  Set<Column> get primaryKey => {path};
}

class DevicePrefs extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

// ------------------------------------------------------------------ sync (M2)

/// A paired device as this device sees it. Local only: never synced.
class Peers extends Table {
  TextColumn get deviceId => text()();
  TextColumn get name => text()();
  BlobColumn get certDer => blob()();
  TextColumn get certFingerprint => text().unique()();
  IntColumn get lastSeen => integer().nullable()(); // epoch ms
  TextColumn get lastHost => text().nullable()(); // "ip:port"
  /// Highest `changes.seq` of theirs already merged here.
  IntColumn get lastSyncedSeqFromThem =>
      integer().withDefault(const Constant(0))();
  /// Why pulling from this peer is paused (e.g. `bulk_delete`), or null.
  TextColumn get pausedReason => text().nullable()();
  IntColumn get pendingDeletes => integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {deviceId};
}

/// Devices allowed to sync. Synced and add-only: rows are never updated or
/// removed; revocation is a row in [RevokedDevices].
class TrustedDevices extends Table {
  TextColumn get deviceId => text()();
  TextColumn get certFingerprint => text()();
  TextColumn get name => text()();
  TextColumn get addedBy => text()();
  TextColumn get hlc => text()();
  @override
  Set<Column> get primaryKey => {deviceId};
}

/// Devices removed from the library. Synced and add-only; a revoked device is
/// refused even when it is also in [TrustedDevices].
class RevokedDevices extends Table {
  TextColumn get deviceId => text()();
  TextColumn get revokedBy => text()();
  TextColumn get hlc => text()();
  @override
  Set<Column> get primaryKey => {deviceId};
}

enum SyncLogKind { sent, received, deleted, paired, error }

/// Recent sync activity for the Sync page. Local only; trimmed to the last
/// [kSyncLogKeep] rows.
@DataClassName('SyncLogEntry')
class SyncLog extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get at => integer()(); // epoch ms
  TextColumn get kind => textEnum<SyncLogKind>()();
  TextColumn get peerId => text().nullable()();
  TextColumn get summary => text()();

  /// For [SyncLogKind.deleted]: tombstones counted by the bulk-deletion
  /// guard (0 once the user approved them).
  IntColumn get itemCount => integer().withDefault(const Constant(0))();
}

const kSyncLogKeep = 500;
