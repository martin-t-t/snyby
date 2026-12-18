import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:b_encode_decode/b_encode_decode.dart';
import 'package:crypto/crypto.dart';
import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/device_kind.dart';
import 'aria2.dart';
import 'tracker_announce.dart';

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
    TorrentTask Function(TorrentModel model, String dir)? newTask,
    Duration peerWait = const Duration(seconds: 60),
    List<Uri>? publicTrackers,
    DateTime Function()? now,
    Announce? announce,
  })  : _http = http ?? HttpClient.new,
        _setup = _Setup(
          newTask: newTask ?? TorrentTask.newTask,
          peerWait: peerWait,
          publicTrackers: publicTrackers ?? defaultPublicTrackers,
          now: now ?? DateTime.now,
          announce: announce ?? announceTo,
        ) {
    MetadataDownloader.setCacheDirectory(metadataCache);
  }

  final HttpClient Function() _http;
  final _Setup _setup;

  /// Well-known open trackers, asked as well as the torrent's own: a
  /// torrent whose trackers are dead or blocked still finds its swarm.
  /// dtorrent's DHT finds no peer (0.5.4 drops every DHT answer), so
  /// trackers are all there is; HTTP ones too, for networks that drop UDP.
  static final defaultPublicTrackers = [
    for (final u in const [
      'udp://tracker.opentrackr.org:1337/announce',
      'udp://open.stealth.si:80/announce',
      'udp://tracker.torrent.eu.org:451/announce',
      'udp://exodus.desync.com:6969/announce',
      'http://tracker.opentrackr.org:1337/announce',
      'http://nyaa.tracker.wf:7777/announce',
    ])
      Uri.parse(u),
  ];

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
      final job = _MagnetJob(link, dir, _setup);
      final gid = _add(job);
      job.start();
      return gid;
    }
    final job = _LinkJob(link, dir, _http,
        stall: linkStall, maxBytes: maxLinkBytes, onTorrent: (bytes) {
      // A link to a .torrent: it becomes the torrent, waiting for its files.
      return _TorrentJob(parseTorrent(bytes), dir, _setup);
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
        _TorrentJob(parseTorrent(Uint8List.fromList(torrent)), dir, _setup));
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

/// What every torrent of one engine shares.
class _Setup {
  const _Setup({
    required this.newTask,
    required this.peerWait,
    required this.publicTrackers,
    required this.now,
    required this.announce,
  });
  final TorrentTask Function(TorrentModel model, String dir) newTask;
  final Duration peerWait;
  final List<Uri> publicTrackers;
  final DateTime Function() now;
  final Announce announce;
}

/// How often a running torrent writes how it's doing to the log.
const _diagEvery = Duration(seconds: 30);

/// "2 of 7 trackers answered, 41 peers".
String trackerSummary(TrackerAnnouncer? a) => a == null
    ? 'no tracker asked yet'
    : '${a.answered} of ${a.trackers.length} trackers answered, '
        '${a.peers} peers';

/// The first 20 bytes: what trackers know a torrent by (v2 hashes are
/// truncated, as in BEP 52).
Uint8List _trackerHash(Uint8List hash) =>
    hash.length > 20 ? Uint8List.sublistView(hash, 0, 20) : hash;

/// A `.torrent` read with its true info hash.
///
/// dtorrent_task_v2 0.5.4 hashes the wrong bytes: it looks for the end of
/// the info dictionary by counting every `d` and `e` byte, so it stops at
/// the `e` of "length" or "files" and hashes `d6:le` or `d5:file`. Every
/// torrent then gets one of two made-up hashes that no tracker, DHT node
/// or peer knows: 0 peers, forever.
TorrentModel parseTorrent(Uint8List bytes) =>
    withInfoHash(TorrentParser.parseBytes(bytes), infoDictOf(bytes));

/// [model] with the hash of [info], its bencoded info dictionary.
TorrentModel withInfoHash(TorrentModel model, Uint8List info) {
  final v2 = model.version == TorrentVersion.v2 ||
      model.version == TorrentVersion.hybrid;
  final hash = v2 ? sha256.convert(info) : sha1.convert(info);
  return TorrentModel(
    name: model.name,
    files: model.files,
    infoHashBuffer: Uint8List.fromList(hash.bytes),
    pieceLength: model.pieceLength,
    pieces: model.pieces,
    announces: model.announces,
    nodes: model.nodes,
    length: model.length,
    version: model.version,
    metaVersion: model.metaVersion,
    fileTree: model.fileTree,
    pieceLayers: model.pieceLayers,
    rootHash: model.rootHash,
    infoDictBytes: info,
    rawData: model.rawData,
  );
}

/// The bytes of the top-level `info` value of a bencoded torrent.
Uint8List infoDictOf(Uint8List b) {
  Never bad() => throw const FormatException('This .torrent file is damaged.');
  int digits(int i, int stop) {
    var n = 0, j = i;
    for (; j < b.length && b[j] != stop; j++) {
      final d = b[j] - 0x30;
      if (d < 0 || d > 9) bad();
      n = n * 10 + d;
    }
    if (j >= b.length || j == i) bad();
    return n;
  }

  // The index just past the value starting at [i].
  int skip(int i) {
    if (i >= b.length) bad();
    switch (b[i]) {
      case 0x69: // i...e
        final e = b.indexOf(0x65, i);
        if (e < 0) bad();
        return e + 1;
      case 0x6c || 0x64: // l...e, d...e
        var j = i + 1;
        while (j < b.length && b[j] != 0x65) {
          j = skip(j);
        }
        if (j >= b.length) bad();
        return j + 1;
      default: // <length>:<bytes>
        final colon = b.indexOf(0x3a, i);
        if (colon < 0) bad();
        final end = colon + 1 + digits(i, 0x3a);
        if (end > b.length) bad();
        return end;
    }
  }

  if (b.isEmpty || b[0] != 0x64) bad();
  var i = 1;
  while (i < b.length && b[i] != 0x65) {
    final keyEnd = skip(i);
    final colon = b.indexOf(0x3a, i);
    final key = String.fromCharCodes(b, colon + 1, keyEnd);
    final valueEnd = skip(keyEnd);
    if (key == 'info') return Uint8List.sublistView(b, keyEnd, valueEnd);
    i = valueEnd;
  }
  bad();
}

/// Shown on a download row when no peer answers on this iPhone.
const noPeersNote =
    'no peers found on this network yet — let your PC download it';

/// The trackers to ask besides the torrent's own [announces] (which the
/// engine asks by itself): the magnet's, then the public ones, each once.
List<Uri> extraTrackers(
    Iterable<Uri> announces, Iterable<Uri> magnet, Iterable<Uri> public) {
  final seen = {for (final a in announces) '$a'};
  return [
    for (final t in [...magnet, ...public])
      if (seen.add('$t')) t,
  ];
}

/// The pieces no wanted file touches. dtorrent skips every piece of a
/// skipped file, even one it shares with a wanted file: that file's first
/// or last piece would never come, and it would stay just short of done.
Set<int> piecesToSkip(TorrentModel model, bool Function(int file) wants) {
  final pl = model.pieceLength;
  final count = model.pieces?.length ?? 0;
  final skip = <int>{}, keep = <int>{};
  for (var i = 0; i < model.files.length; i++) {
    final f = model.files[i];
    if (f.length == 0 || pl <= 0) continue;
    final into = wants(i) ? keep : skip;
    for (var piece = f.offset ~/ pl; piece <= (f.end - 1) ~/ pl; piece++) {
      if (piece < count) into.add(piece);
    }
  }
  return skip.difference(keep);
}

sealed class _Job {
  /// What this job turned into, once known.
  _Job? get becomes => null;
  Future<Aria2Status> status(String gid);
  Future<void> stop();
}

/// A magnet, until its file list (metadata) arrives from peers.
class _MagnetJob extends _Job {
  _MagnetJob(this.link, this.dir, this.setup) : _since = setup.now();
  final String link;
  final String dir;
  final _Setup setup;
  MetadataDownloader? _md;
  _TorrentJob? _became;
  String? _error;
  final DateTime _since;
  TrackerAnnouncer? _announcer;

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
      // The public trackers too: a magnet often names few, or none.
      md = MetadataDownloader(magnet.infoHashString,
          trackers: extraTrackers(
              const [], magnet.trackers, setup.publicTrackers));
    } on Object catch (e) {
      _error = '$e';
      return;
    }
    _md = md;
    final hash = _trackerHash(magnet.infoHash);
    final label = 'magnet ${magnet.infoHashString.toLowerCase()}';
    _log.info('$label: looking for its file list');
    final peerId = newPeerId();
    final announcer = _announcer = TrackerAnnouncer(
      trackers: extraTrackers(const [], magnet.trackers, setup.publicTrackers),
      label: label,
      announce: setup.announce,
      request: () => AnnounceRequest(
          infoHash: hash, peerId: peerId, port: 6881, left: 1),
      onPeers: (peers) {
        if (_md == null || _became != null) return;
        for (final p in peers) {
          try {
            md.addNewPeerAddress(
                CompactAddress(p.address, p.port), PeerSource.tracker);
          } on Object catch (e) {
            _log.fine('$label: peer ${p.address.address}: $e');
          }
        }
      },
    );
    announcer.start();
    md.createListener()
      ..on<MetaDataDownloadComplete>((e) {
        try {
          final bytes = Uint8List.fromList(e.data);
          final info = decode(bytes);
          final model = withInfoHash(
              TorrentParser.parseFromMap(<String, dynamic>{'info': info}),
              bytes);
          _became = _TorrentJob(model, dir, setup, trackers: magnet.trackers);
          _log.info('$label: file list received');
        } on Object catch (err) {
          _error = 'The file list from peers could not be read: $err';
        }
        announcer.stop();
        unawaited(md.stop());
      })
      ..on<MetaDataDownloadFailed>((e) => _error = e.error);
    unawaited(md.startDownload().catchError((Object e) {
      _error = '$e';
    }));
  }

  @override
  Future<Aria2Status> status(String gid) async {
    final waited = setup.now().difference(_since);
    if (_error == null && _became == null && waited > metadataTimeout) {
      _error = 'No peer sent the file list of this magnet in '
          '${metadataTimeout.inMinutes} minutes. Try again later, or add '
          'its .torrent link instead.';
      final md = _md;
      if (md != null) unawaited(PhoneTorrentEngine._stopQuietly(this));
    }
    final peers = _md?.activePeers.length ?? 0;
    return Aria2Status(
      gid: gid,
      status: _error != null ? 'error' : 'active',
      errorMessage: _error,
      connections: peers,
      note: _error == null && peers == 0
          ? waited >= setup.peerWait
              ? '$noPeersNote · ${trackerSummary(_announcer)}'
              : 'looking for peers · ${trackerSummary(_announcer)}'
          : null,
    );
  }

  @override
  Future<void> stop() async {
    _announcer?.stop();
    await _md?.stop();
  }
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

/// The engine's start failed with [error].
class _Failed {
  const _Failed(this.error);
  final Object error;
}

/// A torrent whose files are known: paused until [begin], then
/// downloading the [selected] files only.
class _TorrentJob extends _Job {
  _TorrentJob(this.model, this.dir, this.setup, {this.trackers = const []});
  final TorrentModel model;
  final String dir;
  final _Setup setup;

  /// The magnet's trackers, when it came from one.
  final List<Uri> trackers;

  /// When the engine started, and whether a peer ever connected.
  DateTime? _startedAt;
  bool _hadPeer = false;

  TrackerAnnouncer? _announcer;
  final _peerId = newPeerId();

  /// The engine's listening port, once it has started.
  int _port = 0;

  /// Peers named by trackers before the engine could take them.
  final _pending = <PeerAddress>[];

  /// The zone the engine runs in: its stray errors are logged there.
  Zone? _zone;
  bool _engineUp = false;
  DateTime? _lastDiag;
  int _strayErrors = 0;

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
          if (_engineUp) {
            // It takes peers already: let it run.
            _log.info('${model.name}: start() still pending after '
                '${startTimeout.inSeconds} s; running anyway');
            return;
          }
          _announcer?.stop();
          _log.info('${model.name}: the engine did not start in '
              '${startTimeout.inSeconds} s');
          _error ??= 'The torrent did not start on ${DeviceKind.here} within '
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
    final TorrentTask task;
    try {
      task = setup.newTask(model, dir);
    } on Object catch (e) {
      _error = 'The download could not start: $e';
      return;
    }
    _task = task;
    final all =
        extraTrackers(const [], [...model.announces, ...trackers],
            setup.publicTrackers);
    _log.info('${model.name}: starting, info hash ${model.infoHash}, '
        '${all.length} trackers');
    final announcer = _announcer = TrackerAnnouncer(
      trackers: all,
      label: model.name,
      announce: setup.announce,
      request: () => AnnounceRequest(
        infoHash: _trackerHash(model.infoHashBuffer),
        peerId: _peerId,
        port: _port > 0 ? _port : 6881,
        left: _left(),
      ),
      onPeers: (peers) {
        _pending.addAll(peers);
        _feed();
      },
    );
    // The engine runs in its own zone: what it lets slip (iOS refuses
    // multicast, so its UPnP and LSD sends fail) is logged, not "uncaught".
    final started = Completer<Object?>();
    final t0 = setup.now();
    runZonedGuarded(() {
      _zone = Zone.current;
      task.start().then((m) {
        if (!started.isCompleted) started.complete(m['tcp_socket']);
      }, onError: (Object e) {
        if (!started.isCompleted) started.complete(_Failed(e));
      });
    }, (e, st) {
      final n = ++_strayErrors;
      if (n <= 5) {
        _log.info('${model.name}: engine error (ignored): $e');
      } else {
        _log.fine('${model.name}: engine error (ignored): $e');
      }
    });
    // Trackers don't wait for the engine: if it's slow to start (port
    // mapping, DHT routers), they're asked anyway after a few seconds.
    final early = Timer(const Duration(seconds: 5), () {
      if (identical(_task, task) && !_done) announcer.start();
    });
    // Peers can go in as soon as the engine has its peer manager, even if
    // start() is still busy with something else (0.8.9 on iOS: LSD).
    final watch = Timer.periodic(const Duration(milliseconds: 250), (w) {
      if (!identical(_task, task) || _engineUp) {
        w.cancel();
      } else if (task.peersManager != null) {
        // (dtorrent makes it last in its _init, after the files.)
        w.cancel();
        // One more turn: start() sets its listeners up right after.
        Timer.run(() {
          if (!identical(_task, task) || _engineUp) return;
          _log.info('${model.name}: engine ready (start still pending)');
          _ready(task, announcer, early);
        });
      }
    });
    final outcome = await started.future;
    watch.cancel();
    if (!identical(_task, task)) {
      early.cancel();
      announcer.stop();
      return; // stopped meanwhile
    }
    final ms = setup.now().difference(t0).inMilliseconds;
    if (outcome is _Failed) {
      early.cancel();
      announcer.stop();
      _log.info('${model.name}: the engine did not start: ${outcome.error}');
      _error = 'The download could not start: ${outcome.error}';
      return;
    }
    _port = outcome is int ? outcome : 0;
    _log.info('${model.name}: engine started in $ms ms, port $_port');
    _ready(task, announcer, early);
  }

  /// Once the engine can take peers: files chosen, trackers asked, the
  /// peers found so far handed over. Runs once.
  void _ready(TorrentTask task, TrackerAnnouncer announcer, Timer early) {
    if (_engineUp) return;
    _engineUp = true;
    _startedAt = setup.now();
    if (early.isActive) {
      early.cancel();
      announcer.start();
    }
    try {
      task.setFilePriorities({
        for (var i = 0; i < model.files.length; i++)
          i: _wants(i) ? FilePriority.normal : FilePriority.skip
      });
      task.pieceManager?.pieceSelector
          .setSkippedPieces(piecesToSkip(model, _wants));
    } on Object catch (e) {
      _log.info('${model.name}: choosing files: $e');
    }
    _feed();
  }

  /// Bytes still wanted.
  int _left() {
    var n = 0;
    for (var i = 0; i < model.files.length; i++) {
      if (_wants(i)) n += model.files[i].length;
    }
    final got = _task?.downloaded ?? 0;
    return n - got > 0 ? n - got : 0;
  }

  /// Hands the trackers' peers to the engine, once it can take them.
  void _feed() {
    final task = _task;
    if (task == null || !_engineUp || _pending.isEmpty) return;
    final peers = [..._pending];
    _pending.clear();
    void add() {
      for (final p in peers) {
        try {
          task.addPeer(CompactAddress(p.address, p.port), PeerSource.tracker);
        } on Object catch (e) {
          _log.fine('${model.name}: peer ${p.address.address}: $e');
        }
      }
    }

    final zone = _zone;
    zone == null ? add() : zone.run(add);
  }

  /// Every [_diagEvery], a line in the log on how it's doing.
  void _diagnose(TorrentTask task, int done, int total) {
    final now = setup.now();
    final last = _lastDiag;
    if (last != null && now.difference(last) < _diagEvery) return;
    _lastDiag = now;
    if (last == null) return; // the first one after 30 s
    _log.info('${model.name}: peers known ${task.allPeersNumber}, '
        'connected ${task.connectedPeersNumber}, '
        'seeders ${task.seederNumber}, '
        '${(done / 1048576).toStringAsFixed(1)} of '
        '${(total / 1048576).toStringAsFixed(1)} MB, '
        '↓ ${(task.currentDownloadSpeed * 1000 / 1024).round()} KB/s, '
        '${trackerSummary(_announcer)}');
  }

  /// Why nothing moves, while no peer is connected.
  String? _note(TorrentTask? task) {
    if (task == null || _done || _error != null) return null;
    if (task.connectedPeersNumber > 0) {
      _hadPeer = true;
      return null;
    }
    final asked = trackerSummary(_announcer);
    final since = _startedAt;
    if (since == null) return 'starting · $asked';
    if (_hadPeer) return 'no peers right now — still looking · $asked';
    if (setup.now().difference(since) < setup.peerWait) {
      return 'looking for peers · $asked';
    }
    final known = task.allPeersNumber;
    return known == 0
        ? '$noPeersNote · $asked'
        : '$known peers found but none answers on this network — '
            'let your PC download it · $asked';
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
    if (task != null && _engineUp && !_done) _diagnose(task, done, total);
    if (task != null && !_done && total > 0 && done >= total) {
      // Whole: stop now (no seeding on the iPhone), so the files are
      // closed before they're moved.
      _done = true;
      _task = null;
      _announcer?.stop();
      _log.info('${model.name}: done');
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
      note: _note(task),
    );
  }

  @override
  Future<void> stop() async {
    final task = _task;
    _task = null;
    _announcer?.stop();
    final zone = _zone;
    if (task == null) return;
    // In the engine's zone, so its stray errors while stopping stay quiet.
    await (zone == null ? task.stop() : zone.run(task.stop));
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
