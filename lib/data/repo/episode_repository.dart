import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/ids.dart';
import '../db/database.dart';
import 'library_repository.dart';

/// Where an episode came from (plan 0.7.1).
/// `copy`: copied from another device, to play it here (0.7.8).
enum EpisodeSource { folder, link, feed, copy }

/// What a download is (plan 0.7.1, E4).
enum RequestKind { magnet, torrent, direct }

enum RequestState { waiting, downloading, done, failed, stopped }

/// Share of an episode that counts as watched (spec §6).
const kWatchedShare = 0.9;

/// The Anime part's episodes (0.7.1): files each device has, where you
/// stopped, the feeds you added and the downloads asked for. All synced
/// through the change log.
class EpisodeRepository {
  EpisodeRepository(this.repo, {int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LibraryRepository repo;
  final int Function() _now;
  AppDatabase get db => repo.db;
  String get deviceId => repo.deviceId;

  static const _episodes = 'anime_episodes';
  static const _watch = 'anime_watch';
  static const _sources = 'anime_sources';
  static const _requests = 'anime_requests';

  String _stamp() => repo.clock.send().toString();

  static String episodeId(String deviceId, int mediaId, int episode) =>
      '$deviceId|$mediaId|$episode';

  static String watchId(int mediaId, int episode) => '$mediaId|$episode';

  // ------------------------------------------------------------ files

  /// Records that this device has [episode] of [mediaId] at [path]. A file
  /// already recorded for that episode here is replaced.
  Future<AnimeEpisode> addEpisodeFile({
    required int mediaId,
    required int episode,
    required String path,
    required int size,
    required EpisodeSource source,
    int? durationMs,
    String? releaseName,
  }) =>
      db.transaction(() async {
        final row = AnimeEpisode(
          id: episodeId(deviceId, mediaId, episode),
          hlc: _stamp(),
          deleted: false,
          deviceId: deviceId,
          mediaId: mediaId,
          episode: episode,
          path: path,
          size: size,
          durationMs: durationMs,
          source: source.name,
          releaseName: releaseName,
          addedAt: _now(),
        );
        await db
            .into(db.animeEpisodes)
            .insertOnConflictUpdate(row.toCompanion(false));
        await repo.recordChange(_episodes, row.id, row.hlc, row.toJson());
        return row;
      });

  /// Records that this device's file of [row]'s episode moved to [path]
  /// (the episodes folder changed); the rest of the row is kept.
  Future<void> moveEpisodeFile(AnimeEpisode row, String path) =>
      db.transaction(() async {
        final old = await (db.select(db.animeEpisodes)
              ..where((e) => e.id.equals(row.id)))
            .getSingleOrNull();
        if (old == null || old.deleted) return;
        final moved = old.copyWith(hlc: _stamp(), path: path);
        await db
            .into(db.animeEpisodes)
            .insertOnConflictUpdate(moved.toCompanion(false));
        await repo.recordChange(_episodes, moved.id, moved.hlc, moved.toJson());
      });

  /// Forgets this device's file for an episode (the file itself is the
  /// caller's business).
  Future<void> removeEpisodeFile(int mediaId, int episode) =>
      db.transaction(() async {
        final id = episodeId(deviceId, mediaId, episode);
        final old = await (db.select(db.animeEpisodes)
              ..where((e) => e.id.equals(id)))
            .getSingleOrNull();
        if (old == null || old.deleted) return;
        final row = old.copyWith(hlc: _stamp(), deleted: true);
        await db
            .into(db.animeEpisodes)
            .insertOnConflictUpdate(row.toCompanion(false));
        await repo.recordChange(_episodes, row.id, row.hlc, row.toJson());
      });

  /// Every device's files for a show, by episode.
  Stream<List<AnimeEpisode>> watchEpisodes(int mediaId) =>
      (db.select(db.animeEpisodes)
            ..where((e) => e.mediaId.equals(mediaId) & e.deleted.equals(false))
            ..orderBy([(e) => OrderingTerm.asc(e.episode)]))
          .watch();

  /// Every live file, all shows (for the Watching chips).
  Stream<List<AnimeEpisode>> watchAllEpisodes() => (db.select(db.animeEpisodes)
        ..where((e) => e.deleted.equals(false)))
      .watch();

  /// This device's file for an episode, if any.
  Future<AnimeEpisode?> fileHere(int mediaId, int episode) =>
      (db.select(db.animeEpisodes)
            ..where((e) =>
                e.id.equals(episodeId(deviceId, mediaId, episode)) &
                e.deleted.equals(false)))
          .getSingleOrNull();

  /// This device's files whose source is [source] (a folder rescan drops
  /// the ones that are gone).
  Future<List<AnimeEpisode>> filesHere({EpisodeSource? source}) =>
      (db.select(db.animeEpisodes)
            ..where((e) {
              var w = e.deviceId.equals(deviceId) & e.deleted.equals(false);
              if (source != null) w = w & e.source.equals(source.name);
              return w;
            }))
          .get();

  /// This device's files, all shows, by show then episode (the Downloaded
  /// page).
  Stream<List<AnimeEpisode>> watchFilesHere() => (db.select(db.animeEpisodes)
        ..where((e) => e.deviceId.equals(deviceId) & e.deleted.equals(false))
        ..orderBy([
          (e) => OrderingTerm.asc(e.mediaId),
          (e) => OrderingTerm.asc(e.episode),
        ]))
      .watch();

  // ------------------------------------------------------------ positions

  /// Saves where you are in an episode. It becomes watched here at
  /// [kWatchedShare], or when [ended] (the ending chapter started); once
  /// watched it stays so.
  Future<AnimeWatchData> savePosition(
    int mediaId,
    int episode, {
    required int positionMs,
    required int durationMs,
    bool ended = false,
  }) =>
      db.transaction(() async {
        final id = watchId(mediaId, episode);
        final old = await (db.select(db.animeWatch)
              ..where((w) => w.id.equals(id)))
            .getSingleOrNull();
        final watched = (old?.watchedHere ?? false) ||
            ended ||
            (durationMs > 0 && positionMs >= durationMs * kWatchedShare);
        final row = AnimeWatchData(
          id: id,
          hlc: _stamp(),
          deleted: false,
          mediaId: mediaId,
          episode: episode,
          positionMs: positionMs < 0 ? 0 : positionMs,
          durationMs: durationMs < 0 ? 0 : durationMs,
          watchedHere: watched,
          playedAt: _now(),
        );
        await db
            .into(db.animeWatch)
            .insertOnConflictUpdate(row.toCompanion(false));
        await repo.recordChange(_watch, row.id, row.hlc, row.toJson());
        return row;
      });

  /// Marks an episode watched (or not) by hand. Like a watch in SnyBy it
  /// stays in SnyBy and syncs to your devices; AniList is never told.
  /// Where you stopped is kept.
  Future<AnimeWatchData> setWatched(int mediaId, int episode, bool watched) =>
      db.transaction(() async {
        final id = watchId(mediaId, episode);
        final old = await (db.select(db.animeWatch)
              ..where((w) => w.id.equals(id)))
            .getSingleOrNull();
        final live = old == null || old.deleted ? null : old;
        final row = AnimeWatchData(
          id: id,
          hlc: _stamp(),
          deleted: false,
          mediaId: mediaId,
          episode: episode,
          positionMs: live?.positionMs ?? 0,
          durationMs: live?.durationMs ?? 0,
          watchedHere: watched,
          playedAt: live?.playedAt ?? _now(),
        );
        await db
            .into(db.animeWatch)
            .insertOnConflictUpdate(row.toCompanion(false));
        await repo.recordChange(_watch, row.id, row.hlc, row.toJson());
        return row;
      });

  Future<AnimeWatchData?> position(int mediaId, int episode) =>
      (db.select(db.animeWatch)
            ..where((w) =>
                w.id.equals(watchId(mediaId, episode)) &
                w.deleted.equals(false)))
          .getSingleOrNull();

  /// Every show's positions (the Watching list's next episodes).
  Stream<List<AnimeWatchData>> watchAllPositions() => (db.select(db.animeWatch)
        ..where((w) => w.deleted.equals(false)))
      .watch();

  Stream<List<AnimeWatchData>> watchPositions(int mediaId) =>
      (db.select(db.animeWatch)
            ..where((w) => w.mediaId.equals(mediaId) & w.deleted.equals(false)))
          .watch();

  // ------------------------------------------------------------ feeds

  Future<AnimeSource> addFeed(String name, String url) =>
      db.transaction(() async {
        final row = AnimeSource(
          id: newId(),
          hlc: _stamp(),
          deleted: false,
          name: name.trim(),
          url: url.trim(),
          enabled: true,
          addedAt: _now(),
          checkedAt: null,
          matches: 0,
          error: null,
        );
        await _writeSource(row);
        return row;
      });

  Future<void> setFeedEnabled(String id, bool enabled) =>
      _editSource(id, (s) => s.copyWith(enabled: enabled));

  Future<void> removeFeed(String id) =>
      _editSource(id, (s) => s.copyWith(deleted: true));

  /// Records a check: when, how many items matched, and the error if any.
  /// Its own sync group: a check never overrules the feed being turned off
  /// or removed on another device.
  Future<void> feedChecked(String id, {required int matches, String? error}) =>
      _editSource(
          id,
          (s) => s.copyWith(
              checkedAt: Value(_now()),
              matches: matches,
              error: Value(error),
              checkHlc: Value(_stamp())),
          stampMain: false);

  Stream<List<AnimeSource>> watchFeeds() => (db.select(db.animeSources)
        ..where((s) => s.deleted.equals(false))
        ..orderBy([(s) => OrderingTerm.asc(s.addedAt)]))
      .watch();

  Future<List<AnimeSource>> feeds() => (db.select(db.animeSources)
        ..where((s) => s.deleted.equals(false))
        ..orderBy([(s) => OrderingTerm.asc(s.addedAt)]))
      .get();

  Future<void> _editSource(String id, AnimeSource Function(AnimeSource) f,
          {bool stampMain = true}) =>
      db.transaction(() async {
        final old = await (db.select(db.animeSources)
              ..where((s) => s.id.equals(id)))
            .getSingleOrNull();
        if (old == null || old.deleted) return;
        final row = f(old);
        await _writeSource(stampMain ? row.copyWith(hlc: _stamp()) : row);
      });

  Future<void> _writeSource(AnimeSource row) async {
    await db
        .into(db.animeSources)
        .insertOnConflictUpdate(row.toCompanion(false));
    await repo.recordChange(
        _sources, row.id, _latest(row.hlc, row.checkHlc), row.toJson());
  }

  // ------------------------------------------------------------ downloads

  Future<AnimeRequest> addRequest({
    required RequestKind kind,
    required String link,
    required String title,
    int? mediaId,
    List<int> episodes = const [],
    String? runBy,
  }) =>
      db.transaction(() async {
        final now = _now();
        final row = AnimeRequest(
          id: newId(),
          hlc: _stamp(),
          deleted: false,
          kind: kind.name,
          link: link,
          title: title,
          mediaId: mediaId,
          episodes: jsonEncode(episodes),
          state: RequestState.waiting.name,
          sizeBytes: null,
          doneBytes: 0,
          error: null,
          // A .torrent chosen as a file is only on this device: it runs
          // here. So does one added on an iPhone that downloads its own.
          runBy: isLocalTorrent(kind, link) ? deviceId : runBy,
          createdAt: now,
          updatedAt: now,
        );
        await _writeRequest(row);
        return row;
      });

  /// Moves a download on. Only the fields given change. Progress
  /// ([sizeBytes], [doneBytes]) is stamped in its own sync group, so it
  /// never overrules a stop or a removal made on another device.
  Future<void> updateRequest(
    String id, {
    RequestState? state,
    int? sizeBytes,
    int? doneBytes,
    String? error,
    bool clearError = false,
    String? runBy,
    bool clearRunBy = false,
  }) =>
      db.transaction(() async {
        final old = await (db.select(db.animeRequests)
              ..where((r) => r.id.equals(id)))
            .getSingleOrNull();
        if (old == null || old.deleted) return;
        final main = state != null ||
            error != null ||
            clearError ||
            runBy != null ||
            clearRunBy;
        final progress = sizeBytes != null || doneBytes != null;
        if (!main && !progress) return;
        await _writeRequest(old.copyWith(
          hlc: main ? _stamp() : old.hlc,
          progressHlc: progress ? Value(_stamp()) : const Value.absent(),
          state: state?.name ?? old.state,
          sizeBytes: sizeBytes == null ? const Value.absent() : Value(sizeBytes),
          doneBytes: doneBytes ?? old.doneBytes,
          error: clearError
              ? const Value(null)
              : (error == null ? const Value.absent() : Value(error)),
          runBy: clearRunBy
              ? const Value(null)
              : (runBy == null ? const Value.absent() : Value(runBy)),
          updatedAt: main ? _now() : old.updatedAt,
        ));
      });

  /// Puts a stopped or failed download back in the queue, for any PC to
  /// run: the one that failed may not be the one to try again. A .torrent
  /// chosen as a file stays with the PC that has it.
  Future<void> retryRequest(String id) async {
    final old = await request(id);
    if (old == null) return;
    await updateRequest(id,
        state: RequestState.waiting,
        clearError: true,
        clearRunBy: !isLocalTorrent(old.requestKind, old.link));
  }

  Future<AnimeRequest?> request(String id) =>
      (db.select(db.animeRequests)
            ..where((r) => r.id.equals(id) & r.deleted.equals(false)))
          .getSingleOrNull();

  /// A .torrent given as a path on the PC that added it, not as a link.
  static bool isLocalTorrent(RequestKind kind, String link) =>
      kind == RequestKind.torrent && !link.startsWith(RegExp('https?://'));

  Future<void> removeRequest(String id) => db.transaction(() async {
        final old = await (db.select(db.animeRequests)
              ..where((r) => r.id.equals(id)))
            .getSingleOrNull();
        if (old == null || old.deleted) return;
        await _writeRequest(old.copyWith(hlc: _stamp(), deleted: true));
      });

  Stream<List<AnimeRequest>> watchRequests() => (db.select(db.animeRequests)
        ..where((r) => r.deleted.equals(false))
        ..orderBy([(r) => OrderingTerm.desc(r.createdAt)]))
      .watch();

  Future<List<AnimeRequest>> requestsIn(Set<RequestState> states) =>
      (db.select(db.animeRequests)
            ..where((r) =>
                r.deleted.equals(false) &
                r.state.isIn([for (final s in states) s.name]))
            ..orderBy([(r) => OrderingTerm.asc(r.createdAt)]))
          .get();

  Future<void> _writeRequest(AnimeRequest row) async {
    await db
        .into(db.animeRequests)
        .insertOnConflictUpdate(row.toCompanion(false));
    await repo.recordChange(
        _requests, row.id, _latest(row.hlc, row.progressHlc), row.toJson());
  }

  /// The newer of a row's group HLCs: the one its change is logged under.
  static String _latest(String a, String? b) =>
      b != null && b.compareTo(a) > 0 ? b : a;
}

/// What the screens need from a request.
extension AnimeRequestView on AnimeRequest {
  RequestKind get requestKind => RequestKind.values.byName(kind);
  RequestState get requestState => RequestState.values.byName(state);
  List<int> get episodeList =>
      [for (final e in jsonDecode(episodes) as List<dynamic>) e as int];

  /// 0..1, or null while the size is unknown.
  double? get share => sizeBytes == null || sizeBytes == 0
      ? null
      : (doneBytes / sizeBytes!).clamp(0.0, 1.0);
}
