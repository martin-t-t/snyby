import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/ids.dart';
import '../core/safe_file_name.dart';
import '../data/db/database.dart';
import '../data/repo/episode_repository.dart';
import 'aria2.dart';
import 'episode_copy.dart';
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

/// Runs the downloads asked for (plan 0.7.1, Task 6; E3, E4) on this
/// device: at most [maxActive] at a time, only the episodes asked for from
/// a batch, and finished files moved to `Anime/<Show>/<Show> - 06.mkv`.
/// The PC runs them with aria2; the iPhone with its own engine, and only
/// those meant for it (see [takeUnclaimed]).
class AnimeDownloads {
  AnimeDownloads({
    required this.episodes,
    required this.aria2,
    required this.animeRoot,
    required this.incomingRoot,
    required this.showTitle,
    this.takeUnclaimed = true,
    this.maxActive = 2,
    this.every = const Duration(seconds: 2),
    this.claimDelay = const Duration(seconds: 10),
    this.engineTimeout = const Duration(seconds: 45),
    int Function()? nowMillis,
  }) : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final EpisodeRepository episodes;

  /// The engine: aria2 on the PC. A new one (aria2 restarted, or the
  /// iPhone back from the background) knows none of the gids.
  final Future<TorrentEngine> Function() aria2;

  /// Whether this device takes requests no device has claimed yet: the
  /// PC does; the iPhone runs only the ones meant for it.
  final bool takeUnclaimed;

  /// Set while a phone is in the background and may not download: nothing is followed or
  /// started until it's cleared.
  bool hold = false;

  /// Where finished episodes go; changed by Settings › Episodes folder,
  /// for the downloads that finish after.
  String animeRoot;
  final String incomingRoot;

  /// The show's title, for its folder and file names.
  final Future<String?> Function(int mediaId) showTitle;
  final int maxActive;
  final Duration every;

  /// How long a request this PC claimed waits before it starts, so another
  /// PC that claimed it at the same time is heard from first (the later
  /// claim wins everywhere, and the other PC leaves it).
  final Duration claimDelay;

  /// How long one call to the engine may take. A call that hangs (the
  /// iPhone's engine stopping a torrent, say) would hold the whole queue:
  /// past this it fails, and the queue goes on.
  final Duration engineTimeout;
  final int Function() _now;

  /// The aria2 run the gids belong to: a new one knows none of them.
  TorrentEngine? _client;

  /// Request id → when this PC claimed it (this run of SnyBy).
  final _claimedAt = <String, int>{};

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

  /// Requests this device will start, as of the last pass.
  int _waiting = 0;

  /// Whether something downloads here or is about to.
  bool get busy => _gids.isNotEmpty || _waiting > 0;

  /// Speeds, peers and seeding, per request id.
  Stream<Map<String, LiveDownload>> get live => _liveC.stream;
  Map<String, LiveDownload> get liveNow => Map.unmodifiable(_live);

  void start() {
    _timer ??= Timer.periodic(every, (_) => unawaited(tick()));
    unawaited(forgetMissing().then((_) => tick()));
  }

  /// Forgets the episodes on this PC whose file was deleted or moved away,
  /// so they stop showing as ready and feeds offer them again. A file
  /// found again in [animeRoot] is kept: on the iPhone the app's folder
  /// (and so every recorded path) changes with each update.
  Future<int> forgetMissing() async {
    var n = 0;
    for (final f in await episodes.filesHere()) {
      if (episodeFileHere(animeRoot, f) != null) continue;
      await episodes.removeEpisodeFile(f.mediaId, f.episode);
      n++;
    }
    if (n > 0) _log.info('forgot $n episode file(s) no longer on disk');
    return n;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    unawaited(_liveC.close());
  }

  /// One pass: lets go of what was stopped or removed (here or on another
  /// device), follows what runs, then claims and starts what waits.
  Future<void> tick() async {
    if (_ticking || hold) return;
    _ticking = true;
    try {
      final reqs = await episodes
          .requestsIn({RequestState.waiting, RequestState.downloading});
      final running = [
        for (final r in reqs)
          if (r.requestState == RequestState.downloading && r.runBy == _me) r
      ];
      final runningIds = {for (final r in running) r.id};
      // Stopped or removed on another device, or taken by another PC: its
      // slot is free again and aria2 lets it go.
      for (final id in [
        for (final id in _gids.keys)
          if (!runningIds.contains(id)) id
      ]) {
        await _letGo(id);
      }
      if (running.isNotEmpty) await _aria2();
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
      final waiting = [
        for (final r in reqs)
          if (r.requestState == RequestState.waiting &&
              ((takeUnclaimed && r.runBy == null) || r.runBy == _me))
            r
      ];
      _waiting = waiting.length;
      _claimedAt.removeWhere((id, _) => !waiting.any((r) => r.id == id));
      var slots = maxActive - _gids.length;
      for (final r in [...orphans, ...waiting]) {
        if (slots <= 0) break;
        slots--;
        try {
          if (r.requestState == RequestState.waiting && !await _claimed(r)) {
            continue;
          }
          await _start(r);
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

  /// Claims [r] for this PC; true once the claim has had [claimDelay] to
  /// reach the other devices. A request claimed before SnyBy restarted is
  /// ready at once.
  Future<bool> _claimed(AnimeRequest r) async {
    final now = _now();
    if (r.runBy == null) {
      await episodes.updateRequest(r.id, runBy: _me);
      _claimedAt[r.id] = now;
    }
    final at = _claimedAt[r.id];
    return at == null || now - at >= claimDelay.inMilliseconds;
  }

  /// aria2's client. When aria2c started again it knows none of the gids:
  /// they're dropped, and what ran here starts again.
  Future<TorrentEngine> _aria2() async {
    final c = await aria2();
    if (!identical(c, _client)) {
      if (_client != null) _log.info('aria2c restarted; resuming downloads');
      _client = c;
      _gids.clear();
      _live.clear();
      _moved.clear();
      _written.clear();
    }
    return c;
  }

  /// Lets go of a download this PC no longer runs. Its incoming files go
  /// when it was removed; a stop keeps them for a later start.
  Future<void> _letGo(String id) async {
    final gid = _gids.remove(id);
    _live.remove(id);
    _moved.remove(id);
    _written.remove(id);
    if (gid != null) {
      try {
        await _eng((await _aria2()).remove(gid));
      } on Object catch (e) {
        _log.fine('$id: $e');
      }
    }
    if (await episodes.request(id) == null) await _deleteIncoming(id);
  }

  Future<void> _deleteIncoming(String id) async {
    if (!isSafeId(id)) return;
    final dir = Directory(_dir(id));
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Left behind; harmless.
    }
  }

  Future<T> _eng<T>(Future<T> call) => call.timeout(engineTimeout,
      onTimeout: () => throw Aria2Exception(
          'The download engine did not answer in '
          '${engineTimeout.inSeconds} s.'));

  static String _short(Object e) {
    final s = e is Aria2Exception ? e.message : '$e';
    return s.length > 200 ? '${s.substring(0, 200)}…' : s;
  }

  /// The request's own folder, inside [incomingRoot] and nowhere else.
  String _dir(String id) {
    final dir = p.join(incomingRoot, id);
    if (!isSafeId(id) || !p.isWithin(incomingRoot, dir)) {
      throw Aria2Exception('This download has an invalid id.');
    }
    return dir;
  }

  Future<void> _start(AnimeRequest r) async {
    final c = await _aria2();
    final dir = _dir(r.id);
    await Directory(dir).create(recursive: true);
    final String gid;
    switch (r.requestKind) {
      case RequestKind.magnet:
        if (!r.link.toLowerCase().startsWith('magnet:')) {
          throw Aria2Exception('This is not a magnet link.');
        }
        gid = await _eng(c.addUri([r.link], {'dir': dir}));
      case RequestKind.torrent:
        if (_web.hasMatch(r.link)) {
          gid = await _eng(c.addUri([r.link], {'dir': dir}));
        } else {
          final file = File(_localTorrent(r));
          if (!await file.exists()) {
            throw Aria2Exception('The .torrent file is not on this PC '
                'any more: ${p.basename(r.link)}');
          }
          final bytes = await file.readAsBytes();
          gid = await _eng(c.addTorrent(bytes, {'dir': dir, 'pause': 'true'}));
        }
      case RequestKind.direct:
        if (!_web.hasMatch(r.link)) {
          throw Aria2Exception('Only http and https links download.');
        }
        gid = await _eng(c.addUri([r.link], {'dir': dir}));
    }
    _gids[r.id] = gid;
    _claimedAt.remove(r.id);
    await episodes.updateRequest(r.id,
        state: RequestState.downloading, runBy: _me, clearError: true);
  }

  static final _web = RegExp('^https?://', caseSensitive: false);

  /// [r]'s `.torrent` file, when it may be opened: one chosen by hand on
  /// this device (it then runs here from the start, see
  /// [EpisodeRepository.addRequest]), never a request another device or a
  /// feed made, nor a file on a network share.
  String _localTorrent(AnimeRequest r) {
    final path = r.link;
    // A network path would make Windows send the user's login to whoever
    // runs it: only a file on this device.
    if (path.startsWith(r'\\') || path.startsWith('//')) {
      throw Aria2Exception('A .torrent on a network share is not '
          'opened. Download it to this PC first.');
    }
    if (r.runBy != _me) {
      throw Aria2Exception('A .torrent file is opened only on the device '
          'it was added on.');
    }
    if (!path.toLowerCase().endsWith('.torrent') || !p.isAbsolute(path)) {
      throw Aria2Exception('This is not a .torrent file.');
    }
    return path;
  }

  Future<void> _follow(AnimeRequest r) async {
    final gid = _gids[r.id];
    if (gid == null) return;
    final c = await _aria2();
    final Aria2Status st;
    try {
      st = await _eng(c.tellStatus(gid));
    } on Aria2Exception catch (e) {
      // aria2 forgot it (removed by hand, or restarted under us): it
      // starts again next pass, where it was.
      if (e.message.contains('is not found')) {
        _gids.remove(r.id);
        _live.remove(r.id);
        return;
      }
      rethrow;
    }

    // A magnet's or a .torrent link's file list: the real download follows.
    if (st.complete && st.followedBy.isNotEmpty) {
      _gids[r.id] = st.followedBy.first;
      return;
    }
    if (st.failed) {
      _gids.remove(r.id);
      _live.remove(r.id);
      await _eng(c.remove(gid));
      await episodes.updateRequest(r.id,
          state: RequestState.failed,
          error: st.errorMessage ?? 'stopped by aria2');
      return;
    }
    if (st.paused && st.files.isNotEmpty) {
      final pick = pickFiles(st.files, r.episodeList);
      if (pick.isEmpty) {
        _gids.remove(r.id);
        await _eng(c.remove(gid));
        await episodes.updateRequest(r.id,
            state: RequestState.failed,
            error: 'None of the episodes asked for is in it.');
        return;
      }
      await _eng(c.selectFiles(gid, [for (final f in pick) f.index]));
      await _eng(c.unpause(gid));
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
    if (seeding && !_moved.containsKey(r.id)) {
      // Seeding (a ratio was chosen): the episodes are already whole.
      _moved[r.id] = await _file(r, st);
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

  /// Requests whose files were copied out while they seed → what was
  /// filed then.
  final _moved = <String, _Filed>{};

  Future<void> _finish(AnimeRequest r, Aria2Status st, TorrentEngine c) async {
    final filed = _moved[r.id] ?? await _file(r, st, move: true);
    _moved.remove(r.id);
    _gids.remove(r.id);
    _live.remove(r.id);
    _written.remove(r.id);
    await _eng(c.remove(st.gid));
    // Files that couldn't be filed stay in the incoming folder.
    if (filed.count > 0 && filed.kept == 0) await _deleteIncoming(r.id);
    await episodes.updateRequest(r.id,
        sizeBytes: st.totalLength, doneBytes: st.totalLength);
    if (filed.count == 0) {
      await episodes.updateRequest(r.id,
          state: RequestState.failed,
          error: r.mediaId == null
              ? 'Downloaded, but not linked to a show. The files are in '
                  '${_dir(r.id)}.'
              : 'Downloaded, but no episode could be told from the file '
                  'names. The files are in ${_dir(r.id)}.');
      return;
    }
    await episodes.updateRequest(r.id, state: RequestState.done);
  }

  /// Puts the finished episodes in the Anime folder and records them.
  /// While seeding they're copied (aria2 still reads them); else moved.
  /// A lone video for a lone episode asked for is that episode, whatever
  /// its name says: you may have corrected the number when adding it.
  Future<_Filed> _file(AnimeRequest r, Aria2Status st,
      {bool move = false}) async {
    final files = [
      for (final f in st.files)
        if (f.selected && _isVideo(f.path) && f.length > 0) f
    ];
    final mediaId = r.mediaId;
    var count = 0, kept = 0;
    for (final f in files) {
      final name = ReleaseName.parse(p.basename(f.path));
      final ep = r.episodeList.length == 1 && files.length == 1
          ? r.episodeList.single
          : name.episode;
      if (mediaId == null || ep == null) {
        _log.info('${r.id}: kept ${f.path}, no episode for it');
        kept++;
        continue;
      }
      final title = safeName(await showTitle(mediaId) ?? r.title);
      final want = p.join(animeRoot, title,
          '$title - ${ep.toString().padLeft(2, '0')}${p.extension(f.path)}');
      await Directory(p.dirname(want)).create(recursive: true);
      final src = File(f.path);
      final to = await freeEpisodePath(want, f.length);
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
      count++;
    }
    return (count: count, kept: kept);
  }

  /// [to] is never an existing file here (see [freeEpisodePath]): a
  /// rename onto one would replace it.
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
  /// asked for, or all its video files when none were named. A torrent
  /// with a single video is taken for a single episode asked for, whatever
  /// its name says: you may have corrected the number when adding it.
  static List<Aria2File> pickFiles(List<Aria2File> files, List<int> wanted) {
    final videos = [for (final f in files) if (_isVideo(f.path)) f];
    if (wanted.isEmpty) return videos;
    if (videos.length == 1 && wanted.length == 1) return videos;
    int? ep(Aria2File f) => ReleaseName.parse(p.basename(f.path)).episode;
    return [
      for (final f in videos)
        if (ep(f) case final e? when wanted.contains(e)) f
    ];
  }

  /// Stops a download here; you can start it again.
  Future<void> stop(String id) async {
    await episodes.updateRequest(id, state: RequestState.stopped);
    await _letGo(id);
    _liveC.add(liveNow);
  }

  /// Back in the queue, for any PC (see [EpisodeRepository.retryRequest]).
  Future<void> retry(String id) => episodes.retryRequest(id);

  /// Stops it and takes it off the list; what was downloaded so far goes.
  Future<void> remove(String id) async {
    await episodes.removeRequest(id);
    await _letGo(id);
    _liveC.add(liveNow);
  }
}

typedef _Filed = ({int count, int kept});

/// Where an episode of [size] bytes may be filed as [path]: [path] when
/// it is free or holds a file of that very size (the same episode filed
/// again, as after a restart while seeding), else the first free
/// "Name (2).mkv", "Name (3).mkv"… so another file is never replaced.
Future<String> freeEpisodePath(String path, int size) async {
  Future<bool> taken(String to) async {
    final type = await FileSystemEntity.type(to);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) return true;
    return await File(to).length() != size;
  }

  if (!await taken(path)) return path;
  final ext = p.extension(path);
  final stem = path.substring(0, path.length - ext.length);
  for (var i = 2; i < 1000; i++) {
    final to = '$stem ($i)$ext';
    if (!await taken(to)) return to;
  }
  throw Aria2Exception('No free name for ${p.basename(path)}.');
}

/// A show title as a folder and file name on Windows: no forbidden
/// character, no trailing dot or space, no device name (CON, NUL, COM1…).
String safeName(String s) {
  var t = stripTrailingDotsAndSpaces(s
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim());
  if (t.length > 80) t = stripTrailingDotsAndSpaces(t.substring(0, 80).trim());
  return t.isEmpty ? 'Show' : avoidWindowsDeviceName(t);
}

// ------------------------------------------------------------ settings

/// iPhone (0.7.10): whether the episodes you ask for there download on the
/// iPhone itself (on by default) or wait for your PC.
abstract final class PhoneDownloadPrefs {
  static const key = 'anime_dl_on_phone';

  static Future<bool> onPhone(Future<String?> Function(String key) pref) async =>
      await pref(key) != '0';
}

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

/// The download queue and what runs it: aria2 on the PC, the built-in
/// engine on the iPhone (no [daemon] there).
class AnimeTorrents {
  AnimeTorrents(this.daemon, this.downloads);
  final Aria2Daemon? daemon;
  final AnimeDownloads downloads;
}
