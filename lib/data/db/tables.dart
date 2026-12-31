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
  // id = trackIdForHash(originalHash ?? contentHash) — deterministic
  // (lib/core/ids.dart).
  TextColumn get contentHash => text()();

  /// Hash of the first file, once the file was replaced (M3 quality
  /// upgrade): the id stays derived from it, so playlists, favorite and
  /// play counts follow the new file.
  TextColumn get originalHash => text().nullable()();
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

  // --- group "loudness" (v12): measured by the PC, see `Loudness`.
  TextColumn get loudnessHlc => text().nullable()();
  TextColumn get loudness => text().nullable()();
}

class Playlists extends Table with Synced {
  TextColumn get name => text()();
  IntColumn get createdAt => integer()();

  // --- group "cover" (v6): its own HLC, so that devices without it (null)
  // never undo a choice.
  TextColumn get coverHlc => text().nullable()();

  /// Index in the cover colour presets; null: picked from the id.
  IntColumn get coverStyle => integer().nullable()();
}

class PlaylistItems extends Table with Synced {
  TextColumn get playlistId => text()();
  TextColumn get position => text()(); // fractional index
  // --- group "target" (v3): what the item plays. Its own group so that a
  // concurrent move never undoes a resolution. Null on M2-era rows.
  TextColumn get targetHlc => text().nullable()();

  /// The track, or, while [wantedId] is set, the wanted song's id as a
  /// placeholder: M2 peers know no such track and simply hide the item.
  TextColumn get trackId => text()();

  /// Set while the item waits for its song to be downloaded (M3).
  TextColumn get wantedId => text().nullable()();
}

/// `wanted_songs.state` values. A song only leaves [resolved] by deletion.
abstract final class WantedState {
  static const wanted = 'wanted';
  static const downloading = 'downloading';
  static const notFound = 'not_found';
  static const resolved = 'resolved';
  static const all = {wanted, downloading, notFound, resolved};
}

/// A song the user added from search or an imported link before any device
/// has its file (M3, decision D1). Synced. id = wantedIdForSource(sourceKey).
class WantedSongs extends Table with Synced {
  /// Where the song comes from, e.g. `ytm:<videoId>`.
  TextColumn get sourceKey => text()();
  TextColumn get title => text()();
  TextColumn get artist => text().withDefault(const Constant(''))();
  TextColumn get album => text().withDefault(const Constant(''))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  TextColumn get coverUrl => text().nullable()();
  IntColumn get addedAt => integer()(); // epoch ms
  TextColumn get addedBy => text()(); // device id
  // --- group "state" ---
  TextColumn get stateHlc => text()();
  TextColumn get state => text().withDefault(const Constant(WantedState.wanted))();
  TextColumn get claimedBy => text().nullable()();
  IntColumn get claimedAt => integer().nullable()();
  TextColumn get resolvedTrackId => text().nullable()();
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

/// One counted play (M4 play history, schema v5). Synced. Written only by
/// the device that played: created when the play counts, and its
/// [listenedMs] updated when the song stops or changes.
class Plays extends Table with Synced {
  TextColumn get trackId => text()();
  TextColumn get deviceId => text()();

  /// When the song started playing, epoch ms.
  IntColumn get playedAt => integer()();

  /// Time actually listened (seeks excluded), ms.
  IntColumn get listenedMs => integer().withDefault(const Constant(0))();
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
  /// 'store': a file SnyBy saved, path RELATIVE to libraryRoot, POSIX
  /// separators: `Artist/Album/01 Title.ext` (Windows, 0.7.8) or
  /// `objects/ab/<hash>.ext`.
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

// ------------------------------------------------------------ anime (0.7.0)

/// A show on the user's AniList Watching list (spec §4.2), id = AniList's
/// media id. Synced as a whole row: the newest refresh, from any device,
/// wins. A show that left the list stays with [onList] false.
class AnimeShows extends Table with Synced {
  IntColumn get mediaId => integer()();
  IntColumn get idMal => integer().nullable()();
  TextColumn get titleRomaji => text()();
  TextColumn get titleEnglish => text().nullable()();
  TextColumn get titleNative => text().nullable()();

  /// JSON list of strings.
  TextColumn get synonyms => text().withDefault(const Constant('[]'))();
  IntColumn get episodes => integer().nullable()();
  TextColumn get mediaStatus => text().nullable()();
  IntColumn get nextEpisode => integer().nullable()();

  /// Epoch ms.
  IntColumn get nextAiringAt => integer().nullable()();
  TextColumn get coverUrl => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get bannerUrl => text().nullable()();
  TextColumn get season => text().nullable()();
  IntColumn get seasonYear => integer().nullable()();
  TextColumn get format => text().nullable()();
  IntColumn get duration => integer().nullable()();
  IntColumn get progress => integer().withDefault(const Constant(0))();

  /// CURRENT or REPEATING.
  TextColumn get listStatus => text()();

  /// When the user last changed it on AniList, epoch ms.
  IntColumn get updatedAt => integer()();
  BoolColumn get onList => boolean().withDefault(const Constant(true))();
}

/// Anime settings shared by every device (the AniList username), one row
/// per key. Synced; the newest write wins.
class AnimeSettings extends Table with Synced {
  TextColumn get value => text()();
}

// --------------------------------------------------- anime episodes (0.7.1)

/// An episode file one device has (plan 0.7.1, E3, E7). id =
/// `<deviceId>|<mediaId>|<episode>`: written only by that device, so the
/// others know where an episode is. [path] is that device's own path.
class AnimeEpisodes extends Table with Synced {
  TextColumn get deviceId => text()();
  IntColumn get mediaId => integer()();
  IntColumn get episode => integer()();
  TextColumn get path => text()();
  IntColumn get size => integer()();
  IntColumn get durationMs => integer().nullable()();

  /// folder, link or feed.
  TextColumn get source => text()();

  /// The release's file name, as read.
  TextColumn get releaseName => text().nullable()();
  IntColumn get addedAt => integer()();
}

/// Where you stopped in an episode, id = `<mediaId>|<episode>`. The newest
/// write wins, from any device.
class AnimeWatch extends Table with Synced {
  IntColumn get mediaId => integer()();
  IntColumn get episode => integer()();
  IntColumn get positionMs => integer()();
  IntColumn get durationMs => integer()();

  /// Watched in SnyBy (90 % or the ending chapter); AniList isn't told (A3).
  BoolColumn get watchedHere => boolean().withDefault(const Constant(false))();
  IntColumn get playedAt => integer()();
}

/// A release feed you added (E5). id = a random uuid.
class AnimeSources extends Table with Synced {
  TextColumn get name => text()();
  TextColumn get url => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  IntColumn get addedAt => integer()();
  IntColumn get checkedAt => integer().nullable()();

  /// Items matched to a show at the last check.
  IntColumn get matches => integer().withDefault(const Constant(0))();

  /// Why the last check failed, or null.
  TextColumn get error => text().nullable()();

  /// HLC of [checkedAt], [matches] and [error] (0.7.2): the PC's checks
  /// have their own group, so they never overrule turning a feed off or
  /// removing it on another device.
  TextColumn get checkHlc => text().nullable()();
}

/// A download asked for (E4): a magnet, a `.torrent` or a direct link.
/// id = a random uuid. Any device can add one; a PC runs it.
class AnimeRequests extends Table with Synced {
  /// magnet, torrent or direct.
  TextColumn get kind => text()();
  TextColumn get link => text()();
  TextColumn get title => text()();
  IntColumn get mediaId => integer().nullable()();

  /// JSON list of episode numbers wanted from it (a batch has several).
  TextColumn get episodes => text().withDefault(const Constant('[]'))();

  /// waiting, downloading, done, failed or stopped.
  TextColumn get state => text()();
  IntColumn get sizeBytes => integer().nullable()();
  IntColumn get doneBytes => integer().withDefault(const Constant(0))();
  TextColumn get error => text().nullable()();

  /// The device running it, once one does.
  TextColumn get runBy => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  /// HLC of [sizeBytes] and [doneBytes] (0.7.2): progress has its own
  /// group, so it never overrules a stop or a removal from another device.
  TextColumn get progressHlc => text().nullable()();
}

// ------------------------------------------------------ TV & Movies (v13)

/// A series or a movie (plan TV & Movies, Task 2). id = IMDb's
/// (`tt1727587`), or `my-<uuid>` for one typed in by hand. Your list is the
/// titles whose [myStatus] is not `none`: SnyBy is its only record.
///
/// Three groups, so that reading a title again on one device never undoes
/// what you did with it on another.
class TvTitles extends Table with Synced {
  /// series or movie.
  TextColumn get kind => text()();

  // --- group "info": what the catalog says (or what you typed).
  TextColumn get infoHlc => text().nullable()();
  TextColumn get name => text()();

  /// The first year.
  IntColumn get year => integer().nullable()();
  TextColumn get posterUrl => text().nullable()();
  TextColumn get backgroundUrl => text().nullable()();
  TextColumn get summary => text().withDefault(const Constant(''))();

  /// JSON list of strings.
  TextColumn get genres => text().withDefault(const Constant('[]'))();

  /// Minutes.
  IntColumn get runtime => integer().nullable()();

  /// A series': Continuing, Ended…, as the catalog says.
  TextColumn get airing => text().nullable()();
  TextColumn get country => text().nullable()();

  /// Epoch ms.
  IntColumn get releasedAt => integer().nullable()();

  // --- group "status": yours.
  TextColumn get statusHlc => text().nullable()();

  /// none (not on your list), toWatch, watching or watched.
  TextColumn get myStatus => text().withDefault(const Constant('none'))();

  /// When it was put on your list, and when its status last changed.
  IntColumn get addedAt => integer().nullable()();
  IntColumn get changedAt => integer().nullable()();
}

/// An episode of a series, id = `<title>|<season>|<number>`. Specials are
/// season 0, from number 1. A movie has no row: its files and position are
/// season 0, number 0.
class TvEpisodes extends Table with Synced {
  TextColumn get titleId => text()();
  IntColumn get season => integer()();
  IntColumn get number => integer()();
  TextColumn get name => text().withDefault(const Constant(''))();

  /// Epoch ms; null when not known.
  IntColumn get airsAt => integer().nullable()();
  TextColumn get pictureUrl => text().nullable()();
}

/// A video file one device has, id = `<deviceId>|<title>|<season>|<number>`:
/// written only by that device. [path] is that device's own path.
class TvFiles extends Table with Synced {
  TextColumn get deviceId => text()();
  TextColumn get titleId => text()();
  IntColumn get season => integer()();
  IntColumn get number => integer()();
  TextColumn get path => text()();
  IntColumn get size => integer()();
  IntColumn get durationMs => integer().nullable()();

  /// folder, link, feed or copy.
  TextColumn get source => text()();
  TextColumn get releaseName => text().nullable()();
  IntColumn get addedAt => integer()();
}

/// Where you stopped, id = `<title>|<season>|<number>`. The newest write
/// wins, from any device.
class TvWatch extends Table with Synced {
  TextColumn get titleId => text()();
  IntColumn get season => integer()();
  IntColumn get number => integer()();
  IntColumn get positionMs => integer()();
  IntColumn get durationMs => integer()();
  BoolColumn get watched => boolean().withDefault(const Constant(false))();
  IntColumn get playedAt => integer()();
}

/// A download asked for; like [AnimeRequests], but the episodes wanted
/// have a season. id = a random uuid.
class TvRequests extends Table with Synced {
  /// magnet, torrent or direct.
  TextColumn get kind => text()();
  TextColumn get link => text()();
  TextColumn get title => text()();
  TextColumn get titleId => text().nullable()();

  /// JSON list of `[season, number]` wanted from it.
  TextColumn get episodes => text().withDefault(const Constant('[]'))();

  /// waiting, downloading, done, failed or stopped.
  TextColumn get state => text()();
  IntColumn get sizeBytes => integer().nullable()();
  IntColumn get doneBytes => integer().withDefault(const Constant(0))();
  TextColumn get error => text().nullable()();
  TextColumn get runBy => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  /// HLC of [sizeBytes] and [doneBytes]: progress never overrules a stop.
  TextColumn get progressHlc => text().nullable()();
}

/// A source you added: an RSS feed, or an address to search. id = a random
/// uuid. A key it needs is never here: it stays on the device it was typed
/// on.
class TvFeeds extends Table with Synced {
  /// feed or search.
  TextColumn get kind => text()();
  TextColumn get name => text()();
  TextColumn get url => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  IntColumn get addedAt => integer()();

  // --- group "check": the last check, never overruling your changes.
  TextColumn get checkHlc => text().nullable()();
  IntColumn get checkedAt => integer().nullable()();
  IntColumn get matches => integer().withDefault(const Constant(0))();
  TextColumn get error => text().nullable()();
}

/// The iPhone's own Music library standing in for a track's file
/// (songs synced from Finder or iTunes, DRM-free purchases). Local only:
/// never in `changes`, never synced, never served to a peer; the track
/// row, its plays and playlists stay the same on every device. One row per
/// track: the song that plays it ([persistentId], the Music library's
/// persistent id) while the track's file is still [contentHash]; with no
/// song, a track whose file was replaced by a better one (downloaded, not
/// matched while that file stays); or, with [neverMatch], a track the user
/// wants downloaded ("Download anyway").
@DataClassName('DeviceLibraryMatch')
class DeviceLibraryMatches extends Table {
  TextColumn get trackId => text()();

  /// The track's content when it was matched. A new file with the same
  /// audio ([fileExt], [durationMs]: tags written into it) keeps the
  /// match; another one (a replacement) is downloaded.
  TextColumn get contentHash => text()();

  /// The track's format and length when it was matched.
  TextColumn get fileExt => text().withDefault(const Constant(''))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();

  /// Null with [neverMatch].
  TextColumn get persistentId => text().nullable()();
  BoolColumn get neverMatch => boolean().withDefault(const Constant(false))();

  /// Epoch ms.
  IntColumn get matchedAt => integer()();
  @override
  Set<Column> get primaryKey => {trackId};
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
  /// Highest `changes.seq` of theirs already merged here, up to 0.7.9.
  /// Since then each sync keeps its own in [PeerDomains]; this is only read
  /// once, to start them from it.
  IntColumn get lastSyncedSeqFromThem =>
      integer().withDefault(const Constant(0))();
  /// Why pulling from this peer is paused (e.g. `bulk_delete`), or null.
  TextColumn get pausedReason => text().nullable()();
  IntColumn get pendingDeletes => integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {deviceId};
}

/// How far each sync (music, anime; after 0.7.9) got with a paired device. Local
/// only: never synced. One row per device and domain, created on first use.
@DataClassName('PeerDomain')
class PeerDomains extends Table {
  TextColumn get deviceId => text()();

  /// `SyncDomain.name`.
  TextColumn get domain => text()();

  /// Highest `changes.seq` of theirs already merged here for this domain.
  IntColumn get seqFromThem => integer().withDefault(const Constant(0))();

  /// Highest `changes.seq` of ours they were sent for this domain (pending
  /// changes are this domain's rows after it).
  IntColumn get seqSent => integer().withDefault(const Constant(0))();

  /// When this domain last finished a sync with them (epoch ms).
  IntColumn get syncedAt => integer().nullable()();
  @override
  Set<Column> get primaryKey => {deviceId, domain};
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
/// [kSyncLogKeep] rows, except the bulk-deletion guard's own entries
/// ([SyncLogKind.deleted]) younger than [kBulkDeleteWindow], which it counts.
@DataClassName('SyncLogEntry')
class SyncLog extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get at => integer()(); // epoch ms
  TextColumn get kind => textEnum<SyncLogKind>()();
  TextColumn get peerId => text().nullable()();
  TextColumn get summary => text()();

  /// For [SyncLogKind.deleted]: tombstones and file replacements counted by
  /// the bulk-deletion guard (0 once the user approved them).
  IntColumn get itemCount => integer().withDefault(const Constant(0))();

  /// The sync it is about (`music`, `anime`; after 0.7.9), or null for both
  /// (pairing, the sync clock).
  TextColumn get domain => text().nullable()();
}

const kSyncLogKeep = 500;

/// How far back the bulk-deletion guard counts a peer's deletions.
const kBulkDeleteWindow = Duration(hours: 24);
