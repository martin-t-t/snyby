import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:b_encode_decode/b_encode_decode.dart';
import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'aria2.dart';

final _log = Logger('anime.phone');

/// The iPhone's own download engine (0.7.10): torrents and magnets in pure
/// Dart (dtorrent_task_v2), and direct links over HTTP. It answers the
/// download queue as aria2 does on the PC: a magnet or a `.torrent` waits
/// paused with its file list until files are chosen; a finished torrent
/// stops at once (the iPhone doesn't seed afterwards).
///
/// iOS stops apps soon after they leave the screen, so this only runs
/// while SnyBy is open: [close] saves where each torrent was, and the next
/// engine picks up from there.
class PhoneTorrentEngine implements TorrentEngine {
  PhoneTorrentEngine({
    required String metadataCache,
    HttpClient Function()? http,
    this.linkStall = const Duration(seconds: 60),
    this.maxLinkBytes = defaultMaxLinkBytes,
  }) : _http = http ?? HttpClient.new {
    MetadataDownloader.setCacheDirectory(metadataCache);
  }

  final HttpClient Function() _http;

  /// How long a direct link may send nothing before it fails.
  final Duration linkStall;

  /// The largest file a direct link may bring when the site doesn't say
  /// its size (or says more).
  final int maxLinkBytes;

  /// 16 GiB: far above any episode.
  static const defaultMaxLinkBytes = 16 << 30;
  final _jobs = <String, _Job>{};
  var _next = 0;
  var _closed = false;

  /// The largest `.torrent` fetched from a link.
  static const maxTorrentBytes = 8 << 20;

  String _add(_Job job) {
    if (_closed) throw Aria2Exception('The engine was closed.');
    final gid = 'p${++_next}';
    _jobs[gid] = job;
    return gid;
  }

  _Job _job(String gid) =>
      _jobs[gid] ?? (throw Aria2Exception('GID $gid is not found'));

  static String _dir(Map<String, String> options) =>
      options['dir'] ?? (throw ArgumentError('dir is required'));

  @override
  Future<String> addUri(List<String> uris, Map<String, String> options) async {
    final link = uris.first;
    final dir = _dir(options);
    await Directory(dir).create(recursive: true);
    if (link.startsWith('magnet:')) {
      final job = _MagnetJob(link, dir);
      final gid = _add(job);
      job.start();
      return gid;
    }
    final job = _LinkJob(link, dir, _http,
        stall: linkStall, maxBytes: maxLinkBytes, onTorrent: (bytes) {
      // A link to a .torrent: it becomes the torrent, waiting for its files.
      return _TorrentJob(TorrentParser.parseBytes(bytes), dir);
    });
    final gid = _add(job);
    job.start();
    return gid;
  }

  @override
  Future<String> addTorrent(List<int> torrent, Map<String, String> options) async {
    final dir = _dir(options);
    await Directory(dir).create(recursive: true);
    return _add(
        _TorrentJob(TorrentParser.parseBytes(Uint8List.fromList(torrent)), dir));
  }

  @override
  Future<Aria2Status> tellStatus(String gid) async {
    var job = _job(gid);
    // A magnet whose file list arrived, or a link that was a .torrent.
    final next = job.becomes;
    if (next != null) _jobs[gid] = job = next;
    return job.status(gid);
  }

  @override
  Future<void> selectFiles(String gid, List<int> indexes) async {
    final job = _job(gid);
    if (job is _TorrentJob) job.selected = {for (final i in indexes) i - 1};
  }

  @override
  Future<void> unpause(String gid) async {
    final job = _job(gid);
    // Started in the background: the queue sees it as running, and an
    // engine that never finishes starting shows as failed (see begin).
    if (job is _TorrentJob) job.beginSoon();
  }

  @override
  Future<void> remove(String gid) async {
    final job = _jobs.remove(gid);
    // Stopping can hang in the engine (trackers, peers): it's let go in
    // the background, so the queue goes on at once.
    if (job != null) unawaited(_stopQuietly(job));
  }

  static Future<void> _stopQuietly(_Job job) async {
    try {
      await job.stop().timeout(stopTimeout);
    } on Object catch (e) {
      _log.info('stopping a download: $e');
    }
  }

  /// How long stopping one download may take before it's left behind.
  static const stopTimeout = Duration(seconds: 10);

  /// Stops everything, saving where each torrent was. A gid asked about
  /// afterwards is not found.
  Future<void> close() async {
    _closed = true;
    final jobs = [..._jobs.values];
    _jobs.clear();
    for (final j in jobs) {
      try {
        await j.stop().timeout(stopTimeout);
      } on Object catch (e) {
        _log.fine('stopping: $e');
      }
    }
  }
}

sealed class _Job {
  /// What this job turned into, once known.
  _Job? get becomes => null;
  Future<Aria2Status> status(String gid);
  Future<void> stop();
}

/// A magnet, until its file list (metadata) arrives from peers.
class _MagnetJob extends _Job {
  _MagnetJob(this.link, this.dir);
  final String link;
  final String dir;
  MetadataDownloader? _md;
  _TorrentJob? _became;
  String? _error;
  final _since = DateTime.now();

  /// How long peers have to send a magnet's file list.
  static const metadataTimeout = Duration(minutes: 4);

  @override
  _Job? get becomes => _became;

  void start() {
    final magnet = MagnetParser.parse(link);
    if (magnet == null) {
      _error = 'This magnet link could not be read.';
      return;
    }
    final MetadataDownloader md;
    try {
      md = MetadataDownloader.fromMagnet(link);
    } on Object catch (e) {
      _error = '$e';
      return;
    }
    _md = md;
    md.createListener()
      ..on<MetaDataDownloadComplete>((e) {
        try {
          final info = decode(Uint8List.fromList(e.data));
          final model =
              TorrentParser.parseFromMap(<String, dynamic>{'info': info});
          _became = _TorrentJob(model, dir, trackers: magnet.trackers);
        } on Object catch (err) {
          _error = 'The file list from peers could not be read: $err';
        }
        unawaited(md.stop());
      })
      ..on<MetaDataDownloadFailed>((e) => _error = e.error);
    unawaited(md.startDownload().catchError((Object e) {
      _error = '$e';
    }));
  }

  @override
  Future<Aria2Status> status(String gid) async {
    if (_error == null &&
        _became == null &&
        DateTime.now().difference(_since) > metadataTimeout) {
      _error = 'No peer sent the file list of this magnet in '
          '${metadataTimeout.inMinutes} minutes. Try again later, or add '
          'its .torrent link instead.';
      final md = _md;
      if (md != null) unawaited(PhoneTorrentEngine._stopQuietly(this));
    }
    return Aria2Status(
      gid: gid,
      status: _error != null ? 'error' : 'active',
      errorMessage: _error,
      connections: _md?.activePeers.length ?? 0,
    );
  }

  @override
  Future<void> stop() async => _md?.stop();
}

/// The first of a torrent's [name] and file [paths] that would reach
/// outside its download folder (`..` or a root), or null. Anyone can
/// make a torrent: its paths are checked before anything is written.
String? unsafeTorrentPath(String name, Iterable<String> paths) {
  for (final path in [name, ...paths]) {
    if (path.isEmpty ||
        path.startsWith('/') ||
        path.startsWith(r'\')) {
      return path;
    }
    for (final part in path.split(RegExp(r'[/\\]'))) {
      if (part == '..') return path;
    }
  }
  return null;
}

/// A torrent whose files are known: paused until [begin], then
/// downloading the [selected] files only.
class _TorrentJob extends _Job {
  _TorrentJob(this.model, this.dir, {this.trackers = const []});
  final TorrentModel model;
  final String dir;
  final List<Uri> trackers;

  /// 0-based; all files until chosen.
  Set<int>? selected;
  TorrentTask? _task;
  bool _done = false;
  String? _error;

  bool _wants(int i) => selected?.contains(i) ?? true;

  /// True from [beginSoon] until the engine has started (or failed).
  bool _starting = false;

  /// How long the engine may take to start a torrent.
  static const startTimeout = Duration(seconds: 90);

  void beginSoon() {
    if (_task != null || _done || _starting) return;
    _starting = true;
    unawaited(begin()
        .timeout(startTimeout, onTimeout: () {
          _error ??= 'The torrent did not start on this iPhone within '
              '${startTimeout.inSeconds} s. Try again, or let your PC '
              'download it.';
        })
        .whenComplete(() => _starting = false));
  }

  Future<void> begin() async {
    if (_task != null || _done) return;
    final unsafe = unsafeTorrentPath(model.name, [
      for (final f in model.files) f.path,
    ]);
    if (unsafe != null) {
      _error = 'This torrent names a file outside its folder ($unsafe): '
          'it is not downloaded.';
      return;
    }
    try {
      final task = TorrentTask.newTask(model, dir);
      _task = task;
      await task.start();
      task.setFilePriorities({
        for (var i = 0; i < model.files.length; i++)
          i: _wants(i) ? FilePriority.normal : FilePriority.skip
      });
      for (final t in trackers) {
        try {
          task.startAnnounceUrl(t, model.infoHashBuffer);
        } on Object catch (e) {
          _log.fine('tracker $t: $e');
        }
      }
    } on Object catch (e) {
      _error = 'The download could not start: $e';
    }
  }

  /// Bytes of file [i] whose pieces are complete.
  int _doneBytes(int i, bool Function(int piece) has) {
    final f = model.files[i];
    if (f.length == 0) return 0;
    final pl = model.pieceLength;
    var n = 0;
    for (var piece = f.offset ~/ pl; piece <= (f.end - 1) ~/ pl; piece++) {
      if (!has(piece)) continue;
      final from = f.offset > piece * pl ? f.offset : piece * pl;
      final to = f.end < (piece + 1) * pl ? f.end : (piece + 1) * pl;
      n += to - from;
    }
    return n;
  }

  String _path(int i) {
    final files = _task?.fileManager?.files;
    if (files != null && files.length == model.files.length) {
      return files[i].filePath;
    }
    return p.joinAll([dir, ...model.files[i].path.split('/')]);
  }

  @override
  Future<Aria2Status> status(String gid) async {
    final task = _task;
    final bits = task?.fileManager?.localBitfield;
    bool has(int piece) => bits?.getBit(piece) ?? _done;
    var total = 0, done = 0;
    final files = <Aria2File>[];
    for (var i = 0; i < model.files.length; i++) {
      final f = model.files[i];
      if (f.isPaddingFile) continue;
      final got = task == null && !_done ? 0 : _doneBytes(i, has);
      final want = _wants(i);
      if (want) {
        total += f.length;
        done += got;
      }
      files.add(Aria2File(
          index: i + 1,
          path: _path(i),
          length: f.length,
          completedLength: got,
          selected: want));
    }
    if (task != null && !_done && total > 0 && done >= total) {
      // Whole: stop now (no seeding on the iPhone), so the files are
      // closed before they're moved.
      _done = true;
      _task = null;
      try {
        await task.stop().timeout(PhoneTorrentEngine.stopTimeout);
      } on Object catch (e) {
        _log.fine('stopping a finished torrent: $e');
      }
    }
    return Aria2Status(
      gid: gid,
      status: _error != null
          ? 'error'
          : _done
              ? 'complete'
              : task == null && !_starting
                  ? 'paused'
                  : 'active',
      errorMessage: _error,
      totalLength: total,
      completedLength: _done ? total : done,
      // dtorrent counts bytes per millisecond.
      downloadSpeed: ((task?.currentDownloadSpeed ?? 0) * 1000).round(),
      uploadSpeed: ((task?.uploadSpeed ?? 0) * 1000).round(),
      connections: task?.connectedPeersNumber ?? 0,
      numSeeders: task?.seederNumber ?? 0,
      files: files,
      name: model.name,
    );
  }

  @override
  Future<void> stop() async {
    final task = _task;
    _task = null;
    await task?.stop();
  }
}

/// A link over HTTP: a `.torrent` (then [becomes] that torrent) or the
/// video itself, saved in the folder.
class _LinkJob extends _Job {
  _LinkJob(this.link, this.dir, this._http,
      {required this.stall, required this.maxBytes, required this.onTorrent});
  final String link;
  final String dir;
  final HttpClient Function() _http;
  final Duration stall;
  final int maxBytes;
  final _Job Function(Uint8List bytes) onTorrent;

  HttpClient? _client;
  _Job? _became;
  String? _error, _path;
  int _total = 0, _got = 0;
  bool _done = false, _stopped = false;

  @override
  _Job? get becomes => _became;

  void start() => unawaited(_run().catchError((Object e) {
        if (!_stopped) _error = e is Aria2Exception ? e.message : '$e';
      }));

  Future<void> _run() async {
    final uri = Uri.parse(link);
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      throw Aria2Exception('Only http and https links download here.');
    }
    final client = _client = _http()
      ..connectionTimeout = const Duration(seconds: 30)
      ..idleTimeout = const Duration(seconds: 30);
    try {
      await _read(uri, client);
    } on TimeoutException {
      throw Aria2Exception('The site sent nothing for ${stall.inSeconds} s: '
          'the download stopped. Try again later.');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _read(Uri uri, HttpClient client) async {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 45));
    final res = await req.close().timeout(const Duration(seconds: 45));
    if (res.statusCode != 200) {
      throw Aria2Exception('The site answered ${res.statusCode}.');
    }
    final type = res.headers.contentType?.mimeType ?? '';
    final name = _fileName(res, uri);
    if (type.contains('bittorrent') || name.toLowerCase().endsWith('.torrent')) {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(stall)) {
        bytes.add(chunk);
        if (bytes.length > PhoneTorrentEngine.maxTorrentBytes) {
          throw Aria2Exception('That .torrent file is too large.');
        }
      }
      _became = onTorrent(bytes.takeBytes());
      return;
    }
    final announced = res.contentLength;
    if (announced > maxBytes) {
      throw Aria2Exception('The file is too large '
          '(${announced >> 20} MB; at most ${maxBytes >> 20} MB).');
    }
    _total = announced < 0 ? 0 : announced;
    // Never more than the site said, nor than the cap when it said nothing.
    final limit = announced < 0 ? maxBytes : announced;
    final path = _path = p.join(dir, name);
    final sink = File(path).openWrite();
    try {
      await for (final chunk in res.timeout(stall)) {
        if (_stopped) break;
        if (_got + chunk.length > limit) {
          throw Aria2Exception(announced < 0
              ? 'The file is too large (over ${maxBytes >> 20} MB).'
              : 'The site sent more than the $announced bytes it announced.');
        }
        sink.add(chunk);
        _got += chunk.length;
      }
    } finally {
      await sink.close();
    }
    if (_stopped) return;
    if (announced >= 0 && _got < announced) {
      throw Aria2Exception('The download ended early ($_got of $announced '
          'bytes). Try again.');
    }
    _done = true;
  }

  static String _fileName(HttpClientResponse res, Uri uri) {
    final cd = res.headers.value('content-disposition') ?? '';
    final m = RegExp(r'''filename\*?=(?:UTF-8'')?"?([^";]+)"?''',
            caseSensitive: false)
        .firstMatch(cd);
    var name = m != null
        ? Uri.decodeComponent(m.group(1)!)
        : (uri.pathSegments.isEmpty ? '' : uri.pathSegments.last);
    name = p.basename(name.replaceAll(r'\', '/'));
    return name.isEmpty || name == '.' || name == '..' ? 'download' : name;
  }

  @override
  Future<Aria2Status> status(String gid) async {
    final path = _path;
    final total = _done && _total == 0 ? _got : _total;
    return Aria2Status(
      gid: gid,
      status: _error != null
          ? 'error'
          : _done
              ? 'complete'
              : 'active',
      errorMessage: _error,
      totalLength: total,
      completedLength: _got,
      files: [
        if (path != null)
          Aria2File(
              index: 1,
              path: path,
              length: total,
              completedLength: _got,
              selected: true),
      ],
    );
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _client?.close(force: true);
    await _became?.stop();
  }
}

/// The iPhone's engine, made when a download needs it and closed when
/// SnyBy leaves the screen.
class PhoneTorrents {
  PhoneTorrents({required this.metadataCache});
  final String metadataCache;
  PhoneTorrentEngine? _engine;

  Future<TorrentEngine> client() async =>
      _engine ??= PhoneTorrentEngine(metadataCache: metadataCache);

  /// Saves where each torrent was and stops them; the next [client] is a
  /// new engine, and the queue starts them again from there.
  Future<void> suspend() async {
    final e = _engine;
    _engine = null;
    await e?.close();
  }
}
