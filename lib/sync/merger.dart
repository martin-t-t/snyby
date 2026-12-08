import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/hlc.dart';
import '../data/db/database.dart';
import 'change_codec.dart';

/// Outcome of merging one page.
class MergeResult {
  int applied = 0; // rows where at least one group changed
  int unchanged = 0; // already known: nothing written, no change row
  int skipped = 0; // refused here (clock drift) or deferred (trust sets)

  /// Tracks and playlists that were live here and are now tombstoned.
  int tombstones = 0;

  @override
  String toString() => 'MergeResult(applied: $applied, unchanged: $unchanged, '
      'skipped: $skipped, tombstones: $tombstones)';
}

/// Per-group last-writer-wins merge of validated incoming changes (spec §4.4).
///
/// Each entity's fields are split into groups, each stamped by its own HLC
/// column. An incoming group replaces the local one only when its HLC is
/// strictly newer (a null HLC is older than any value). `deleted` belongs to
/// the core group, so a newer tombstone deletes and a newer revival by a user
/// import un-deletes (decision D1). When a row changed, this device's own
/// `changes` row is replaced (new local `seq`, merged HLCs kept) so the change
/// relays to further peers; when nothing changed it is left alone, which stops
/// two peers from bouncing the same change back and forth.
class Merger {
  Merger(this.db, this.clock);

  final AppDatabase db;
  final HlcClock clock;

  /// Applies one page in a single transaction.
  Future<MergeResult> apply(List<ChangeRow> rows,
      {required String fromPeer}) async {
    final result = MergeResult();
    await db.transaction(() async {
      for (final row in rows) {
        await _applyRow(row, result);
      }
    });
    return result;
  }

  Future<void> _applyRow(ChangeRow row, MergeResult result) async {
    final entity = _entities[row.entity];
    if (entity == null) {
      // Trusted/revoked sets have their own add-only rules (M2 Task 7).
      result.skipped++;
      return;
    }
    try {
      clock.receive(Hlc.parse(row.hlc));
    } on ClockDriftException {
      result.skipped++;
      return;
    }

    final incoming = row.payload;
    final local = await entity.load(db, incoming);
    final Map<String, dynamic> merged;
    if (local == null) {
      merged = Map.of(incoming);
    } else {
      merged = Map.of(local);
      var changed = false;
      for (final MapEntry(key: hlcField, value: fields)
          in entity.groups.entries) {
        if (_newer(incoming[hlcField] as String?, local[hlcField] as String?)) {
          merged[hlcField] = incoming[hlcField];
          for (final f in fields) {
            merged[f] = incoming[f];
          }
          changed = true;
        }
      }
      if (!changed) {
        result.unchanged++;
        return;
      }
    }

    await entity.save(db, merged);
    if (entity.countsTombstones &&
        merged['deleted'] == true &&
        local != null &&
        local['deleted'] == false) {
      result.tombstones++;
    }

    final maxHlc = entity.groups.keys
        .map((k) => merged[k] as String?)
        .whereType<String>()
        .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
    await (db.delete(db.changes)
          ..where((c) =>
              c.entity.equals(row.entity) & c.entityId.equals(row.entityId)))
        .go();
    await db.into(db.changes).insert(ChangesCompanion.insert(
          entity: row.entity,
          entityId: row.entityId,
          hlc: maxHlc,
          payload: jsonEncode(merged),
          originDevice: Hlc.parse(maxHlc).deviceId,
        ));
    result.applied++;
  }

  static bool _newer(String? incoming, String? local) =>
      incoming != null && (local == null || incoming.compareTo(local) > 0);
}

/// How to read, write and split one synced table. Payloads are drift JSON.
class _Entity {
  const _Entity({
    required this.groups,
    required this.load,
    required this.save,
    this.countsTombstones = false,
  });

  /// HLC field → the fields it stamps. Key fields belong to no group.
  final Map<String, List<String>> groups;
  final Future<Map<String, dynamic>?> Function(
      AppDatabase db, Map<String, dynamic> incoming) load;
  final Future<void> Function(AppDatabase db, Map<String, dynamic> row) save;
  final bool countsTombstones;
}

final Map<String, _Entity> _entities = {
  SyncEntity.tracks: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'contentHash',
        'mediaKind',
        'fileExt',
        'fileSize',
        'addedAt',
        'durationMs',
      ],
      'tagsHlc': [
        'title',
        'artist',
        'album',
        'albumArtist',
        'trackNo',
        'discNo',
        'year',
        'genre',
      ],
      'mbHlc': ['mbRecordingId'],
    },
    load: (db, p) async => (await (db.select(db.tracks)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) =>
        db.into(db.tracks).insertOnConflictUpdate(Track.fromJson(r)),
    countsTombstones: true,
  ),
  SyncEntity.playlists: _Entity(
    groups: const {
      'hlc': ['deleted', 'name', 'createdAt'],
    },
    load: (db, p) async => (await (db.select(db.playlists)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) =>
        db.into(db.playlists).insertOnConflictUpdate(Playlist.fromJson(r)),
    countsTombstones: true,
  ),
  SyncEntity.playlistItems: _Entity(
    groups: const {
      'hlc': ['deleted', 'playlistId', 'trackId', 'position'],
    },
    load: (db, p) async => (await (db.select(db.playlistItems)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.playlistItems)
        .insertOnConflictUpdate(PlaylistItem.fromJson(r)),
  ),
  SyncEntity.trackStats: _Entity(
    groups: const {
      'hlc': ['deleted'],
      'favoriteHlc': ['favorite'],
      'playbackHlc': ['lastPlayedAt', 'positionMs'],
    },
    load: (db, p) async => (await (db.select(db.trackStats)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) =>
        db.into(db.trackStats).insertOnConflictUpdate(TrackStat.fromJson(r)),
  ),
  // One row per (track, device), written only by that device; the effective
  // count is the sum over devices.
  SyncEntity.trackPlayCounts: _Entity(
    groups: const {
      'hlc': ['playCount'],
    },
    load: (db, p) async => (await (db.select(db.trackPlayCounts)
              ..where((c) =>
                  c.trackId.equals(p['trackId'] as String) &
                  c.deviceId.equals(p['deviceId'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.trackPlayCounts)
        .insertOnConflictUpdate(TrackPlayCount.fromJson(r)),
  ),
};
