import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../data/db/database.dart';
import '../data/repo/episode_repository.dart';
import 'aria2.dart';
import 'release_name.dart';

final _log = Logger('anime.downloads');

/// What a running download is doing right now (not synced: speeds change
/// every second).
class LiveDownload {
  const LiveDownload(this.status, {this.seeding = false});
  final Aria2Status status;

  /// Done, and sharing back until the ratio you chose.
  final bool seeding;
}

/// Runs the downloads asked for (plan 0.7.1, Task 6; E3, E4) on this PC:
/// at most [maxActive] at a time, only the episodes asked for from a
/// batch, and finished files moved to `Anime/<Show>/<Show> - 06.mkv`.
class AnimeDownloads {
  AnimeDownloads({
    required this.episodes,
    required this.aria2,
    required this.animeRoot,
    required this.incomingRoot,
    required this.showTitle,
    this.maxActive = 2,
    this.every = const Duration(seconds: 2),
  });

  final EpisodeRepository episodes;
  final Future<Aria2Client> Function() aria2;
  final String animeRoot;
  final String incomingRoot;

  /// The show's title, for its folder and file names.
  final Future<String?> Function(int mediaId) showTitle;
  final int maxActive;
  final Duration every;

  String get _me => episodes.deviceId;

  /// Request id → aria2's gid, for this run of aria2.
  final _gids = <String, String>{};

  /// Request id → the progress last written (permille), so the change log
  /// isn't written every second.
  final _written = <String, int>{};
  final _live = <String, LiveDownload>{};
  final _liveC = StreamController<Map<String, LiveDownload>>.broadcast();

  Timer? _timer;
  bool _ticking = false;

  /// Speeds, peers and seeding, per request id.
  Stream<Map<String, LiveDownload>> get live => _liveC.stream;
  Map<String, LiveDownload> get liveNow => Map.unmodifiable(_live);

  void start() {
    _timer ??= Timer.periodic(every, (_) => unawaited(tick()));
    unawaited(tick());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    unawaited(_liveC.close());
  }

  /// One pass: follows what runs, then starts what waits.
  Future<void> tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      final reqs = await episodes
          .requestsIn({RequestState.waiting, RequestState.downloading});
      final running = [
        for (final r in reqs)
          if (r.requestState == RequestState.downloading && r.runBy == _me) r
      ];
      // aria2 restarted (or SnyBy did): what was running here starts again
      // where it was (--continue). Decided before following, so a download
      // that ends in this pass isn't started again.
      final orphans = [
        for (final r in running)
          if (!_gids.containsKey(r.id)) r
      ];
      for (final r in running) {
        if (orphans.contains(r)) continue;
        try {
          await _follow(r);
        } on Object catch (e) {
          _log.warning('${r.id}: $e');
        }
      }
      var slots = maxActive - _gids.length;
      for (final r in [
        ...orphans,
        ...reqs.where((r) =>
            r.requestState == RequestState.waiting &&
            (r.runBy == null || r.runBy == _me)),
      ]) {
        if (slots <= 0) break;
        try {
          await _start(r);
          slots--;
        } on Object catch (e) {
          await episodes.updateRequest(r.id,
              state: RequestState.failed, error: _short(e));
        }
      }
      _liveC.add(liveNow);
    } finally {
      _ticking = false;
    }
  }

  static String _short(Object e) {
    final s = e is Aria2Exception ? e.message : '$e';
    return s.length > 200 ? '${s.substring(0, 200)}…' : s;
  }

  String _dir(String id) => p.join(incomingRoot, id);

  Future<void> _start(AnimeRequest r) async {
    final c = await aria2();
    final dir = _dir(r.id);
    await Directory(dir).create(recursive: true);
    final String gid;
    switch (r.requestKind) {
      case RequestKind.magnet:
        gid = await c.addUri([r.link], {'dir': dir});
      case RequestKind.torrent:
        if (r.link.startsWith(RegExp('https?://'))) {
          gid = await c.addUri([r.link], {'dir': dir});
        } else {
          final bytes = await File(r.link).readAsBytes();
          gid = await c.addTorrent(bytes, {'dir': dir, 'pause': 'true'});
        }
      case RequestKind.direct:
        gid = await c.addUri([r.link], {'dir': dir});
    }
    _gids[r.id] = gid;
    await episodes.updateRequest(r.id,
        state: RequestState.downloading, runBy: _me, clearError: true);
  }

  Future<void> _follow(AnimeRequest r) async {
    final gid = _gids[r.id];
    if (gid == null) return;
    final c = await aria2();
    final st = await c.tellStatus(gid);

    // A magnet's or a .torrent link's file list: the real download follows.
    if (st.complete && st.followedBy.isNotEmpty) {
      _gids[r.id] = st.followedBy.first;
      return;
    }
    if (st.failed) {
      _gids.remove(r.id);
      _live.remove(r.id);
      await c.remove(gid);
      await episodes.updateRequest(r.id,
          state: RequestState.failed,
          error: st.errorMessage ?? 'stopped by aria2');
      return;
    }
    if (st.paused && st.files.isNotEmpty) {
      final pick = pickFiles(st.files, r.episodeList);
      if (pick.isEmpty) {
        _gids.remove(r.id);
        await c.remove(gid);
        await episodes.updateRequest(r.id,
            state: RequestState.failed,
            error: 'None of the episodes asked for is in it.');
        return;
      }
      await c.selectFiles(gid, [for (final f in pick) f.index]);
      await c.unpause(gid);
      return;
    }
    if (st.complete) {
      await _finish(r, st, c);
      return;
    }
    final seeding = st.totalLength > 0 &&
        st.completedLength >= st.totalLength &&
        st.status == 'active';
    _live[r.id] = LiveDownload(st, seeding: seeding);
    if (seeding && !_moved.contains(r.id)) {
      // Seeding (a ratio was chosen): the episodes are already whole.
      await _file(r, st);
      _moved.add(r.id);
    }
    final permille = st.totalLength == 0
        ? 0
        : (st.completedLength * 1000 ~/ st.totalLength);
    if (_written[r.id] != permille || r.sizeBytes != st.totalLength) {
      _written[r.id] = permille;
      await episodes.updateRequest(r.id,
          sizeBytes: st.totalLength, doneBytes: st.completedLength);
    }
  }

  /// Requests whose files were copied out while they seed.
  final _moved = <String>{};

  Future<void> _finish(AnimeRequest r, Aria2Status st, Aria2Client c) async {
    if (!_moved.contains(r.id)) await _file(r, st, move: true);
    _moved.remove(r.id);
    _gids.remove(r.id);
    _live.remove(r.id);
    _written.remove(r.id);
    await c.remove(st.gid);
    final dir = Directory(_dir(r.id));
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Left for the next start.
    }
    await episodes.updateRequest(r.id,
        state: RequestState.done,
        sizeBytes: st.totalLength,
        doneBytes: st.totalLength);
  }

  /// Puts the finished episodes in the Anime folder and records them.
  /// While seeding they're copied (aria2 still reads them); else moved.
  Future<void> _file(AnimeRequest r, Aria2Status st, {bool move = false}) async {
    final files = [
      for (final f in st.files)
        if (f.selected && _isVideo(f.path) && f.length > 0) f
    ];
    final mediaId = r.mediaId;
    for (final f in files) {
      final name = ReleaseName.parse(p.basename(f.path));
      final ep = name.episode ??
          (r.episodeList.length == 1 && files.length == 1
              ? r.episodeList.single
              : null);
      if (mediaId == null || ep == null) {
        _log.info('${r.id}: kept ${f.path}, no episode for it');
        continue;
      }
      final title = safeName(await showTitle(mediaId) ?? r.title);
      final to = p.join(animeRoot, title,
          '$title - ${ep.toString().padLeft(2, '0')}${p.extension(f.path)}');
      await Directory(p.dirname(to)).create(recursive: true);
      final src = File(f.path);
      if (move) {
        await _moveFile(src, to);
      } else {
        await src.copy(to);
      }
      await episodes.addEpisodeFile(
        mediaId: mediaId,
        episode: ep,
        path: to,
        size: f.length,
        source: EpisodeSource.link,
        releaseName: p.basename(f.path),
      );
    }
  }

  static Future<void> _moveFile(File src, String to) async {
    try {
      await src.rename(to);
    } on FileSystemException {
      // Another drive: copy, then remove.
      await src.copy(to);
      await src.delete();
    }
  }

  static bool _isVideo(String path) => ReleaseName.videoExtensions
      .contains(p.extension(path).replaceFirst('.', '').toLowerCase());

  /// The files to download from a torrent: the video files of the episodes
  /// asked for, or all its video files when none were named. A single video
  /// file whose episode can't be read is taken for a single episode; one
  /// named for another episode is not.
  static List<Aria2File> pickFiles(List<Aria2File> files, List<int> wanted) {
    final videos = [for (final f in files) if (_isVideo(f.path)) f];
    if (wanted.isEmpty) return videos;
    int? ep(Aria2File f) => ReleaseName.parse(p.basename(f.path)).episode;
    final picked = [
      for (final f in videos)
        if (ep(f) case final e? when wanted.contains(e)) f
    ];
    if (picked.isEmpty &&
        videos.length == 1 &&
        wanted.length == 1 &&
        ep(videos.single) == null) {
      return videos;
    }
    return picked;
  }

  /// Stops a download here; you can start it again.
  Future<void> stop(String id) async {
    final gid = _gids.remove(id);
    _live.remove(id);
    if (gid != null) await (await aria2()).remove(gid);
    await episodes.updateRequest(id, state: RequestState.stopped);
    _liveC.add(liveNow);
  }

  Future<void> retry(String id) => episodes.updateRequest(id,
      state: RequestState.waiting, clearError: true);

  /// Stops it and takes it off the list; what was downloaded so far goes.
  Future<void> remove(String id) async {
    if (_gids.containsKey(id)) await stop(id);
    await episodes.removeRequest(id);
    final dir = Directory(_dir(id));
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Left behind; harmless.
    }
  }
}

/// A show title as a folder and file name on Windows.
String safeName(String s) {
  final t = s
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  return t.isEmpty ? 'Show' : (t.length > 80 ? t.substring(0, 80).trim() : t);
}

// ------------------------------------------------------------ settings

/// Device prefs for torrents (E4): this PC's own.
abstract final class TorrentPrefs {
  static const download = 'anime_dl_kibs';
  static const upload = 'anime_ul_kibs';
  static const seedRatio = 'anime_seed_ratio';

  static Future<TorrentSettings> load(
      Future<String?> Function(String key) pref) async {
    int n(String? s) => int.tryParse(s ?? '') ?? 0;
    return TorrentSettings(
      downloadKiBs: n(await pref(download)),
      uploadKiBs: n(await pref(upload)),
      seedRatio: double.tryParse(await pref(seedRatio) ?? '') ?? 0,
    );
  }

  static Future<void> save(
      Future<void> Function(String key, String value) setPref,
      TorrentSettings s) async {
    await setPref(download, '${s.downloadKiBs}');
    await setPref(upload, '${s.uploadKiBs}');
    await setPref(seedRatio, '${s.seedRatio}');
  }
}

/// aria2 and the queue, on the PC.
class AnimeTorrents {
  AnimeTorrents(this.daemon, this.downloads);
  final Aria2Daemon daemon;
  final AnimeDownloads downloads;
}
