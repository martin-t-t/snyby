import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/hlc.dart';
import '../data/db/database.dart';
import '../data/db/tables.dart';
import '../data/repo/peer_repository.dart';
import 'change_codec.dart';
import 'sync_domain.dart';

/// Outcome of merging one page.
class MergeResult {
  int applied = 0; // rows where at least one group changed
  int unchanged = 0; // already known: nothing written, no change row
  int skipped = 0; // refused here (clock drift) or deferred (trust sets)

  /// Tracks and playlists that were live here and are now tombstoned.
  int tombstones = 0;

  /// Live tracks here whose file was replaced by another (a different
  /// `contentHash`): the old file goes once the new one arrives, so the
  /// guard counts them like deletions.
  int replacements = 0;

  /// What the bulk-deletion guard counts in this page.
  int get guardCount => tombstones + replacements;

  /// True when nothing was applied because sync with this peer is paused
  /// (bulk-deletion guard). The caller must not advance the watermark.
  bool paused = false;

  /// Set when this page tripped the guard: the deletions (and file
  /// replacements) it holds back.
  int blockedDeletes = 0;

  @override
  String toString() => 'MergeResult(applied: $applied, unchanged: $unchanged, '
      'skipped: $skipped, tombstones: $tombstones, '
      'replacements: $replacements, paused: $paused, '
      'blockedDeletes: $blockedDeletes)';
}

/// `peers.pausedReason` values set by the bulk-deletion guard.
abstract final class PauseReason {
  /// Waiting for the user to approve or reject the deletions.
  static const bulkDelete = 'bulk_delete';

  /// Approved: the next pull applies them and clears the pause.
  static const bulkDeleteApproved = 'bulk_delete_approved';

  /// Rejected: sync with this peer stays paused.
  static const bulkDeleteRejected = 'bulk_delete_rejected';

  /// The peer was revoked (by anyone in the group): never synced with again.
  static const revoked = 'revoked';
}

class _BulkDelete implements Exception {
  _BulkDelete(this.count);
  final int count;
}

/// Per-group last-writer-wins merge of validated incoming changes (spec §4.4).
///
/// Each entity's fields are split into groups, each stamped by its own HLC
/// column. An incoming group replaces the local one only when its HLC is
/// strictly newer (a null HLC is older than any value). `deleted` belongs to
/// the core group, so a newer tombstone deletes and a newer revival by a user
/// import un-deletes (decision D1). Only a revival may undo a deletion: a
/// newer change to a track's file (tags written into it, a quality upgrade)
/// shares the core group but loses to a tombstone of the same song (see
/// [_keepTombstones]). When a merge overrides plain last-writer-wins like
/// that, the kept side gets a fresh HLC so devices still on plain LWW (0.5.0)
/// converge to it too. When a row changed, this device's own
/// `changes` row is replaced (new local `seq`, merged HLCs kept) so the change
/// relays to further peers; when nothing changed it is left alone, which stops
/// two peers from bouncing the same change back and forth.
///
/// Bulk-deletion guard (spec §4.4): tombstones of live tracks and playlists
/// received from one peer are counted over a rolling 24 h window, and so are
/// live tracks whose file it replaces (a new `contentHash`): file sync drops
/// the old file once the new one is here, so replacing every file with junk
/// would wipe a library as surely as deleting it. A page that
/// takes the count above [bulkDeleteLimit] is rolled back and the peer is
/// paused until the user approves ([approveDeletes]) or rejects
/// ([rejectDeletes]) the deletions. The count lives in the sync log, where
/// the trimming of other entries never drops it (see [PeerRepository.log]).
///
/// Trust sets (spec §4.4): `trusted_devices` and `revoked_devices` are
/// add-only. Entries are accepted only from a peer this device currently
/// trusts, an existing entry is never changed, and a revocation made by a
/// device that is not trusted here, or is itself revoked, is ignored.
/// Revoked always beats trusted.
/// When a paired peer is revoked its `peers` row is marked and [onRevoked]
/// fires so the server drops its certificate.
class Merger {
  Merger(this.db, this.clock, {int Function()? nowMillis, this.onRevoked})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch),
        peers = PeerRepository(db, nowMillis: nowMillis);

  final AppDatabase db;
  final HlcClock clock;
  final PeerRepository peers;
  final int Function() _now;

  /// Called after commit for each device newly revoked, or trusted again:
  /// the sync server's trust store changes.
  final void Function(String deviceId)? onRevoked;

  bool _fromTrusted = false;
  final _newlyRevoked = <String>[];
  final _newlyTrusted = <String>[];

  static const bulkDeleteLimit = 50;
  static const bulkDeleteWindow = kBulkDeleteWindow;

  /// One merge at a time: every peer syncs at once, and [_fromTrusted] /
  /// [_newlyRevoked] belong to the page being applied.
  Future<void> _busy = Future.value();

  /// Applies one page in a single transaction. An approval of many
  /// deletions lasts until the [lastPage] of that pull.
  ///
  /// [domain]: the sync the page belongs to (after 0.7.9). The bulk-deletion
  /// guard watches music only, so a pause for deletions holds the Music
  /// sync back and never the Anime one. Null: a page of every entity.
  Future<MergeResult> apply(List<ChangeRow> rows,
      {required String fromPeer,
      bool lastPage = true,
      SyncDomain? domain}) async {
    final before = _busy;
    final mine = Completer<void>();
    _busy = mine.future;
    await before;
    try {
      return await _apply(rows,
          fromPeer: fromPeer, lastPage: lastPage, domain: domain);
    } finally {
      mine.complete();
    }
  }

  Future<MergeResult> _apply(List<ChangeRow> rows,
      {required String fromPeer,
      required bool lastPage,
      SyncDomain? domain}) async {
    final reason = (await peers.peer(fromPeer))?.pausedReason;
    final guarded = domain == null || domain == SyncDomain.music;
    if (reason == PauseReason.revoked ||
        (guarded &&
            (reason == PauseReason.bulkDelete ||
                reason == PauseReason.bulkDeleteRejected))) {
      return MergeResult()..paused = true;
    }
    final approved = guarded && reason == PauseReason.bulkDeleteApproved;

    final result = MergeResult();
    _fromTrusted = await _isActiveTrusted(fromPeer);
    _newlyRevoked.clear();
    _newlyTrusted.clear();
    try {
      await db.transaction(() async {
        for (final row in rows) {
          await _applyRow(row, result);
        }
        final n = result.guardCount;
        if (n == 0) return;
        if (!approved) {
          final since = _now() - bulkDeleteWindow.inMilliseconds;
          final recent = await peers.deletionsSince(fromPeer, since);
          if (recent + n > bulkDeleteLimit) throw _BulkDelete(n);
        }
        final what = [
          if (result.tombstones > 0) '${result.tombstones} deletions',
          if (result.replacements > 0)
            '${result.replacements} replaced files',
        ].join(', ');
        await peers.log(
          SyncLogKind.deleted,
          approved ? '$what approved' : what,
          peerId: fromPeer,
          itemCount: approved ? 0 : n,
          domain: SyncDomain.music.wire,
        );
      });
    } on _BulkDelete catch (e) {
      await peers.pause(fromPeer, PauseReason.bulkDelete,
          pendingDeletes: e.count);
      return MergeResult()
        ..paused = true
        ..blockedDeletes = e.count;
    }
    if (approved && lastPage) await peers.resume(fromPeer);
    for (final id in List.of(_newlyRevoked)) {
      if (await peers.peer(id) != null) {
        await peers.pause(id, PauseReason.revoked);
      }
      onRevoked?.call(id);
    }
    // Paired again elsewhere: sync with it resumes here too, but only with
    // the certificate trusted now. Ours may be the old one (a stolen
    // device's key): then it stays paused until paired again in person
    // here, which pins the new certificate.
    for (final id in List.of(_newlyTrusted)) {
      final peer = await peers.peer(id);
      final trusted = await _trustedRow(id);
      if (peer != null &&
          peer.pausedReason == PauseReason.revoked &&
          peer.certFingerprint == trusted?.certFingerprint) {
        await peers.resume(id);
      }
      onRevoked?.call(id);
    }
    return result;
  }

  Future<bool> _isActiveTrusted(String deviceId) async {
    final t = await _trustedRow(deviceId);
    if (t == null) return false;
    final r = await _revokedRow(deviceId);
    return r == null || trustedAfterRevoked(t.hlc, r.hlc);
  }

  Future<TrustedDevice?> _trustedRow(String deviceId) =>
      (db.select(db.trustedDevices)..where((t) => t.deviceId.equals(deviceId)))
          .getSingleOrNull();

  Future<RevokedDevice?> _revokedRow(String deviceId) =>
      (db.select(db.revokedDevices)..where((t) => t.deviceId.equals(deviceId)))
          .getSingleOrNull();

  /// Merge of a trust-set entry: the newer row for a device wins. Returns
  /// without writing when the entry is refused or not newer.
  Future<void> _applyTrust(ChangeRow row, MergeResult result) async {
    final p = row.payload;
    final deviceId = p['deviceId'] as String;
    final hlc = p['hlc'] as String;
    if (!_fromTrusted) {
      result.skipped++;
      return;
    }
    final wasActive = await _isActiveTrusted(deviceId);
    if (row.entity == SyncEntity.trustedDevices) {
      final local = await _trustedRow(deviceId);
      final revoked = await _revokedRow(deviceId) != null;
      // A newer entry replaces an older one with the same certificate. A
      // new certificate is taken only when the device was revoked and is
      // paired again: never a silent swap of a member's identity.
      if (local != null &&
          (!_newer(hlc, local.hlc) ||
              (!revoked && p['certFingerprint'] != local.certFingerprint))) {
        result.unchanged++;
        return;
      }
      // Trusting a revoked device again takes an active member of the
      // group, never the device itself.
      if (revoked &&
          (p['addedBy'] == deviceId ||
              !await _isActiveTrusted(p['addedBy'] as String))) {
        result.skipped++;
        return;
      }
      await db
          .into(db.trustedDevices)
          .insertOnConflictUpdate(TrustedDevice.fromJson(p));
      // Only a device trusted again after a revocation changes anything
      // for sync and the server; a new member arrives through pairing.
      if (revoked && !wasActive && await _isActiveTrusted(deviceId)) {
        _newlyTrusted.add(deviceId);
      }
    } else {
      final local = await _revokedRow(deviceId);
      if (local != null && !_newer(hlc, local.hlc)) {
        result.unchanged++;
        return;
      }
      // Only a device of the group revokes: one this device trusts and that
      // is not itself revoked. (Revocations are relayed, so the author need
      // not be the peer sending it.)
      if (!await _isActiveTrusted(p['revokedBy'] as String)) {
        result.skipped++;
        return;
      }
      await db
          .into(db.revokedDevices)
          .insertOnConflictUpdate(RevokedDevice.fromJson(p));
      if (!await _isActiveTrusted(deviceId)) {
        _newlyRevoked.add(deviceId);
      }
    }
    await _recordChange(row.entity, row.entityId, p['hlc'] as String, p);
    result.applied++;
  }

  Future<void> _recordChange(String entity, String entityId, String hlc,
      Map<String, dynamic> payload) async {
    await (db.delete(db.changes)
          ..where((c) => c.entity.equals(entity) & c.entityId.equals(entityId)))
        .go();
    await db.into(db.changes).insert(ChangesCompanion.insert(
          entity: entity,
          entityId: entityId,
          hlc: hlc,
          payload: jsonEncode(payload),
          originDevice: Hlc.parse(hlc).deviceId,
        ));
  }

  /// The user accepts the held-back deletions (and file replacements): the
  /// next pull applies them.
  Future<void> approveDeletes(String peerId) async {
    final p = await peers.peer(peerId);
    await peers.pause(peerId, PauseReason.bulkDeleteApproved,
        pendingDeletes: p?.pendingDeletes ?? 0);
  }

  /// The user refuses them: sync with [peerId] stays paused.
  Future<void> rejectDeletes(String peerId) async {
    final p = await peers.peer(peerId);
    await peers.pause(peerId, PauseReason.bulkDeleteRejected,
        pendingDeletes: p?.pendingDeletes ?? 0);
  }

  Future<void> _applyRow(ChangeRow row, MergeResult result) async {
    // The row's HLC and the ones in its payload (what is actually stored
    // and compared): the clock moves past all of them, so a later local
    // edit always wins over what was just received.
    try {
      clock.receive(Hlc.parse(row.hlc));
      for (final h in ChangeCodec.payloadHlcs(row)) {
        final parsed = Hlc.tryParse(h);
        if (parsed != null) clock.receive(parsed);
      }
    } on ClockDriftException {
      result.skipped++;
      return;
    }
    final entity = _entities[row.entity];
    if (entity == null) {
      if (row.entity == SyncEntity.trustedDevices ||
          row.entity == SyncEntity.revokedDevices) {
        await _applyTrust(row, result);
      } else {
        result.skipped++;
      }
      return;
    }

    final incoming = row.payload;
    // This device's episode files are its own to record: a row about them
    // from elsewhere would make it serve or delete any path a peer names.
    if ((row.entity == SyncEntity.animeEpisodes ||
            row.entity == SyncEntity.tvFiles) &&
        incoming['deviceId'] == clock.deviceId) {
      result.skipped++;
      return;
    }
    final local = await entity.load(db, incoming);
    final Map<String, dynamic> merged;
    if (local == null) {
      merged = Map.of(incoming);
    } else {
      merged = Map.of(local);
      var changed = false;
      for (final MapEntry(key: hlcField, value: fields)
          in entity.groups.entries) {
        final lww =
            _newer(incoming[hlcField] as String?, local[hlcField] as String?);
        final take = entity.prefer?.call(hlcField, local, incoming) ?? lww;
        if (take) {
          merged[hlcField] = incoming[hlcField];
          for (final f in fields) {
            merged[f] = incoming[f];
          }
          changed = true;
        }
        if (take != lww && entity.restampOverrides) {
          // The kept side must also win on devices that only compare HLCs.
          merged[hlcField] = clock.send().toString();
          changed = true;
        }
      }
      if (!changed) {
        result.unchanged++;
        return;
      }
    }

    await entity.save(db, merged);
    if (entity.countsTombstones && local != null && local['deleted'] == false) {
      if (merged['deleted'] == true) {
        result.tombstones++;
      } else if (row.entity == SyncEntity.tracks &&
          merged['contentHash'] != local['contentHash']) {
        // Its file goes once the new one is here (file sync): as good as a
        // deletion if the new one is junk.
        result.replacements++;
      }
    }

    final maxHlc = entity.groups.keys
        .map((k) => merged[k] as String?)
        .whereType<String>()
        .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
    await _recordChange(row.entity, row.entityId, maxHlc, merged);
    result.applied++;
  }

  static bool _newer(String? incoming, String? local) =>
      incoming != null && (local == null || incoming.compareTo(local) > 0);
}

/// The HLC columns of [entity] (one per field group), drift JSON keys.
List<String> hlcFieldsOf(String entity) =>
    _entities[entity]?.groups.keys.toList() ?? const ['hlc'];

/// Writes a synced row from its full JSON payload (insert or replace).
Future<void> writeSyncedRow(
    AppDatabase db, String entity, Map<String, dynamic> row) async {
  switch (entity) {
    case SyncEntity.trustedDevices:
      await db
          .into(db.trustedDevices)
          .insertOnConflictUpdate(TrustedDevice.fromJson(row));
    case SyncEntity.revokedDevices:
      await db
          .into(db.revokedDevices)
          .insertOnConflictUpdate(RevokedDevice.fromJson(row));
    default:
      final e = _entities[entity];
      if (e == null) throw ArgumentError.value(entity, 'entity');
      await e.save(db, row);
  }
}

/// How to read, write and split one synced table. Payloads are drift JSON.
/// Rows are saved with `toCompanion(false)` so a null in the payload clears
/// the column (a data class alone would leave the old value in an upsert).
class _Entity {
  const _Entity({
    required this.groups,
    required this.load,
    required this.save,
    this.countsTombstones = false,
    this.prefer,
    this.restampOverrides = false,
  });

  /// HLC field → the fields it stamps. Key fields belong to no group.
  final Map<String, List<String>> groups;
  final Future<Map<String, dynamic>?> Function(
      AppDatabase db, Map<String, dynamic> incoming) load;
  final Future<void> Function(AppDatabase db, Map<String, dynamic> row) save;
  final bool countsTombstones;

  /// Overrides last-writer-wins for one group: true takes the incoming
  /// group, false keeps the local one, null falls back to the newer HLC.
  final bool? Function(String hlcField, Map<String, dynamic> local,
      Map<String, dynamic> incoming)? prefer;

  /// When [prefer] overrides last-writer-wins, the group gets a fresh HLC
  /// from this device, so the outcome relays and wins everywhere.
  final bool restampOverrides;
}

/// Tracks: a tombstone beats a newer change that does not revive the song.
///
/// Writing tags into a file or upgrading it rewrites the core group
/// (`contentHash`, ...) with `deleted` still false. If another device deleted the
/// song meanwhile, plain LWW would bring it back everywhere; only a user
/// import may do that (D1). A revival (`createTrack`) gives the song a new
/// `addedAt`, so the live side is a revival when it was added after the
/// deleted side was, or after the deletion itself (a tombstone stamped
/// before the song was added belongs to an earlier life of the song).
/// Otherwise the deletion wins whatever the HLCs.
bool? _keepTombstones(String group, Map<String, dynamic> local,
    Map<String, dynamic> incoming) {
  if (group != 'hlc') return null;
  final localDead = local['deleted'] == true;
  if (localDead == (incoming['deleted'] == true)) return null;
  final dead = localDead ? local : incoming;
  final live = localDead ? incoming : local;
  final liveAdded = (live['addedAt'] as num?) ?? 0;
  final deadAdded = (dead['addedAt'] as num?) ?? 0;
  final int deletedAt;
  try {
    deletedAt = Hlc.parse(dead['hlc'] as String).millis;
  } on Object {
    return null;
  }
  if (liveAdded > deadAdded || liveAdded > deletedAt) return null;
  return !localDead; // take the incoming side only when it is the deletion
}

final Map<String, _Entity> _entities = {
  SyncEntity.tracks: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'contentHash',
        'originalHash',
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
      // Even volume (v12). Null on rows from older devices.
      'loudnessHlc': ['loudness'],
    },
    load: (db, p) async => (await (db.select(db.tracks)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) =>
        db.into(db.tracks).insertOnConflictUpdate(
            Track.fromJson(r).toCompanion(false)),
    countsTombstones: true,
    prefer: _keepTombstones,
    restampOverrides: true,
  ),
  SyncEntity.playlists: _Entity(
    groups: const {
      'hlc': ['deleted', 'name', 'createdAt'],
      // Cover colours (v6). Null on rows from older devices.
      'coverHlc': ['coverStyle'],
    },
    load: (db, p) async => (await (db.select(db.playlists)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) =>
        db.into(db.playlists).insertOnConflictUpdate(
            Playlist.fromJson(r).toCompanion(false)),
    countsTombstones: true,
  ),
  SyncEntity.playlistItems: _Entity(
    groups: const {
      'hlc': ['deleted', 'playlistId', 'position'],
      // What the item plays (M3). Null on rows from M2 devices, so their
      // writes never undo a resolution.
      'targetHlc': ['trackId', 'wantedId'],
    },
    load: (db, p) async => (await (db.select(db.playlistItems)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.playlistItems)
        .insertOnConflictUpdate(
            PlaylistItem.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.wantedSongs: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'sourceKey',
        'title',
        'artist',
        'album',
        'durationMs',
        'coverUrl',
        'addedAt',
        'addedBy',
      ],
      'stateHlc': ['state', 'claimedBy', 'claimedAt', 'resolvedTrackId'],
    },
    load: (db, p) async => (await (db.select(db.wantedSongs)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) =>
        db.into(db.wantedSongs).insertOnConflictUpdate(
            WantedSong.fromJson(r).toCompanion(false)),
    // A song only moves forward: resolved beats any other state whatever the
    // HLCs; between two resolutions the newer wins. Exception: the song was
    // added again after its track was deleted (a later addedAt), which
    // starts it over.
    prefer: (group, local, incoming) {
      if (group != 'stateHlc') return null;
      final l = local['state'] == WantedState.resolved;
      final i = incoming['state'] == WantedState.resolved;
      if (l == i) return null;
      final la = (local['addedAt'] as num?) ?? 0;
      final ia = (incoming['addedAt'] as num?) ?? 0;
      if (la != ia) {
        // The re-added (later) side wins unless it is itself resolved by now.
        return i ? ia >= la : ia > la;
      }
      return i;
    },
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
        db.into(db.trackStats).insertOnConflictUpdate(
            TrackStat.fromJson(r).toCompanion(false)),
  ),
  // One row per counted play, written only by the device that played.
  SyncEntity.plays: _Entity(
    groups: const {
      'hlc': ['deleted', 'trackId', 'deviceId', 'playedAt', 'listenedMs'],
    },
    load: (db, p) async => (await (db.select(db.plays)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) =>
        db.into(db.plays).insertOnConflictUpdate(Play.fromJson(r).toCompanion(false)),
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
        .insertOnConflictUpdate(
            TrackPlayCount.fromJson(r).toCompanion(false)),
  ),
  // The AniList list (0.7.0): the newest refresh wins, row by row.
  SyncEntity.animeShows: _Entity(
    groups: const {
      'hlc': [
        'deleted', 'mediaId', 'idMal', 'titleRomaji', 'titleEnglish',
        'titleNative', 'synonyms', 'episodes', 'mediaStatus', 'nextEpisode',
        'nextAiringAt', 'coverUrl', 'color', 'bannerUrl', 'season',
        'seasonYear', 'format', 'duration', 'progress', 'listStatus',
        'updatedAt', 'onList',
      ],
    },
    load: (db, p) async => (await (db.select(db.animeShows)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.animeShows)
        .insertOnConflictUpdate(AnimeShow.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.animeSettings: _Entity(
    groups: const {
      'hlc': ['deleted', 'value'],
    },
    load: (db, p) async => (await (db.select(db.animeSettings)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.animeSettings)
        .insertOnConflictUpdate(AnimeSetting.fromJson(r).toCompanion(false)),
  ),
  // Episodes (0.7.1): whole rows, the newest write wins.
  SyncEntity.animeEpisodes: _Entity(
    groups: const {
      'hlc': [
        'deleted', 'deviceId', 'mediaId', 'episode', 'path', 'size',
        'durationMs', 'source', 'releaseName', 'addedAt',
      ],
    },
    load: (db, p) async => (await (db.select(db.animeEpisodes)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.animeEpisodes)
        .insertOnConflictUpdate(AnimeEpisode.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.animeWatch: _Entity(
    groups: const {
      'hlc': [
        'deleted', 'mediaId', 'episode', 'positionMs', 'durationMs',
        'watchedHere', 'playedAt',
      ],
    },
    load: (db, p) async => (await (db.select(db.animeWatch)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.animeWatch)
        .insertOnConflictUpdate(AnimeWatchData.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.animeSources: _Entity(
    groups: const {
      'hlc': ['deleted', 'name', 'url', 'enabled', 'addedAt'],
      // The PC's checks: they never overrule a feed turned off or removed.
      'checkHlc': ['checkedAt', 'matches', 'error'],
    },
    load: (db, p) async => (await (db.select(db.animeSources)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.animeSources)
        .insertOnConflictUpdate(AnimeSource.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.animeRequests: _Entity(
    groups: const {
      'hlc': [
        'deleted', 'kind', 'link', 'title', 'mediaId', 'episodes', 'state',
        'error', 'runBy', 'createdAt', 'updatedAt',
      ],
      // Progress: it never overrules a stop or a removal.
      'progressHlc': ['sizeBytes', 'doneBytes'],
    },
    load: (db, p) async => (await (db.select(db.animeRequests)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.animeRequests)
        .insertOnConflictUpdate(AnimeRequest.fromJson(r).toCompanion(false)),
  ),
  // TV & Movies (v13). What the catalog says of a title and what you did with
  // it are apart: a refresh here never undoes your change elsewhere.
  SyncEntity.tvTitles: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'kind',
      ],
      'infoHlc': [
        'name',
        'year',
        'posterUrl',
        'backgroundUrl',
        'summary',
        'genres',
        'runtime',
        'airing',
        'country',
        'releasedAt',
      ],
      'statusHlc': [
        'myStatus',
        'addedAt',
        'changedAt',
      ],
    },
    load: (db, p) async => (await (db.select(db.tvTitles)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.tvTitles)
        .insertOnConflictUpdate(TvTitle.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.tvEpisodes: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'titleId',
        'season',
        'number',
        'name',
        'airsAt',
        'pictureUrl',
      ],
    },
    load: (db, p) async => (await (db.select(db.tvEpisodes)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.tvEpisodes)
        .insertOnConflictUpdate(TvEpisode.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.tvFiles: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'deviceId',
        'titleId',
        'season',
        'number',
        'path',
        'size',
        'durationMs',
        'source',
        'releaseName',
        'addedAt',
      ],
    },
    load: (db, p) async => (await (db.select(db.tvFiles)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.tvFiles)
        .insertOnConflictUpdate(TvFile.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.tvWatch: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'titleId',
        'season',
        'number',
        'positionMs',
        'durationMs',
        'watched',
        'playedAt',
      ],
    },
    load: (db, p) async => (await (db.select(db.tvWatch)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.tvWatch)
        .insertOnConflictUpdate(TvWatchData.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.tvRequests: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'kind',
        'link',
        'title',
        'titleId',
        'episodes',
        'state',
        'error',
        'runBy',
        'createdAt',
        'updatedAt',
      ],
      'progressHlc': [
        'sizeBytes',
        'doneBytes',
      ],
    },
    load: (db, p) async => (await (db.select(db.tvRequests)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.tvRequests)
        .insertOnConflictUpdate(TvRequest.fromJson(r).toCompanion(false)),
  ),
  SyncEntity.tvFeeds: _Entity(
    groups: const {
      'hlc': [
        'deleted',
        'kind',
        'name',
        'url',
        'enabled',
        'addedAt',
      ],
      'checkHlc': [
        'checkedAt',
        'matches',
        'error',
      ],
    },
    load: (db, p) async => (await (db.select(db.tvFeeds)
              ..where((t) => t.id.equals(p['id'] as String)))
            .getSingleOrNull())
        ?.toJson(),
    save: (db, r) => db
        .into(db.tvFeeds)
        .insertOnConflictUpdate(TvFeed.fromJson(r).toCompanion(false)),
  ),
};
