import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/hlc.dart';
import '../data/db/database.dart';
import '../data/db/tables.dart';
import '../data/repo/library_repository.dart';
import '../library/importer.dart';
import 'tagger.dart';
import 'youtube_downloader.dart';

final _log = Logger('downloads');

/// Gets a wanted song's audio into a job directory (download + tags).
abstract interface class SongDownloader {
  Future<File> fetch(
    WantedSong song,
    Directory jobDir, {
    void Function(DownloadProgress progress)? onProgress,
    Future<void>? cancel,
  });
}

/// Puts a downloaded file into the library; returns its track id.
abstract interface class SongImporter {
  Future<String> importDownloaded(File file, {WantedSong? song});
}

/// [SongImporter] over the library's [Importer] (moves the file into the
/// store).
class LibrarySongImporter implements SongImporter {
  LibrarySongImporter(this.importer, {this.catalogTags = false});
  final Importer importer;

  /// Sets the library's title, artist and album from the catalog after
  /// import (the iPhone has no ffmpeg to write them into the file).
  final bool catalogTags;

  @override
  Future<String> importDownloaded(File file, {WantedSong? song}) async {
    final r = await importer.importFile(file.path,
        origin: ImportOrigin.userImport, moveIntoStore: true);
    final id = r.trackId;
    if (id == null || r.status == ImportStatus.failed) {
      throw DownloadException(
          DownloadErrorKind.failed, 'import failed: ${r.reason}');
    }
    if (song != null && r.status == ImportStatus.imported) {
      await applyCatalogTags(importer.repo, id, song, force: catalogTags);
      // The file is named after the tags it came with: the catalog's may
      // have just replaced them.
      await importer.renameForTrack(id);
    }
    return id;
  }
}

/// Puts the catalog's title, artist, album and length on a downloaded
/// track. With [force] false (the PC, whose files are tagged by FFmpeg),
/// only when the file's own tags did not come through: no artist, or the
/// title is the file name.
Future<void> applyCatalogTags(
    LibraryRepository repo, String trackId, WantedSong song,
    {bool force = false}) async {
  final t = await repo.trackById(trackId);
  // Never on a deleted track: a fresh stamp would bring it back on every
  // device when they sync.
  if (t == null || t.deleted) return;
  final untagged = t.artist.isEmpty || t.title == 'tagged' || t.title.isEmpty;
  if (force || untagged) {
    if (t.title != song.title ||
        t.artist != song.artist ||
        (song.album.isNotEmpty && t.album != song.album)) {
      await repo.updateTrackTags(trackId,
          title: song.title,
          artist: song.artist,
          album: song.album.isEmpty ? null : song.album);
    }
  }
  if (t.durationMs == 0 && song.durationMs > 0) {
    await repo.setTrackDuration(trackId, song.durationMs);
  }
}

/// YouTube Music through yt-dlp, then the catalog's tags (Windows, M3a).
class YoutubeSongDownloader implements SongDownloader {
  YoutubeSongDownloader(this.youtube, this.tagger);
  final YoutubeDownloader youtube;
  final CatalogTagger tagger;

  @override
  Future<File> fetch(
    WantedSong song,
    Directory jobDir, {
    void Function(DownloadProgress progress)? onProgress,
    Future<void>? cancel,
  }) async {
    if (!song.sourceKey.startsWith('ytm:')) {
      throw DownloadException(
          DownloadErrorKind.unavailable, 'unknown source ${song.sourceKey}');
    }
    final videoId = song.sourceKey.substring(4);
    final file = await youtube.download(videoId, jobDir,
        onProgress: onProgress, cancel: cancel);
    try {
      return await tagger.tag(
          file,
          SongTags(
            title: song.title,
            artist: song.artist,
            album: song.album,
            coverUrl: song.coverUrl,
            // No catalog cover, or it could not be fetched: the video's
            // thumbnail, cropped square.
            fallbackCoverUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
          ),
          jobDir);
    } on TagException catch (e) {
      // yt-dlp already wrote YouTube's own tags: better than nothing.
      _log.info('${song.id}: keeping YouTube tags (${e.message})');
      return file;
    }
  }
}

/// One song being downloaded now.
class ActiveDownload {
  const ActiveDownload(this.song, [this.progress]);
  final WantedSong song;
  final DownloadProgress? progress;
}

class QueueState {
  const QueueState({
    this.active = const [],
    this.pausedUntil,
    this.needsUser = false,
    this.userPaused = false,
    this.waiting = false,
    this.reason,
    this.pausedFor,
  });

  final List<ActiveDownload> active;

  /// Set while YouTube asked SnyBy to slow down (D5).
  final DateTime? pausedUntil;

  /// YouTube kept refusing after every back-off step: the user decides.
  final bool needsUser;

  /// "Pause downloads" (tray menu, Downloads page).
  final bool userPaused;

  /// Nothing may start right now, but the queue tries again by itself
  /// later (between two songs, before a retry, after a refusal).
  final bool waiting;

  /// What YouTube (yt-dlp) actually said when the queue paused itself,
  /// shown as details so a real bot check can be told from anything else.
  final String? reason;

  /// Why the queue paused itself: [DownloadErrorKind.botCheck] (YouTube
  /// asked to slow down) or [DownloadErrorKind.network] (no connection).
  final DownloadErrorKind? pausedFor;

  bool get paused => pausedUntil != null || needsUser || userPaused;
}

/// Downloads wanted songs, two at a time (plan Task 6, D2, D5).
///
/// - **Claims.** A song is claimed (`downloading`, `claimedBy` = this
///   device) before it starts, so other devices leave it alone once they
///   have synced. A claim not refreshed for [staleClaim] is free again.
/// - **Failures.** "Unavailable" ends as `not_found` at once; other
///   failures retry, and the third makes it `not_found`. Network errors do
///   not count.
/// - **Retries.** A failed song waits [failedRetry] times the failures so
///   far before it is tried again, so retries never come as a burst.
/// - **Bot checks.** Everything pauses for 2 min, then 10 min, 30 min and
///   2 h, then waits for the user ([resume]). A download that works starts
///   the steps over; a song that started before the pause and is refused
///   too does not count as one more step.
/// - **Cancel** stops the download and removes the wanted song and the
///   playlist items waiting for it (R1).
/// - **Restart.** Songs this device had claimed are taken up again; job
///   directories nobody owns are deleted.
class DownloadQueue {
  DownloadQueue({
    required this.repo,
    required this.downloader,
    required this.importer,
    required this.jobsRoot,
    this.concurrency = 2,
    this.startGap = const Duration(seconds: 3),
    this.backoff = const [
      Duration(minutes: 2),
      Duration(minutes: 10),
      Duration(minutes: 30),
      Duration(hours: 2),
    ],
    this.networkRetry = const Duration(minutes: 1),
    this.failedRetry = const Duration(minutes: 1),
    this.staleClaim = const Duration(minutes: 30),
    this.maxFailures = 3,
    Future<bool> Function()? downloadForOthers,
    this.accept,
    this.handOffFailures = false,
    DateTime Function()? now,
  })  : _now = now ?? DateTime.now,
        _forOthers = downloadForOthers ?? (() async => true);

  final LibraryRepository repo;
  final SongDownloader downloader;
  final SongImporter importer;
  final Directory jobsRoot;
  final int concurrency;
  final Duration startGap;
  final List<Duration> backoff;
  final Duration networkRetry;
  final Duration failedRetry;
  final Duration staleClaim;
  final int maxFailures;
  final DateTime Function() _now;

  /// Settings › "Download songs added on other devices" (on by default).
  final Future<bool> Function() _forOthers;

  /// Songs this device downloads for itself (the iPhone: only songs it
  /// keeps, decision D6). Others are left to another device.
  final Future<bool> Function(WantedSong song)? accept;

  /// The iPhone: a song it cannot get is left to the PC ("Waiting for a
  /// device") instead of turning "Not found".
  final bool handOffFailures;

  /// Told of each song downloaded and imported (its track id), without
  /// waiting: the song's cover is looked for when its file has none.
  void Function(WantedSong song, String trackId)? onDownloaded;

  String get deviceId => repo.deviceId;
  AppDatabase get _db => repo.db;

  static const _failuresKey = 'download_failures';

  /// Songs this device leaves to another one (device pref, never synced).
  static const deferredKey = 'download_deferred';

  final _running = <String, _Job>{};
  final _state = StreamController<QueueState>.broadcast();
  QueueState _current = const QueueState();
  StreamSubscription<List<WantedSong>>? _watch;
  Timer? _wake;
  bool _started = false;
  bool _pumping = false;
  bool _pumpAgain = false;
  int _botStrikes = 0;
  DateTime? _lastBotCheck;
  DateTime? _lastStart;

  /// Songs that failed: not tried again before this time (this run only).
  final _retryAfter = <String, DateTime>{};

  QueueState get state => _current;
  Stream<QueueState> get states => _state.stream;

  /// Starts watching for songs to download.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    await jobsRoot.create(recursive: true);
    await _cleanOrphans();
    _watch = repo.watchPendingWanted().listen((_) => pump());
  }

  Future<void> stop() async {
    _started = false;
    _wake?.cancel();
    await _watch?.cancel();
    for (final j in _running.values.toList()) {
      j.cancel(releaseClaim: false);
    }
    await Future.wait(_running.values.map((j) => j.done));
  }

  Future<void> dispose() async {
    await stop();
    await _state.close();
  }

  /// "Pause downloads": running downloads finish, none start.
  void pause() => _emit(userPaused: true);

  /// Ends a user pause or a bot-check pause.
  void resume() {
    _botStrikes = 0;
    _retryAfter.clear();
    _wake?.cancel();
    _emit(
        userPaused: false,
        pausedUntil: null,
        needsUser: false,
        reason: null,
        pausedFor: null);
    pump();
  }

  /// Stops [wantedId] if it is downloading, then removes it and the
  /// playlist items still waiting for it (R1).
  Future<void> cancel(String wantedId) async {
    final job = _running[wantedId];
    if (job != null) {
      job.cancel(releaseClaim: false);
      await job.done;
    }
    await repo.removeWanted(wantedId);
    _retryAfter.remove(wantedId);
    await _clearFailures(wantedId);
    await _deleteJobDir(wantedId);
  }

  /// "Search again" on a not-found song.
  Future<void> retry(String wantedId) async {
    _retryAfter.remove(wantedId);
    await _clearFailures(wantedId);
    await undefer([wantedId]);
    await repo.setWantedState(wantedId, WantedState.wanted);
  }

  // ------------------------------------------------------------- scheduling

  void _emit({
    Object? pausedUntil = _keep,
    bool? needsUser,
    bool? userPaused,
    Object? reason = _keep,
    Object? pausedFor = _keep,
  }) {
    _current = QueueState(
      active: [
        for (final j in _running.values) ActiveDownload(j.song, j.progress),
      ],
      pausedUntil: identical(pausedUntil, _keep)
          ? _current.pausedUntil
          : pausedUntil as DateTime?,
      needsUser: needsUser ?? _current.needsUser,
      userPaused: userPaused ?? _current.userPaused,
      waiting: _waiting,
      reason: identical(reason, _keep) ? _current.reason : reason as String?,
      pausedFor: identical(pausedFor, _keep)
          ? _current.pausedFor
          : pausedFor as DownloadErrorKind?,
    );
    if (!_state.isClosed) _state.add(_current);
  }

  static const _keep = Object();

  bool get _waiting => _wake?.isActive ?? false;

  /// Starts as many downloads as allowed. Safe to call any time.
  Future<void> pump() async {
    if (!_started) return;
    if (_pumping) {
      _pumpAgain = true;
      return;
    }
    _pumping = true;
    try {
      do {
        _pumpAgain = false;
        await _fill();
      } while (_pumpAgain);
    } finally {
      _pumping = false;
      if (_waiting != _current.waiting) _emit();
    }
  }

  Future<void> _fill() async {
    final until = _current.pausedUntil;
    if (until != null && _now().isBefore(until)) return;
    if (until != null) _emit(pausedUntil: null, reason: null, pausedFor: null);
    if (_current.needsUser || _current.userPaused) return;

    while (_running.length < concurrency && _started) {
      final gap = _lastStart == null
          ? Duration.zero
          : startGap - _now().difference(_lastStart!);
      if (gap > Duration.zero) {
        _schedule(gap);
        return;
      }
      final next = await _nextCandidate();
      if (next == null) return;
      final claimed = await repo.setWantedState(
          next.id, WantedState.downloading,
          claimedBy: deviceId);
      _lastStart = _now();
      _startJob(claimed);
    }
  }

  void _schedule(Duration d) {
    _wake?.cancel();
    _wake = Timer(d, pump);
  }

  /// Oldest song this device may take: unclaimed, its own claim (restart),
  /// a claim gone stale, or one held by a device removed from the library
  /// (R15). Songs added elsewhere only when [_forOthers] allows it.
  Future<WantedSong?> _nextCandidate() async {
    final staleBefore = _now().subtract(staleClaim).millisecondsSinceEpoch;
    final trusted = {
      for (final t in await _db.select(_db.trustedDevices).get())
        t.deviceId: t.hlc,
    };
    final revoked = [
      for (final r in await _db.select(_db.revokedDevices).get())
        if (!trustedAfterRevoked(trusted[r.deviceId], r.hlc)) r.deviceId,
    ];
    final others = await _forOthers();
    final rows = await (_db.select(_db.wantedSongs)
          ..where((w) {
            var free = w.claimedBy.equals(deviceId) |
                w.claimedBy.isNull() |
                w.claimedAt.isSmallerThanValue(staleBefore);
            if (revoked.isNotEmpty) free = free | w.claimedBy.isIn(revoked);
            final open = w.deleted.equals(false) &
                (w.state.equals(WantedState.wanted) |
                    (w.state.equals(WantedState.downloading) & free));
            return others ? open : open & w.addedBy.equals(deviceId);
          })
          ..orderBy([(w) => OrderingTerm(expression: w.addedAt)]))
        .get();
    final deferred = await this.deferred();
    final accept = this.accept;
    final now = _now();
    DateTime? wake;
    for (final w in rows) {
      if (_running.containsKey(w.id) || deferred.contains(w.id)) continue;
      final after = _retryAfter[w.id];
      if (after != null && now.isBefore(after)) {
        if (wake == null || after.isBefore(wake)) wake = after;
        continue;
      }
      if (accept != null && !await accept(w)) continue;
      return w;
    }
    // Only songs waiting for their retry: come back when the first is due.
    if (wake != null) _schedule(wake.difference(now));
    return null;
  }

  void _startJob(WantedSong song) {
    final job = _Job(song, _now());
    _running[song.id] = job;
    _emit();
    job.done = _run(job).whenComplete(() {
      _running.remove(song.id);
      _emit();
      unawaited(pump());
    });
  }

  // -------------------------------------------------------------- one song

  Directory _jobDir(String id) => Directory(p.join(jobsRoot.path, id));

  Future<void> _run(_Job job) async {
    final song = job.song;
    final dir = _jobDir(song.id);
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
      final file = await downloader.fetch(song, dir,
          onProgress: (pr) {
            job.progress = pr;
            _emit();
          },
          cancel: job.cancelled.future);
      // Removed or taken by another device while downloading: drop it.
      final now = await repo.wantedById(song.id);
      if (now == null ||
          now.deleted ||
          now.state == WantedState.resolved ||
          now.claimedBy != deviceId) {
        _log.info('${song.id}: no longer ours, discarded');
        return;
      }
      final trackId = await importer.importDownloaded(file, song: song);
      await repo.resolveWanted(song.id, trackId);
      await _clearFailures(song.id);
      _retryAfter.remove(song.id);
      _botStrikes = 0;
      _log.info('${song.id}: downloaded');
      _downloaded(song, trackId);
    } on DownloadException catch (e) {
      await _failed(job, e);
    } on Object catch (e, st) {
      _log.warning('${song.id}: unexpected error', e, st);
      await _failed(job, DownloadException(DownloadErrorKind.failed, '$e'));
    } finally {
      await _deleteJobDir(song.id);
    }
  }

  /// [onDownloaded], which must never fail the download.
  void _downloaded(WantedSong song, String trackId) {
    try {
      onDownloaded?.call(song, trackId);
    } on Object catch (e, st) {
      _log.warning('${song.id}: after download', e, st);
    }
  }

  Future<void> _failed(_Job job, DownloadException e) async {
    final id = job.song.id;
    _log.info('$id: ${e.kind.name}: ${e.message}');
    switch (e.kind) {
      case DownloadErrorKind.cancelled:
        if (job.releaseClaim) await _release(id, WantedState.wanted);
      case DownloadErrorKind.botCheck:
        await _release(id, WantedState.wanted);
        // Started before the last bot check (two at a time): the same
        // refusal, not a new one.
        final last = _lastBotCheck;
        if (last != null && job.startedAt.isBefore(last)) return;
        _lastBotCheck = _now();
        _botStrikes++;
        if (_botStrikes > backoff.length) {
          _emit(
              needsUser: true,
              reason: e.message,
              pausedFor: DownloadErrorKind.botCheck);
        } else {
          final until = _now().add(backoff[_botStrikes - 1]);
          _emit(
              pausedUntil: until,
              reason: e.message,
              pausedFor: DownloadErrorKind.botCheck);
          _schedule(backoff[_botStrikes - 1]);
        }
      case DownloadErrorKind.network:
        await _release(id, WantedState.wanted);
        _emit(
            pausedUntil: _now().add(networkRetry),
            reason: e.message,
            pausedFor: DownloadErrorKind.network);
        _schedule(networkRetry);
      case DownloadErrorKind.unavailable:
        await _giveUp(id);
      case DownloadErrorKind.failed:
        final n = await _addFailure(id);
        if (n >= maxFailures) {
          _retryAfter.remove(id);
          await _giveUp(id);
        } else {
          _retryAfter[id] = _now().add(failedRetry * n);
          await _release(id, WantedState.wanted);
        }
    }
  }

  /// "Not found", or on the iPhone: leave it to the PC.
  Future<void> _giveUp(String id) async {
    if (!handOffFailures) {
      await _release(id, WantedState.notFound);
      return;
    }
    await _clearFailures(id);
    await defer([id]);
    await _release(id, WantedState.wanted);
  }

  Future<void> _release(String id, String state) async {
    final w = await repo.wantedById(id);
    if (w == null || w.deleted || w.state == WantedState.resolved) return;
    if (w.claimedBy != deviceId) return; // someone else's now
    await repo.setWantedState(id, state);
  }

  // ---------------------------------------------------------- bookkeeping

  /// Songs left to another device.
  Future<Set<String>> deferred() async {
    final raw = await repo.pref(deferredKey);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as List<dynamic>).cast<String>().toSet();
    } on Object {
      return {};
    }
  }

  /// Leaves [wantedIds] to another device (a big import on the iPhone, or
  /// songs it could not get). Running downloads of them stop.
  Future<void> defer(Iterable<String> wantedIds) async {
    final ids = await deferred()..addAll(wantedIds);
    await repo.setPref(deferredKey, jsonEncode(ids.toList()..sort()));
    for (final id in wantedIds) {
      _running[id]?.cancel(releaseClaim: true);
    }
  }

  /// Takes [wantedIds] back (retry on this device).
  Future<void> undefer(Iterable<String> wantedIds) async {
    final ids = await deferred();
    if (!ids.any(wantedIds.contains)) return;
    ids.removeAll(wantedIds);
    await repo.setPref(deferredKey, jsonEncode(ids.toList()..sort()));
    await pump();
  }

  Future<Map<String, int>> _failures() async {
    final raw = await repo.pref(_failuresKey);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, v as int));
    } on Object {
      return {};
    }
  }

  Future<int> _addFailure(String id) async {
    final f = await _failures();
    f[id] = (f[id] ?? 0) + 1;
    await repo.setPref(_failuresKey, jsonEncode(f));
    return f[id]!;
  }

  Future<void> _clearFailures(String id) async {
    final f = await _failures();
    if (f.remove(id) != null) await repo.setPref(_failuresKey, jsonEncode(f));
  }

  Future<void> _deleteJobDir(String id) async {
    final d = _jobDir(id);
    try {
      if (await d.exists()) await d.delete(recursive: true);
    } on FileSystemException catch (e) {
      _log.info('could not delete ${d.path}: ${e.message}');
    }
  }

  /// Job directories left by a crash: nothing runs yet, so all are orphans.
  Future<void> _cleanOrphans() async {
    await for (final e in jobsRoot.list(followLinks: false)) {
      if (e is Directory) {
        try {
          await e.delete(recursive: true);
        } on FileSystemException catch (err) {
          _log.info('could not delete ${e.path}: ${err.message}');
        }
      }
    }
  }
}

class _Job {
  _Job(this.song, this.startedAt);
  final WantedSong song;
  final DateTime startedAt;
  DownloadProgress? progress;
  final cancelled = Completer<void>();
  bool releaseClaim = true;
  late Future<void> done;

  void cancel({required bool releaseClaim}) {
    this.releaseClaim = releaseClaim;
    if (!cancelled.isCompleted) cancelled.complete();
  }
}
