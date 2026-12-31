import 'dart:convert';

import '../core/cover_url.dart';
import '../core/hashing.dart';
import '../core/hlc.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/db/tables.dart';
import '../library/content_store.dart';

/// Rows per `GET /changes` page.
const kChangePageSize = 500;

/// A `GET /changes` page stops growing once its rows' payloads reach this
/// many bytes (at least one row is always sent), so it stays well under
/// the client's limit even with long anime descriptions.
const kChangePageTargetBytes = 2 * 1024 * 1024;

/// Incoming changes stamped further ahead than this are refused (spec §4.4,
/// decision D2): a peer with a broken clock must not poison everyone's HLCs.
const kMaxFutureMillis = 24 * 3600 * 1000;

/// Entities that sync, named like the `changes.entity` values the repository
/// writes (= table names). Constants only: never interpolated from the wire
/// into SQL.
abstract final class SyncEntity {
  static const tracks = 'tracks';
  static const playlists = 'playlists';
  static const playlistItems = 'playlist_items';
  static const trackStats = 'track_stats';
  static const trackPlayCounts = 'track_play_counts';
  static const wantedSongs = 'wanted_songs';
  static const plays = 'plays';
  static const trustedDevices = 'trusted_devices';
  static const revokedDevices = 'revoked_devices';
  static const animeShows = 'anime_shows';
  static const animeSettings = 'anime_settings';
  static const animeEpisodes = 'anime_episodes';
  static const animeWatch = 'anime_watch';
  static const animeSources = 'anime_sources';
  static const animeRequests = 'anime_requests';

  /// The music library: what the Music sync carries (after 0.7.9).
  static const music = {
    tracks,
    playlists,
    playlistItems,
    trackStats,
    trackPlayCounts,
    wantedSongs,
    plays,
  };

  /// The anime part: what the Anime sync carries (after 0.7.9).
  static const anime = {
    animeShows,
    animeSettings,
    animeEpisodes,
    animeWatch,
    animeSources,
    animeRequests,
  };

  /// Who belongs to the group of paired devices: shared, so it rides with
  /// both syncs.
  static const shared = {
    trustedDevices,
    revokedDevices,
  };

  static const all = {...music, ...anime, ...shared};
}

/// One change as sent on the wire. [payload] is the full row (drift JSON,
/// camelCase keys) including its per-group HLCs.
class ChangeRow {
  const ChangeRow({
    required this.seq,
    required this.entity,
    required this.entityId,
    required this.hlc,
    required this.originDevice,
    required this.payload,
  });

  /// From this device's change log.
  factory ChangeRow.fromChange(Change c) => ChangeRow(
        seq: c.seq,
        entity: c.entity,
        entityId: c.entityId,
        hlc: c.hlc,
        originDevice: c.originDevice,
        payload: jsonDecode(c.payload) as Map<String, dynamic>,
      );

  /// The sender's local `seq`.
  final int seq;
  final String entity;
  final String entityId;
  final String hlc;
  final String originDevice;
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() => {
        'seq': seq,
        'entity': entity,
        'id': entityId,
        'hlc': hlc,
        'origin': originDevice,
        'payload': payload,
      };
}

enum RejectReason {
  /// Not a well-formed change object.
  malformed,
  unknownEntity,

  /// Missing field, wrong type, or a value out of range.
  badPayload,

  /// `payload` id fields do not match the change's `id`.
  idMismatch,
  badContentHash,

  /// `tracks.id` is not `UUIDv5(namespace, content_hash)`.
  badTrackId,
  badExtension,
  badHlc,

  /// An HLC is more than [kMaxFutureMillis] ahead of this device's clock.
  future,
}

class RejectedChange {
  const RejectedChange(this.reason, this.detail, {this.seq, this.entity});
  final RejectReason reason;
  final String detail;
  final int? seq;
  final String? entity;

  @override
  String toString() =>
      'RejectedChange(${reason.name}, $entity#$seq: $detail)';
}

/// A decoded page. Bad rows land in [rejected] one by one; they never fail
/// the page.
class ChangePage {
  const ChangePage({
    required this.changes,
    required this.nextAfter,
    required this.more,
    this.rejected = const [],
    this.domain,
  });

  final List<ChangeRow> changes;

  /// The sync this page belongs to (`music`, `anime`), as the sender says;
  /// null from a sender on 0.7.9 or older, which ignores `?domain=` and sends
  /// every entity.
  final String? domain;

  /// Watermark to ask for next (`GET /changes?after=`): the highest sender
  /// `seq` in this page, valid rows or not.
  final int nextAfter;
  final bool more;
  final List<RejectedChange> rejected;
}

abstract final class ChangeCodec {
  static String encodePage(List<ChangeRow> changes,
          {required int nextAfter, required bool more, String? domain}) =>
      jsonEncode({
        'changes': [for (final c in changes) c.toJson()],
        'nextAfter': nextAfter,
        'more': more,
        'domain': ?domain,
      });

  /// The HLCs inside [row]'s payload (the per-group stamps such as `hlc`,
  /// `progressHlc` or `checkHlc`), in schema order; nulls left out.
  static List<String> payloadHlcs(ChangeRow row) => [
        for (final MapEntry(key: name, value: type)
            in (_schemas[row.entity] ?? const <String, _T>{}).entries)
          if (type.isHlc && row.payload[name] is String)
            row.payload[name] as String,
      ];

  /// Decodes and validates a page. Throws [FormatException] only when the
  /// envelope itself is unreadable.
  static ChangePage decodePage(String body, {required int nowMillis}) {
    final root = jsonDecode(body);
    if (root is! Map<String, dynamic> ||
        root['changes'] is! List<dynamic> ||
        root['nextAfter'] is! int ||
        root['more'] is! bool ||
        (root['domain'] != null && root['domain'] is! String)) {
      throw const FormatException('bad change page envelope');
    }
    final accepted = <ChangeRow>[];
    final rejected = <RejectedChange>[];
    for (final raw in root['changes'] as List<dynamic>) {
      final r = decodeRow(raw, nowMillis: nowMillis);
      if (r is ChangeRow) {
        accepted.add(r);
      } else {
        rejected.add(r as RejectedChange);
      }
    }
    return ChangePage(
      changes: accepted,
      nextAfter: root['nextAfter'] as int,
      more: root['more'] as bool,
      rejected: rejected,
      domain: root['domain'] as String?,
    );
  }

  /// Returns a [ChangeRow] whose payload holds only known fields, or a
  /// [RejectedChange].
  static Object decodeRow(Object? raw, {required int nowMillis}) {
    if (raw is! Map<String, dynamic>) {
      return const RejectedChange(RejectReason.malformed, 'not an object');
    }
    final seq = raw['seq'];
    final entity = raw['entity'];
    final id = raw['id'];
    final hlc = raw['hlc'];
    final origin = raw['origin'];
    final payload = raw['payload'];
    if (seq is! int ||
        entity is! String ||
        id is! String ||
        hlc is! String ||
        origin is! String ||
        payload is! Map<String, dynamic>) {
      return RejectedChange(RejectReason.malformed, 'missing or mistyped field',
          seq: seq is int ? seq : null, entity: entity is String ? entity : null);
    }
    RejectedChange reject(RejectReason reason, String detail) =>
        RejectedChange(reason, detail, seq: seq, entity: entity);

    final schema = _schemas[entity];
    if (schema == null) return reject(RejectReason.unknownEntity, entity);
    if (id.isEmpty || origin.isEmpty) {
      return reject(RejectReason.malformed, 'empty id or origin');
    }

    // Field types; unknown (newer-schema) fields are dropped.
    final clean = <String, dynamic>{};
    for (final MapEntry(key: name, value: type) in schema.entries) {
      final v = payload[name];
      if (!type.accepts(v)) {
        return reject(RejectReason.badPayload, '$name: ${type.name} expected');
      }
      clean[name] = v;
    }

    // HLCs: parsable and not from the far future.
    final hlcs = <String>[
      hlc,
      for (final MapEntry(key: name, value: type) in schema.entries)
        if (type.isHlc && clean[name] != null) clean[name] as String,
    ];
    for (final h in hlcs) {
      final Hlc parsed;
      try {
        parsed = Hlc.parse(h);
      } on FormatException {
        return reject(RejectReason.badHlc, h);
      }
      if (parsed.deviceId.isEmpty) return reject(RejectReason.badHlc, h);
      if (parsed.millis > nowMillis + kMaxFutureMillis) {
        return reject(RejectReason.future, h);
      }
    }

    // Identity and entity-specific rules.
    final problem = switch (entity) {
      SyncEntity.tracks => _checkTrack(id, clean),
      SyncEntity.wantedSongs => _checkWanted(id, clean),
      SyncEntity.playlistItems => clean['id'] != id
          ? (RejectReason.idMismatch, id)
          : clean['wantedId'] != null && clean['wantedId'] != clean['trackId']
              ? (RejectReason.badPayload, 'trackId of a pending item')
              : null,
      SyncEntity.plays => clean['id'] != id
          ? (RejectReason.idMismatch, id)
          : (clean['playedAt'] as int) > nowMillis + kMaxFutureMillis
              ? (RejectReason.future, 'playedAt')
              : null,
      SyncEntity.trackPlayCounts =>
        id == '${clean['trackId']}|${clean['deviceId']}'
            ? null
            : (RejectReason.idMismatch, id),
      SyncEntity.trustedDevices => clean['deviceId'] != id
          ? (RejectReason.idMismatch, id)
          : isHexSha256(clean['certFingerprint'] as String)
              ? null
              : (RejectReason.badPayload, 'certFingerprint'),
      SyncEntity.revokedDevices =>
        clean['deviceId'] == id ? null : (RejectReason.idMismatch, id),
      SyncEntity.animeShows => clean['id'] == id && '${clean['mediaId']}' == id
          ? null
          : (RejectReason.idMismatch, id),
      SyncEntity.animeEpisodes => clean['id'] == id &&
              '${clean['deviceId']}|${clean['mediaId']}|${clean['episode']}' ==
                  id
          ? null
          : (RejectReason.idMismatch, id),
      SyncEntity.animeWatch => clean['id'] == id &&
              '${clean['mediaId']}|${clean['episode']}' == id
          ? null
          : (RejectReason.idMismatch, id),
      // Its id names a folder on the device that downloads it.
      SyncEntity.animeRequests => clean['id'] == id && isSafeId(id)
          ? null
          : (RejectReason.idMismatch, id),
      _ => clean['id'] == id ? null : (RejectReason.idMismatch, id),
    };
    if (problem != null) return reject(problem.$1, problem.$2);

    return ChangeRow(
      seq: seq,
      entity: entity,
      entityId: id,
      hlc: hlc,
      originDevice: origin,
      payload: clean,
    );
  }

  static (RejectReason, String)? _checkWanted(
      String id, Map<String, dynamic> p) {
    if (p['id'] != id) return (RejectReason.idMismatch, id);
    final source = p['sourceKey'] as String;
    if (source.isEmpty || wantedIdForSource(source) != id) {
      return (RejectReason.idMismatch, id);
    }
    if (!WantedState.all.contains(p['state'])) {
      return (RejectReason.badPayload, 'state');
    }
    // A cover from anywhere but the catalog's image hosts is dropped, the
    // rest of the row kept: it would be fetched by every device.
    final cover = p['coverUrl'] as String?;
    if (cover != null && !isAllowedCoverUrl(cover)) p['coverUrl'] = null;
    return null;
  }

  static (RejectReason, String)? _checkTrack(
      String id, Map<String, dynamic> p) {
    if (p['id'] != id) return (RejectReason.idMismatch, id);
    final hash = p['contentHash'] as String;
    if (!isHexSha256(hash)) return (RejectReason.badContentHash, hash);
    final original = p['originalHash'] as String?;
    if (original != null && !isHexSha256(original)) {
      return (RejectReason.badContentHash, original);
    }
    if (trackIdForHash(original ?? hash) != id) {
      return (RejectReason.badTrackId, id);
    }
    final ext = p['fileExt'] as String;
    // Lowercase only: the store path is built from it on every device.
    if (ext != ext.toLowerCase() || !ContentStore.isAudioExtension(ext)) {
      return (RejectReason.badExtension, ext);
    }
    return null;
  }
}

// ----------------------------------------------------------------- schemas

final class _T {
  const _T(this.name, this._test, {this.isHlc = false});
  final String name;
  final bool Function(Object? v) _test;
  final bool isHlc;
  bool accepts(Object? v) => _test(v);
}

const _maxText = 4096;

bool _isStr(Object? v) => v is String && v.length <= _maxText;
bool _isId(Object? v) => v is String && v.isNotEmpty && v.length <= 200;
bool _isCount(Object? v) => v is int && v >= 0;

const _id = _T('id', _isId);
const _str = _T('string', _isStr);
const _count = _T('non-negative int', _isCount);
const _bool = _T('bool', _isBool);
const _hlc = _T('HLC', _isId, isHlc: true);
const _strN = _T('string or null', _isStrN);
const _countN = _T('non-negative int or null', _isCountN);
const _hlcN = _T('HLC or null', _isIdN, isHlc: true);
const _idN = _T('id or null', _isIdN);

bool _isBool(Object? v) => v is bool;
bool _isStrN(Object? v) => v == null || _isStr(v);
bool _isCountN(Object? v) => v == null || _isCount(v);
bool _isIdN(Object? v) => v == null || _isId(v);

/// Expected payload fields per entity (drift `toJson` keys).
const Map<String, Map<String, _T>> _schemas = {
  SyncEntity.tracks: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'contentHash': _str,
    'originalHash': _strN,
    'mediaKind': _str,
    'fileExt': _str,
    'fileSize': _count,
    'addedAt': _count,
    'durationMs': _count,
    'tagsHlc': _hlc,
    'title': _str,
    'artist': _str,
    'album': _str,
    'albumArtist': _str,
    'trackNo': _countN,
    'discNo': _countN,
    'year': _countN,
    'genre': _str,
    'mbHlc': _hlcN,
    'mbRecordingId': _strN,
    // v12: even volume (dropped by older devices, as unknown fields).
    'loudnessHlc': _hlcN,
    'loudness': _strN,
  },
  SyncEntity.playlists: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'name': _str,
    'createdAt': _count,
    // v6: cover colours (dropped by older devices, as unknown fields).
    'coverHlc': _hlcN,
    'coverStyle': _countN,
  },
  SyncEntity.playlistItems: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'playlistId': _id,
    'trackId': _id,
    'position': _id,
    'targetHlc': _hlcN,
    'wantedId': _idN,
  },
  SyncEntity.wantedSongs: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'sourceKey': _str,
    'title': _str,
    'artist': _str,
    'album': _str,
    'durationMs': _count,
    'coverUrl': _strN,
    'addedAt': _count,
    'addedBy': _id,
    'stateHlc': _hlc,
    'state': _str,
    'claimedBy': _idN,
    'claimedAt': _countN,
    'resolvedTrackId': _idN,
  },
  SyncEntity.trackStats: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'favoriteHlc': _hlcN,
    'favorite': _bool,
    'playbackHlc': _hlcN,
    'lastPlayedAt': _countN,
    'positionMs': _count,
  },
  SyncEntity.plays: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'trackId': _id,
    'deviceId': _id,
    'playedAt': _count,
    'listenedMs': _count,
  },
  SyncEntity.trackPlayCounts: {
    'trackId': _id,
    'deviceId': _id,
    'playCount': _count,
    'hlc': _hlc,
  },
  SyncEntity.trustedDevices: {
    'deviceId': _id,
    'certFingerprint': _str,
    'name': _str,
    'addedBy': _id,
    'hlc': _hlc,
  },
  SyncEntity.revokedDevices: {
    'deviceId': _id,
    'revokedBy': _id,
    'hlc': _hlc,
  },
  SyncEntity.animeShows: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'mediaId': _count,
    'idMal': _countN,
    'titleRomaji': _str,
    'titleEnglish': _strN,
    'titleNative': _strN,
    'synonyms': _str,
    'episodes': _countN,
    'mediaStatus': _strN,
    'nextEpisode': _countN,
    'nextAiringAt': _countN,
    'coverUrl': _strN,
    'color': _strN,
    'bannerUrl': _strN,
    'season': _strN,
    'seasonYear': _countN,
    'format': _strN,
    'duration': _countN,
    'progress': _count,
    'listStatus': _str,
    'updatedAt': _count,
    'onList': _bool,
  },
  SyncEntity.animeSettings: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'value': _str,
  },
  SyncEntity.animeEpisodes: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'deviceId': _id,
    'mediaId': _count,
    'episode': _count,
    'path': _str,
    'size': _count,
    'durationMs': _countN,
    'source': _str,
    'releaseName': _strN,
    'addedAt': _count,
  },
  SyncEntity.animeWatch: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'mediaId': _count,
    'episode': _count,
    'positionMs': _count,
    'durationMs': _count,
    'watchedHere': _bool,
    'playedAt': _count,
  },
  SyncEntity.animeSources: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'name': _str,
    'url': _str,
    'enabled': _bool,
    'addedAt': _count,
    'checkedAt': _countN,
    'matches': _count,
    'error': _strN,
    'checkHlc': _hlcN,
  },
  SyncEntity.animeRequests: {
    'id': _id,
    'hlc': _hlc,
    'deleted': _bool,
    'kind': _str,
    'link': _str,
    'title': _str,
    'mediaId': _countN,
    'episodes': _str,
    'state': _str,
    'sizeBytes': _countN,
    'doneBytes': _count,
    'error': _strN,
    'runBy': _strN,
    'createdAt': _count,
    'updatedAt': _count,
    'progressHlc': _hlcN,
  },
};
