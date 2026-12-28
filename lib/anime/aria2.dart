import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:logging/logging.dart';

final _log = Logger('aria2');

/// aria2's JSON-RPC (plan 0.7.1, E2): one call, its result or an error.
abstract interface class Aria2Rpc {
  Future<Object?> call(String method, List<Object?> params);
}

class Aria2Exception implements Exception {
  Aria2Exception(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => 'Aria2Exception($code): $message';
}

/// JSON-RPC over HTTP on 127.0.0.1, with the run's secret.
class HttpAria2Rpc implements Aria2Rpc {
  HttpAria2Rpc(this.port, this.secret, {HttpClient? client})
      : _client = client ?? HttpClient();

  final int port;
  final String secret;
  final HttpClient _client;
  var _id = 0;

  @override
  Future<Object?> call(String method, List<Object?> params) async {
    final req = await _client
        .postUrl(Uri(scheme: 'http', host: '127.0.0.1', port: port, path: '/jsonrpc'))
        .timeout(const Duration(seconds: 10));
    req.headers.contentType = ContentType.json;
    // With its length: aria2 can't read a chunked body ("Parse error.").
    final payload = utf8.encode(jsonEncode({
      'jsonrpc': '2.0',
      'id': '${++_id}',
      'method': method,
      'params': ['token:$secret', ...params],
    }));
    req.contentLength = payload.length;
    req.add(payload);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    final Object? j;
    try {
      j = jsonDecode(body);
    } on FormatException {
      throw Aria2Exception('HTTP ${res.statusCode}: not JSON');
    }
    if (j is! Map<String, dynamic>) throw Aria2Exception('odd answer');
    final err = j['error'];
    if (err is Map<String, dynamic>) {
      throw Aria2Exception('${err['message']}', code: err['code'] as int?);
    }
    return j['result'];
  }

  void close() => _client.close(force: true);
}

/// One file of a download.
class Aria2File {
  const Aria2File(
      {required this.index,
      required this.path,
      required this.length,
      required this.completedLength,
      required this.selected});

  /// 1-based, as `select-file` counts.
  final int index;
  final String path;
  final int length;
  final int completedLength;
  final bool selected;

  static Aria2File fromJson(Map<String, dynamic> j) => Aria2File(
        index: int.parse(j['index'] as String),
        path: j['path'] as String? ?? '',
        length: int.tryParse(j['length'] as String? ?? '') ?? 0,
        completedLength:
            int.tryParse(j['completedLength'] as String? ?? '') ?? 0,
        selected: (j['selected'] as String?) != 'false',
      );
}

/// What `aria2.tellStatus` says.
class Aria2Status {
  const Aria2Status({
    required this.gid,
    required this.status,
    this.totalLength = 0,
    this.completedLength = 0,
    this.downloadSpeed = 0,
    this.uploadSpeed = 0,
    this.connections = 0,
    this.numSeeders = 0,
    this.errorMessage,
    this.followedBy = const [],
    this.files = const [],
    this.name,
    this.note,
  });

  final String gid;

  /// active, waiting, paused, error, complete or removed.
  final String status;
  final int totalLength;
  final int completedLength;
  final int downloadSpeed;
  final int uploadSpeed;
  final int connections;
  final int numSeeders;
  final String? errorMessage;

  /// The download a magnet's or a `.torrent` link's metadata became.
  final List<String> followedBy;
  final List<Aria2File> files;

  /// The torrent's name, when it has one.
  final String? name;

  /// Why an active download doesn't move, when the engine knows (the
  /// iPhone's: no peer answers there).
  final String? note;

  bool get complete => status == 'complete';
  bool get failed => status == 'error' || status == 'removed';
  bool get paused => status == 'paused';

  static int _n(Object? v) => int.tryParse(v as String? ?? '') ?? 0;

  static Aria2Status fromJson(Map<String, dynamic> j) {
    final bt = j['bittorrent'];
    final info = bt is Map<String, dynamic> ? bt['info'] : null;
    return Aria2Status(
      gid: j['gid'] as String,
      status: j['status'] as String? ?? 'waiting',
      totalLength: _n(j['totalLength']),
      completedLength: _n(j['completedLength']),
      downloadSpeed: _n(j['downloadSpeed']),
      uploadSpeed: _n(j['uploadSpeed']),
      connections: _n(j['connections']),
      numSeeders: _n(j['numSeeders']),
      errorMessage: j['errorMessage'] as String?,
      followedBy: [
        for (final g in (j['followedBy'] as List<dynamic>? ?? const []))
          g as String
      ],
      files: [
        for (final f in (j['files'] as List<dynamic>? ?? const []))
          Aria2File.fromJson(f as Map<String, dynamic>)
      ],
      name: info is Map<String, dynamic> ? info['name'] as String? : null,
    );
  }
}

/// What the download queue drives: aria2 on the PC, the built-in engine
/// on the iPhone (`PhoneTorrentEngine`). A gid it doesn't know makes
/// [tellStatus] throw an [Aria2Exception] that says "is not found".
abstract interface class TorrentEngine {
  Future<String> addUri(List<String> uris, Map<String, String> options);
  Future<String> addTorrent(List<int> torrent, Map<String, String> options);
  Future<Aria2Status> tellStatus(String gid);

  /// [indexes] are 1-based, as [Aria2File.index].
  Future<void> selectFiles(String gid, List<int> indexes);
  Future<void> unpause(String gid);
  Future<void> remove(String gid);
}

/// The calls SnyBy makes.
class Aria2Client implements TorrentEngine {
  Aria2Client(this.rpc);
  final Aria2Rpc rpc;

  @override
  Future<String> addUri(List<String> uris, Map<String, String> options) async =>
      await rpc.call('aria2.addUri', [uris, options]) as String;

  @override
  Future<String> addTorrent(List<int> torrent, Map<String, String> options) async =>
      await rpc.call(
          'aria2.addTorrent', [base64Encode(torrent), <String>[], options]) as String;

  @override
  Future<Aria2Status> tellStatus(String gid) async => Aria2Status.fromJson(
      await rpc.call('aria2.tellStatus', [gid]) as Map<String, dynamic>);

  /// Downloads only these files (1-based indexes).
  @override
  Future<void> selectFiles(String gid, List<int> indexes) =>
      rpc.call('aria2.changeOption', [
        gid,
        {'select-file': indexes.join(',')}
      ]);

  @override
  Future<void> unpause(String gid) => rpc.call('aria2.unpause', [gid]);
  Future<void> pause(String gid) => rpc.call('aria2.forcePause', [gid]);

  /// Stops it and forgets it.
  @override
  Future<void> remove(String gid) async {
    try {
      await rpc.call('aria2.forceRemove', [gid]);
    } on Aria2Exception {
      // Already stopped.
    }
    try {
      await rpc.call('aria2.removeDownloadResult', [gid]);
    } on Aria2Exception {
      // Not in the results.
    }
  }

  Future<void> changeGlobal(Map<String, String> options) =>
      rpc.call('aria2.changeGlobalOption', [options]);

  /// Options of one download (those aria2 lets change while it runs).
  Future<void> changeOption(String gid, Map<String, String> options) =>
      rpc.call('aria2.changeOption', [gid, options]);

  /// The downloads running or seeding now.
  Future<List<String>> activeGids() async {
    final active = await rpc.call('aria2.tellActive', const [
      ['gid']
    ]) as List<Object?>;
    return [
      for (final d in active) (d! as Map<String, dynamic>)['gid'] as String
    ];
  }

  Future<String> version() async =>
      ((await rpc.call('aria2.getVersion', const []) as Map<String, dynamic>)[
          'version'] as String?) ??
      '?';

  // Force: a plain shutdown first tells every torrent's trackers, which
  // held SnyBy's quit for seconds. The session is saved either way.
  Future<void> shutdown() => rpc.call('aria2.forceShutdown', const []);
}

/// Limits and seeding, from Settings › Anime (E4).
class TorrentSettings {
  const TorrentSettings(
      {this.downloadKiBs = 0, this.uploadKiBs = 0, this.seedRatio = 0});

  /// 0 = no limit.
  final int downloadKiBs;
  final int uploadKiBs;

  /// 0 = no seeding once done; else up to this ratio (1.0).
  final double seedRatio;

  Map<String, String> get global => {
        'max-overall-download-limit': '${downloadKiBs}K',
        'max-overall-upload-limit': '${uploadKiBs}K',
        ...seeding,
      };

  /// Seeding off once done (seed time 0), or up to the ratio you chose (a
  /// year is the time limit: aria2 stops at whichever comes first).
  Map<String, String> get seeding => seedRatio > 0
      ? {'seed-ratio': '$seedRatio', 'seed-time': '$_aYear'}
      : const {'seed-time': '0'};

  static const _aYear = 525600; // minutes
}

/// aria2c's command line: RPC on localhost only, with a secret, magnets
/// and `.torrent` links paused once their file list is known (so SnyBy
/// picks the episodes), at most two at a time.
List<String> aria2Args({
  required int port,
  required String secret,
  required String dir,
  required String sessionDir,
  required TorrentSettings settings,
}) =>
    [
      '--enable-rpc=true',
      '--rpc-listen-all=false',
      '--rpc-listen-port=$port',
      '--rpc-secret=$secret',
      '--rpc-allow-origin-all=false',
      '--dir=$dir',
      '--max-concurrent-downloads=2',
      '--continue=true',
      '--follow-torrent=mem',
      '--pause-metadata=true',
      '--bt-save-metadata=false',
      '--enable-dht=true',
      '--dht-file-path=$sessionDir${Platform.pathSeparator}dht.dat',
      // Seeding off once done, or up to the ratio you chose.
      for (final MapEntry(:key, :value) in settings.seeding.entries)
        '--$key=$value',
      '--max-overall-download-limit=${settings.downloadKiBs}K',
      '--max-overall-upload-limit=${settings.uploadKiBs}K',
      '--file-allocation=none',
      '--auto-file-renaming=false',
      '--allow-overwrite=true',
      '--console-log-level=warn',
      '--summary-interval=0',
      '--stop-with-process=$pid',
    ];

typedef Aria2Launcher = Future<Process> Function(String exe, List<String> args);

Future<Process> _launch(String exe, List<String> args) =>
    Process.start(exe, args, runInShell: false);

/// Runs aria2c while SnyBy runs (PC only): started on first use, with a
/// free local port and a random secret, stopped with the app.
class Aria2Daemon {
  Aria2Daemon({
    required this.exe,
    required this.dir,
    required this.sessionDir,
    required this.settings,
    Aria2Launcher? launcher,
    Aria2Rpc Function(int port, String secret)? rpcFactory,
  })  : _launcher = launcher ?? _launch,
        _rpcFactory = rpcFactory ?? HttpAria2Rpc.new;

  final Future<String> Function() exe;
  final String dir;
  final String sessionDir;
  final Future<TorrentSettings> Function() settings;
  final Aria2Launcher _launcher;
  final Aria2Rpc Function(int, String) _rpcFactory;

  Process? _process;
  Aria2Client? _client;
  Future<Aria2Client>? _starting;
  final _output = <String>[];

  bool get running => _process != null;

  /// The client, starting aria2c if needed.
  Future<Aria2Client> client() {
    final c = _client;
    if (c != null) return Future.value(c);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<Aria2Client> _start() async {
    final path = await exe();
    await Directory(dir).create(recursive: true);
    await Directory(sessionDir).create(recursive: true);
    final port = await _freePort();
    final secret = _secret();
    final args = aria2Args(
        port: port,
        secret: secret,
        dir: dir,
        sessionDir: sessionDir,
        settings: await settings());
    final proc = await _launcher(path, args);
    _process = proc;
    _output.clear();
    void keep(String l) {
      _output.add(l);
      if (_output.length > 40) _output.removeAt(0);
    }

    proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(keep);
    proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(keep);
    unawaited(proc.exitCode.then((code) {
      _log.info('aria2c stopped ($code): ${_output.take(5).join(' | ')}');
      if (identical(_process, proc)) {
        _process = null;
        _client = null;
      }
    }));
    final client = Aria2Client(_rpcFactory(port, secret));
    Object? last;
    for (var i = 0; i < 50; i++) {
      if (_process == null) break;
      try {
        final v = await client.version();
        _log.info('aria2c $v on port $port');
        _client = client;
        return client;
      } on Aria2Exception catch (e) {
        // aria2 answered, but not as asked: waiting won't help.
        last = e;
        break;
      } on Object catch (e) {
        last = e;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    proc.kill();
    _process = null;
    final said = [
      for (final l in _output)
        if (l.trim().isNotEmpty) l.trim()
    ];
    final why = last is Aria2Exception ? last.message : last?.toString();
    _log.warning('aria2c did not answer: $why'
        '${said.isEmpty ? '' : ' | ${said.last}'}');
    throw Aria2Exception('aria2c did not start'
        '${why != null ? ': $why' : said.isEmpty ? '' : ': ${said.last}'}');
  }

  /// Applies new limits to the running aria2c.
  Future<void> apply(TorrentSettings s) async {
    final c = _client;
    if (c == null) return;
    await c.changeGlobal(s.global);
    // New downloads take the global options; the running ones (seeding
    // included) are told too.
    for (final gid in await c.activeGids()) {
      try {
        await c.changeOption(gid, s.seeding);
      } on Aria2Exception {
        // Ended meanwhile.
      }
    }
  }

  Future<void> stop() async {
    final c = _client;
    _client = null;
    try {
      // Less than a quit waits (3 s), so aria2c is always killed below.
      await c?.shutdown().timeout(const Duration(seconds: 2));
    } on Object {
      // Killed below.
    }
    _process?.kill();
    _process = null;
  }

  static Future<int> _freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    return port;
  }

  static String _secret() {
    final r = Random.secure();
    return base64Url
        .encode([for (var i = 0; i < 24; i++) r.nextInt(256)])
        .replaceAll('=', '');
  }
}
