import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('soulseek');

/// Soulseek on the PC through slskd (plan Task 8, R14, A4).
///
/// SnyBy writes slskd's whole config: the account, **no shared folders**,
/// the listen port, and the web API bound to localhost with a random key.
/// Neither the password nor the key is ever logged.

class SoulseekException implements Exception {
  SoulseekException(this.message);
  final String message;
  @override
  String toString() => 'SoulseekException: $message';
}

/// slskd answered with an HTTP error status.
class SlskdHttpException extends SoulseekException {
  SlskdHttpException(this.status, String method)
      : super('slskd answered $status to $method');
  final int status;

  /// slskd refused SnyBy's API key: waiting longer or another Soulseek name
  /// will not help.
  bool get forbidden => status == 401 || status == 403;
}

/// Where secrets live (the platform's secure storage in the app).
abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class SoulseekCredentials {
  const SoulseekCredentials(this.username, this.password, {this.own = false});
  final String username;
  final String password;

  /// Entered by the user ("Use my own account") rather than generated.
  final bool own;

  @override
  String toString() => 'SoulseekCredentials($username, ***)';
}

/// The device's Soulseek account: generated on first use (R14), or the
/// user's own.
class SoulseekAccount {
  SoulseekAccount(this.secrets, {Random? random})
      : _random = random ?? Random.secure();

  final SecretStore secrets;
  final Random _random;

  static const _userKey = 'soulseek_username';
  static const _passKey = 'soulseek_password';
  static const _ownKey = 'soulseek_own';

  Future<SoulseekCredentials?> current() async {
    final u = await secrets.read(_userKey);
    final pw = await secrets.read(_passKey);
    if (u == null || pw == null) return null;
    return SoulseekCredentials(u, pw,
        own: await secrets.read(_ownKey) == 'true');
  }

  /// The stored account, or a new random one.
  Future<SoulseekCredentials> ensure() async =>
      await current() ?? await regenerate();

  /// A new random account (the name was taken, or first use).
  Future<SoulseekCredentials> regenerate() async {
    final c = SoulseekCredentials(
        'snyby-${_chars(6, 'abcdefghijklmnopqrstuvwxyz0123456789')}',
        _chars(24,
            'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'));
    await _save(c);
    return c;
  }

  /// "Use my own account".
  Future<void> useOwn(String username, String password) =>
      _save(SoulseekCredentials(username.trim(), password, own: true));

  Future<void> _save(SoulseekCredentials c) async {
    await secrets.write(_userKey, c.username);
    await secrets.write(_passKey, c.password);
    await secrets.write(_ownKey, c.own ? 'true' : 'false');
  }

  String _chars(int n, String alphabet) => String.fromCharCodes([
        for (var i = 0; i < n; i++)
          alphabet.codeUnitAt(_random.nextInt(alphabet.length)),
      ]);
}

/// Random key for slskd's web API (a fresh one each launch).
String newApiKey([Random? random]) {
  final r = random ?? Random.secure();
  return base64Url.encode([for (var i = 0; i < 32; i++) r.nextInt(256)]);
}

/// The Soulseek account, handed to slskd in its environment
/// (`SLSKD_SLSK_USERNAME`, `SLSKD_SLSK_PASSWORD`) rather than written to
/// its config file. The YAML file must not set them: it would win.
Map<String, String> slskdEnvironment(SoulseekCredentials account) => {
      'SLSKD_SLSK_USERNAME': account.username,
      'SLSKD_SLSK_PASSWORD': account.password,
    };

/// slskd's YAML config. Strings are double-quoted and escaped. Holds no
/// Soulseek password ([slskdEnvironment]).
String slskdConfig({
  required String apiKey,
  required String downloads,
  required String incomplete,
  int listenPort = 2234,
  int webPort = 5030,
}) {
  String q(String s) => '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
  return '''
# Written by SnyBy. Changes are overwritten.
remote_configuration: false
remote_file_management: false
flags:
  no_version_check: true
directories:
  downloads: ${q(downloads)}
  incomplete: ${q(incomplete)}
shares:
  directories: []
transfers:
  upload:
    slots: 1
web:
  port: $webPort
  ip_address: 127.0.0.1
  https:
    disabled: true
  authentication:
    disabled: false
    username: ${q(newApiKey())}
    password: ${q(newApiKey())}
    api_keys:
      snyby:
        key: ${q(apiKey)}
        role: readwrite
        cidr: 127.0.0.1/32,::1/128
soulseek:
  description: ""
  listen_port: $listenPort
''';
}

// ------------------------------------------------------------------- API

class SlskdServerState {
  const SlskdServerState(
      {required this.connected, required this.loggedIn, this.state = ''});
  final bool connected;
  final bool loggedIn;
  final String state;
}

class SoulseekFile {
  const SoulseekFile({
    required this.filename,
    required this.size,
    this.bitRate,
    this.bitDepth,
    this.sampleRate,
    this.lengthSeconds,
    this.variableBitRate,
  });

  /// Full remote path, backslash-separated.
  final String filename;
  final int size;
  final int? bitRate;
  final int? bitDepth;
  final int? sampleRate;
  final int? lengthSeconds;
  final bool? variableBitRate;

  String get name => filename.split(RegExp(r'[\\/]')).last;
  String get extension {
    final i = name.lastIndexOf('.');
    return i < 0 ? '' : name.substring(i + 1).toLowerCase();
  }

  static SoulseekFile fromJson(Map<String, dynamic> j) => SoulseekFile(
        filename: j['filename'] as String,
        size: (j['size'] as num).toInt(),
        bitRate: (j['bitRate'] as num?)?.toInt(),
        bitDepth: (j['bitDepth'] as num?)?.toInt(),
        sampleRate: (j['sampleRate'] as num?)?.toInt(),
        lengthSeconds: (j['length'] as num?)?.toInt(),
        variableBitRate: j['isVariableBitRate'] as bool?,
      );
}

class SoulseekResponse {
  const SoulseekResponse({
    required this.username,
    required this.files,
    this.hasFreeUploadSlot = false,
    this.uploadSpeed = 0,
    this.queueLength = 0,
  });
  final String username;
  final List<SoulseekFile> files;
  final bool hasFreeUploadSlot;
  final int uploadSpeed;
  final int queueLength;
}

class SoulseekTransfer {
  const SoulseekTransfer({
    required this.id,
    required this.username,
    required this.filename,
    required this.state,
    this.size = 0,
    this.bytesTransferred = 0,
    this.percent = 0,
  });
  final String id;
  final String username;
  final String filename;

  /// slskd's state, e.g. "Queued, Remotely", "InProgress",
  /// "Completed, Succeeded", "Completed, Errored".
  final String state;
  final int size;
  final int bytesTransferred;
  final double percent;

  bool get succeeded => state == 'Completed, Succeeded';
  bool get failed => state.startsWith('Completed') && !succeeded;
}

/// slskd's REST API (`/api/v0`), with the `X-API-Key` header.
class SlskdClient {
  SlskdClient(this.base, this.apiKey,
      {HttpClient? client, this.timeout = const Duration(seconds: 15)})
      : _http = client ?? HttpClient();

  final Uri base;
  final String apiKey;
  final Duration timeout;
  final HttpClient _http;

  void close() => _http.close(force: true);

  Future<Object?> _call(String method, String path, [Object? body]) async {
    final uri = base.resolve('api/v0/$path');
    try {
      final req = await _http.openUrl(method, uri).timeout(timeout);
      req.headers.set('X-API-Key', apiKey);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode >= 300) {
        throw SlskdHttpException(res.statusCode, method);
      }
      return text.isEmpty ? null : jsonDecode(text);
    } on TimeoutException {
      throw SoulseekException('slskd did not answer');
    } on IOException {
      throw SoulseekException('slskd is not running');
    } on FormatException {
      throw SoulseekException('unreadable answer from slskd');
    }
  }

  /// The Soulseek connection, from `GET application`: slskd 0.26 keeps
  /// `GET server` for administrators and answers 403 to a read-write key.
  Future<SlskdServerState> server() async {
    final app = await _call('GET', 'application') as Map<String, dynamic>;
    final j = (app['server'] as Map<String, dynamic>?) ?? const {};
    return SlskdServerState(
      connected: j['isConnected'] == true,
      loggedIn: j['isLoggedIn'] == true,
      state: (j['state'] as String?) ?? '',
    );
  }

  /// Starts a search; returns its id.
  Future<String> startSearch(String id, String text,
      {Duration searchTimeout = const Duration(seconds: 15)}) async {
    await _call('POST', 'searches', {
      'id': id,
      'searchText': text,
      'searchTimeout': searchTimeout.inMilliseconds,
      'filterResponses': true,
      'minimumResponseFileCount': 1,
      'responseLimit': 100,
    });
    return id;
  }

  Future<bool> searchComplete(String id) async {
    final j = await _call('GET', 'searches/${Uri.encodeComponent(id)}')
        as Map<String, dynamic>;
    return j['isComplete'] == true;
  }

  Future<List<SoulseekResponse>> searchResponses(String id) async {
    final list = await _call(
        'GET', 'searches/${Uri.encodeComponent(id)}/responses') as List<dynamic>;
    return [
      for (final r in list.cast<Map<String, dynamic>>())
        SoulseekResponse(
          username: r['username'] as String,
          files: [
            for (final f in (r['files'] as List<dynamic>? ?? const []))
              SoulseekFile.fromJson(f as Map<String, dynamic>),
          ],
          hasFreeUploadSlot: r['hasFreeUploadSlot'] == true,
          uploadSpeed: (r['uploadSpeed'] as num?)?.toInt() ?? 0,
          queueLength: (r['queueLength'] as num?)?.toInt() ?? 0,
        ),
    ];
  }

  Future<void> deleteSearch(String id) =>
      _call('DELETE', 'searches/${Uri.encodeComponent(id)}');

  Future<void> enqueue(String username, SoulseekFile file) => _call(
      'POST',
      'transfers/downloads/${Uri.encodeComponent(username)}',
      [
        {'filename': file.filename, 'size': file.size},
      ]);

  Future<List<SoulseekTransfer>> transfers(String username) async {
    final j = await _call(
            'GET', 'transfers/downloads/${Uri.encodeComponent(username)}')
        as Map<String, dynamic>;
    return [
      for (final d in (j['directories'] as List<dynamic>? ?? const []))
        for (final f in ((d as Map<String, dynamic>)['files'] as List<dynamic>? ??
            const []))
          if (f case final Map<String, dynamic> m)
            SoulseekTransfer(
              id: m['id'] as String,
              username: username,
              filename: m['filename'] as String,
              state: m['state'] as String,
              size: (m['size'] as num?)?.toInt() ?? 0,
              bytesTransferred: (m['bytesTransferred'] as num?)?.toInt() ?? 0,
              percent: (m['percentComplete'] as num?)?.toDouble() ?? 0,
            ),
    ];
  }

  Future<void> cancel(String username, String id) => _call('DELETE',
      'transfers/downloads/${Uri.encodeComponent(username)}/${Uri.encodeComponent(id)}?remove=true');
}

// --------------------------------------------------------------- service

/// Why slskd stopped, from its last output: the "Invalid configuration"
/// block when there is one, else its last error-looking lines.
String? slskdStopReason(List<String> lines) {
  final text = [for (final l in lines) l.trim()]..removeWhere((l) => l.isEmpty);
  if (text.isEmpty) return null;
  final invalid = text.indexWhere((l) => l.startsWith('Invalid configuration'));
  final picked = invalid >= 0
      ? text.sublist(invalid)
      : text.where((l) => RegExp(r'(ERR|FTL|error|exception)',
              caseSensitive: false)
          .hasMatch(l)).toList();
  final use = picked.isEmpty ? [text.last] : picked;
  final joined = use.take(6).join(' ');
  return joined.length > 300 ? '${joined.substring(0, 300)}…' : joined;
}

/// Starts slskd as a long-running child process, with [environment] added
/// to this process's own.
typedef Launcher = Future<Process> Function(
    String exe, List<String> args, Map<String, String> environment);

Future<Process> _launch(
        String exe, List<String> args, Map<String, String> environment) =>
    Process.start(exe, args, runInShell: false, environment: environment);

/// Stops the process [pid] if it is still an slskd (one SnyBy started before
/// it crashed), so the fixed ports are free again. True when one was killed.
typedef LeftoverKiller = Future<bool> Function(int pid);

/// Windows: `tasklist` says what [slskdPid] runs now; only an slskd is killed
/// (the PID may since belong to another program). Elsewhere slskd is not
/// run by SnyBy, so nothing is done.
Future<bool> killLeftoverSlskd(int slskdPid) async {
  if (!Platform.isWindows || slskdPid <= 0 || slskdPid == pid) return false;
  try {
    final r = await Process.run(
        'tasklist', ['/FI', 'PID eq $slskdPid', '/FO', 'CSV', '/NH'],
        runInShell: false);
    if (!isSlskdTasklistLine('${r.stdout}', slskdPid)) return false;
    await Process.run('taskkill', ['/PID', '$slskdPid', '/T', '/F'],
        runInShell: false);
    // Let Windows release its ports.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return true;
  } on Object catch (e) {
    _log.info('could not check leftover slskd $slskdPid: $e');
    return false;
  }
}

/// Whether `tasklist /FO CSV /NH` [output] shows [pid] running slskd.
bool isSlskdTasklistLine(String output, int pid) {
  for (final line in const LineSplitter().convert(output)) {
    final cells = [
      for (final m in RegExp(r'"([^"]*)"').allMatches(line)) m.group(1)!,
    ];
    if (cells.length >= 2 &&
        cells[1].trim() == '$pid' &&
        cells[0].trim().toLowerCase() == 'slskd.exe') {
      return true;
    }
  }
  return false;
}

/// Runs slskd with SnyBy's config and logs in, creating the account the
/// first time and picking a new name when the generated one is taken.
class SoulseekService {
  SoulseekService({
    required this.account,
    required this.slskd,
    required this.appDir,
    Launcher? launcher,
    this.webPort = 5030,
    this.listenPort = 2234,
    this.loginTimeout = const Duration(seconds: 30),
    this.pollEvery = const Duration(milliseconds: 500),
    SlskdClient Function(Uri base, String key)? clientFactory,
    LeftoverKiller? killLeftover,
  })  : _launcher = launcher ?? _launch,
        _clientFactory = clientFactory ?? SlskdClient.new,
        _killLeftover = killLeftover ?? killLeftoverSlskd;

  final SoulseekAccount account;
  final Future<String> Function() slskd;
  final Directory appDir;
  final int webPort;
  final int listenPort;
  final Duration loginTimeout;
  final Duration pollEvery;
  final Launcher _launcher;
  final SlskdClient Function(Uri, String) _clientFactory;
  final LeftoverKiller _killLeftover;
  bool _leftoverChecked = false;

  Process? _process;
  SlskdClient? _client;
  String _apiKey = '';

  /// slskd's last output lines, to say why it stopped.
  final _output = <String>[];
  String? _stoppedBecause;

  SlskdClient? get client => _client;
  String get downloadsDir => p.join(appDir.path, 'downloads');
  File get _configFile => File(p.join(appDir.path, 'slskd.yml'));

  /// The PID of the slskd this SnyBy started, so the next SnyBy can stop it
  /// if this one crashed and left it holding the ports.
  File get pidFile => File(p.join(appDir.path, 'slskd.pid'));

  /// Once per service: an slskd left by an earlier SnyBy is stopped.
  Future<void> _stopLeftover() async {
    if (_leftoverChecked) return;
    _leftoverChecked = true;
    try {
      if (!await pidFile.exists()) return;
      final pid = int.tryParse((await pidFile.readAsString()).trim());
      if (pid != null && await _killLeftover(pid)) {
        _log.info('stopped slskd $pid left by an earlier run');
      }
      await pidFile.delete();
    } on FileSystemException catch (e) {
      _log.info('slskd pid file: ${e.message}');
    }
  }

  Future<void> _writePid(int pid) async {
    try {
      await pidFile.writeAsString('$pid', flush: true);
    } on FileSystemException catch (e) {
      _log.info('slskd pid file: ${e.message}');
    }
  }

  Future<void> _deletePid() async {
    try {
      if (await pidFile.exists()) await pidFile.delete();
    } on FileSystemException {
      // Checked again at the next start.
    }
  }

  /// Rewritten on every launch, which also clears the password an older
  /// SnyBy wrote into it.
  Future<void> _writeConfig() async {
    await appDir.create(recursive: true);
    final tmp = File('${_configFile.path}.tmp');
    await tmp.writeAsString(
        slskdConfig(
          apiKey: _apiKey,
          downloads: downloadsDir,
          incomplete: p.join(appDir.path, 'incomplete'),
          listenPort: listenPort,
          webPort: webPort,
        ),
        flush: true);
    await tmp.rename(_configFile.path);
  }

  /// Starts slskd (if needed) and waits until it is logged in. A generated
  /// account whose name is taken is replaced, up to three times.
  Future<SoulseekCredentials> start() async {
    var creds = await account.ensure();
    if (_process == null) await _launchSlskd(creds);
    for (var attempt = 0;; attempt++) {
      if (await _waitLoggedIn()) {
        _log.info('logged in to Soulseek as ${creds.username}');
        return creds;
      }
      // slskd itself stopped (a bad config, a port in use…): a new name
      // would not help.
      if (_process == null) {
        throw SoulseekException(
            'slskd stopped: ${_stoppedBecause ?? 'no reason given'}');
      }
      if (creds.own || attempt >= 2) {
        throw SoulseekException(creds.own
            ? 'Soulseek refused this account'
            : 'could not create a Soulseek account');
      }
      _log.info('Soulseek name ${creds.username} refused, trying another');
      creds = await account.regenerate();
      // The account is in slskd's environment: a new one needs a restart.
      await _relaunch(creds);
    }
  }

  Future<void> _launchSlskd(SoulseekCredentials creds) async {
    _apiKey = newApiKey();
    await _writeConfig();
    await _stopLeftover();
    final exe = await slskd();
    final process = await _launcher(
        exe,
        [
          '--app-dir', appDir.path,
          '--config', _configFile.path,
          '--no-logo',
        ],
        slskdEnvironment(creds));
    _process = process;
    await _writePid(process.pid);
    _stoppedBecause = null;
    _output.clear();
    // Read (and keep the end of) what it prints: an undrained pipe can also
    // stall it once full.
    for (final stream in [process.stdout, process.stderr]) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(_keepLine, onError: (Object _) {});
    }
    _client?.close();
    _client = _clientFactory(Uri.parse('http://127.0.0.1:$webPort/'), _apiKey);
    unawaited(process.exitCode.then((code) async {
      if (!identical(_process, process)) {
        _log.info('slskd exited ($code)');
        return;
      }
      // Let the last lines arrive.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      _stoppedBecause = slskdStopReason(_output);
      _log.warning('slskd exited ($code) on its own: '
          '${_stoppedBecause ?? 'no output'}');
      if (identical(_process, process)) {
        _process = null;
        await _deletePid();
      }
    }));
  }

  void _keepLine(String line) {
    // Never keep anything that may hold a secret.
    if (RegExp(r'password|api.?key|token', caseSensitive: false)
        .hasMatch(line)) {
      return;
    }
    _output.add(line);
    if (_output.length > 40) _output.removeAt(0);
  }

  /// Stops slskd (waiting for it to let go of its ports) and starts it again
  /// with [creds].
  Future<void> _relaunch(SoulseekCredentials creds) async {
    final old = _process;
    _process = null;
    if (old != null) {
      old.kill();
      await old.exitCode
          .timeout(const Duration(seconds: 10), onTimeout: () => -1);
    }
    await _launchSlskd(creds);
  }

  Future<bool> _waitLoggedIn() async {
    final deadline = DateTime.now().add(loginTimeout);
    while (DateTime.now().isBefore(deadline) && _process != null) {
      try {
        final s = await _client!.server();
        if (s.loggedIn) return true;
      } on SlskdHttpException catch (e) {
        if (e.forbidden) {
          throw SoulseekException(
              "slskd refused SnyBy's API key (${e.status})");
        }
      } on SoulseekException {
        // still starting
      }
      await Future<void>.delayed(pollEvery);
    }
    return false;
  }

  /// "Use my own account": stored, then slskd restarts with it.
  Future<SoulseekCredentials> useOwnAccount(
      String username, String password) async {
    await account.useOwn(username, password);
    final c = (await account.current())!;
    if (_process != null) await _relaunch(c);
    return start();
  }

  Future<SlskdServerState?> status() async {
    try {
      return await _client?.server();
    } on SoulseekException {
      return null;
    }
  }

  Future<void> stop() async {
    final running = _process;
    running?.kill();
    _process = null;
    if (running != null) await _deletePid();
    _client?.close();
    _client = null;
  }
}
