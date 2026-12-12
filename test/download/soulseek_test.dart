import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/download/soulseek.dart';

class MemorySecrets implements SecretStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async =>
      value == null ? values.remove(key) : values[key] = value;
}

class FakeProcess implements Process {
  FakeProcess({this.output = const [], int? exitsWith}) {
    if (exitsWith != null) {
      Timer(const Duration(milliseconds: 10), () => _exit.complete(exitsWith));
    }
  }

  /// What it prints on stdout.
  final List<String> output;
  final _exit = Completer<int>();
  bool killed = false;
  @override
  int get pid => 4242;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!_exit.isCompleted) _exit.complete(0);
    return true;
  }

  @override
  IOSink get stdin => throw UnimplementedError();
  @override
  Stream<List<int>> get stdout =>
      Stream.fromIterable([for (final l in output) utf8.encode('$l\n')]);
  @override
  Stream<List<int>> get stderr => const Stream.empty();
}

/// A fake slskd: logs in unless the name it was started with is in [taken];
/// answers searches and transfers; checks the API key on every call.
class FakeSlskd {
  FakeSlskd(this.configFile);
  final File configFile;
  late HttpServer server;
  final taken = <String>{};
  final calls = <String>[];
  final enqueued = <Map<String, dynamic>>[];
  String? keyFromConfig;

  /// The Soulseek name from the environment slskd was started with.
  String? username;

  /// Answers 403 to everything, as slskd does to a key without the role.
  bool forbidAll = false;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      calls.add('${req.method} $path');
      final key = RegExp(r'key: "([^"]*)"')
          .firstMatch(configFile.readAsStringSync())
          ?.group(1);
      if (req.headers.value('X-API-Key') != key) {
        req.response.statusCode = 401;
        await req.response.close();
        return;
      }
      // Like slskd 0.26.2: `server` is for administrators only, even for a
      // read-write key; `application` carries the same state.
      if (forbidAll || path == '/api/v0/server') {
        req.response.statusCode = 403;
        await req.response.close();
        return;
      }
      final body = await utf8.decoder.bind(req).join();
      Object? out;
      if (path == '/api/v0/application') {
        final name = username;
        final ok = name != null && !taken.contains(name);
        out = {
          'version': {'current': '0.26.2.0'},
          'server': {
            'address': 'vps.slsknet.org',
            'isConnected': ok,
            'isLoggedIn': ok,
            'state': ok ? 'Connected, LoggedIn' : 'Disconnected',
          },
        };
      } else if (path == '/api/v0/searches' && req.method == 'POST') {
        out = jsonDecode(body);
      } else if (path.endsWith('/responses')) {
        out = [
          {
            'username': 'alice',
            'hasFreeUploadSlot': true,
            'uploadSpeed': 1200000,
            'queueLength': 0,
            'files': [
              {
                'filename': r'Music\Daft Punk\RAM\08 Get Lucky.flac',
                'size': 50000000,
                'bitDepth': 16,
                'sampleRate': 44100,
                'length': 369,
              },
            ],
          },
        ];
      } else if (path.startsWith('/api/v0/searches/')) {
        out = {'isComplete': true};
      } else if (path.startsWith('/api/v0/transfers/downloads/') &&
          req.method == 'POST') {
        enqueued.addAll((jsonDecode(body) as List<dynamic>)
            .cast<Map<String, dynamic>>());
        req.response.statusCode = 201;
      } else if (path.startsWith('/api/v0/transfers/downloads/') &&
          req.method == 'GET') {
        out = {
          'username': 'alice',
          'directories': [
            {
              'directory': r'Music\Daft Punk\RAM',
              'files': [
                {
                  'id': 't-1',
                  'filename': r'Music\Daft Punk\RAM\08 Get Lucky.flac',
                  'state': 'InProgress',
                  'size': 50000000,
                  'bytesTransferred': 25000000,
                  'percentComplete': 50.0,
                },
              ],
            },
          ],
        };
      } else if (req.method == 'DELETE') {
        req.response.statusCode = 204;
      } else {
        req.response.statusCode = 404;
      }
      if (out != null) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(out));
      }
      await req.response.close();
    });
  }
}

void main() {
  late Directory tmp;
  late MemorySecrets secrets;
  late FakeSlskd fake;
  late List<List<String>> launches;
  late List<Map<String, String>> envs;
  late FakeProcess process;
  final logs = <String>[];
  late StreamSubscription<LogRecord> logSub;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_slsk_');
    secrets = MemorySecrets();
    fake = FakeSlskd(File(p.join(tmp.path, 'slskd', 'slskd.yml')));
    await fake.start();
    launches = [];
    envs = [];
    process = FakeProcess();
    logs.clear();
    Logger.root.level = Level.ALL;
    logSub = Logger.root.onRecord.listen((r) => logs.add('${r.message} ${r.error}'));
  });
  tearDown(() async {
    await logSub.cancel();
    await fake.server.close(force: true);
    await tmp.delete(recursive: true);
  });

  SoulseekService service() => SoulseekService(
        account: SoulseekAccount(secrets, random: Random(7)),
        slskd: () async => '/tools/slskd.exe',
        appDir: Directory(p.join(tmp.path, 'slskd')),
        launcher: (exe, args, env) async {
          launches.add([exe, ...args]);
          envs.add(env);
          fake.username = env['SLSKD_SLSK_USERNAME'];
          return process = FakeProcess();
        },
        loginTimeout: const Duration(milliseconds: 300),
        pollEvery: const Duration(milliseconds: 20),
        clientFactory: (_, key) => SlskdClient(
            Uri.parse('http://127.0.0.1:${fake.server.port}/'), key),
      );

  test('first use: a random account is created and slskd logs in', () async {
    final s = service();
    final creds = await s.start();
    expect(creds.username, matches(RegExp(r'^snyby-[a-z0-9]{6}$')));
    expect(creds.password.length, 24);
    expect(creds.own, isFalse);
    expect(await secrets.read('soulseek_username'), creds.username);
    expect(launches.single.first, '/tools/slskd.exe');
    expect(launches.single, containsAllInOrder(['--config', fake.configFile.path]));
    expect((await s.status())!.loggedIn, isTrue);

    // A second start reuses the account and the running process.
    expect((await s.start()).username, creds.username);
    expect(launches, hasLength(1));
    await s.stop();
    expect(process.killed, isTrue);
  });

  test('an slskd left by a crashed run is stopped before starting', () async {
    final killed = <int>[];
    final s = SoulseekService(
      account: SoulseekAccount(secrets, random: Random(7)),
      slskd: () async => '/tools/slskd.exe',
      appDir: Directory(p.join(tmp.path, 'slskd')),
      launcher: (exe, args, env) async {
        launches.add([exe, ...args]);
        fake.username = env['SLSKD_SLSK_USERNAME'];
        return process = FakeProcess();
      },
      loginTimeout: const Duration(milliseconds: 300),
      pollEvery: const Duration(milliseconds: 20),
      clientFactory: (_, key) => SlskdClient(
          Uri.parse('http://127.0.0.1:${fake.server.port}/'), key),
      killLeftover: (pid) async {
        killed.add(pid);
        return true;
      },
    );
    await s.pidFile.parent.create(recursive: true);
    await s.pidFile.writeAsString('9876');

    await s.start();
    expect(killed, [9876]);
    // The new slskd's PID is kept for the next run.
    expect(s.pidFile.readAsStringSync(), '4242');

    await s.stop();
    expect(s.pidFile.existsSync(), isFalse);
    expect(killed, [9876]);
  });

  test('no PID file: nothing is killed', () async {
    final killed = <int>[];
    final s = SoulseekService(
      account: SoulseekAccount(secrets, random: Random(7)),
      slskd: () async => '/tools/slskd.exe',
      appDir: Directory(p.join(tmp.path, 'slskd')),
      launcher: (exe, args, env) async {
        fake.username = env['SLSKD_SLSK_USERNAME'];
        return process = FakeProcess();
      },
      loginTimeout: const Duration(milliseconds: 300),
      pollEvery: const Duration(milliseconds: 20),
      clientFactory: (_, key) => SlskdClient(
          Uri.parse('http://127.0.0.1:${fake.server.port}/'), key),
      killLeftover: (pid) async {
        killed.add(pid);
        return true;
      },
    );
    await s.start();
    expect(killed, isEmpty);
    await s.stop();
  });

  test('tasklist output: only slskd with that PID matches', () {
    const out = '"slskd.exe","9876","Console","1","120,000 K"\r\n';
    expect(isSlskdTasklistLine(out, 9876), isTrue);
    expect(isSlskdTasklistLine(out, 987), isFalse);
    expect(
        isSlskdTasklistLine(
            '"notepad.exe","9876","Console","1","10,000 K"', 9876),
        isFalse);
    expect(
        isSlskdTasklistLine(
            'INFO: No tasks are running which match the specified criteria.',
            9876),
        isFalse);
  });

  test('the config shares nothing and keeps the API on localhost', () async {
    await service().start();
    final yml = fake.configFile.readAsStringSync();
    expect(yml, contains('shares:\n  directories: []'));
    // slskd 0.26 refuses 0; with nothing shared, nothing uploads anyway.
    expect(yml, contains('slots: 1'));
    expect(yml, contains('ip_address: 127.0.0.1'));
    expect(yml, contains('cidr: 127.0.0.1/32,::1/128'));
    expect(yml, contains('listen_port: 2234'));
    expect(yml, contains('remote_configuration: false'));
  });

  test('slskd stopping on its own is reported, not taken for a refused name',
      () async {
    final s = SoulseekService(
      account: SoulseekAccount(secrets, random: Random(7)),
      slskd: () async => '/tools/slskd.exe',
      appDir: Directory(p.join(tmp.path, 'slskd')),
      launcher: (exe, args, env) async {
        launches.add([exe, ...args]);
        return FakeProcess(exitsWith: 0, output: [
          'Invalid configuration:',
          '  Transfers:',
          '    Upload:',
          '      The field Slots must be between 1 and 2147483647.',
          'secret password: hunter2',
        ]);
      },
      loginTimeout: const Duration(seconds: 5),
      pollEvery: const Duration(milliseconds: 20),
      clientFactory: (_, key) => SlskdClient(
          Uri.parse('http://127.0.0.1:${fake.server.port}/'), key),
    );
    final name = (await SoulseekAccount(secrets).ensure()).username;
    await expectLater(
        s.start(),
        throwsA(isA<SoulseekException>().having((e) => e.message, 'message',
            allOf(contains('The field Slots must be between 1'),
                isNot(contains('hunter2'))))));
    // Once, with the same account: no new names tried.
    expect(launches, hasLength(1));
    expect((await SoulseekAccount(secrets).current())!.username, name);
    expect(logs.join(' '), isNot(contains('hunter2')));
  });

  test('slskdStopReason picks the error lines', () {
    expect(slskdStopReason([]), isNull);
    expect(slskdStopReason(['[10:00 INF] Starting', '[10:00 FTL] Port 5030 in use']),
        '[10:00 FTL] Port 5030 in use');
    expect(slskdStopReason(['just one line']), 'just one line');
  });

  test('the password goes in the environment, never in the config file',
      () async {
    // A config file from an older SnyBy, password included.
    await fake.configFile.parent.create(recursive: true);
    fake.configFile.writeAsStringSync(
        'soulseek:\n  username: "old"\n  password: "old secret"\n');
    final creds = await service().start();
    final yml = fake.configFile.readAsStringSync();
    expect(yml, isNot(contains(creds.password)));
    expect(yml, isNot(contains('old secret')));
    expect(yml, isNot(contains('password: "old')));
    expect(yml, isNot(contains(creds.username)));
    expect(envs.single['SLSKD_SLSK_USERNAME'], creds.username);
    expect(envs.single['SLSKD_SLSK_PASSWORD'], creds.password);
  });

  test('a taken name is replaced by a new one', () async {
    final first =
        await SoulseekAccount(secrets, random: Random(1)).ensure();
    fake.taken.add(first.username);
    final creds = await service().start();
    expect(creds.username, isNot(first.username));
    expect(await secrets.read('soulseek_username'), creds.username);
    // slskd was restarted with the new account.
    expect(launches, hasLength(2));
    expect(envs.last['SLSKD_SLSK_USERNAME'], creds.username);
  });

  test('slskd refusing the API key is reported, not taken for a refused name',
      () async {
    fake.forbidAll = true;
    final name = (await SoulseekAccount(secrets).ensure()).username;
    await expectLater(
        service().start(),
        throwsA(isA<SoulseekException>()
            .having((e) => e.message, 'message', contains('API key (403)'))));
    expect(launches, hasLength(1));
    expect((await SoulseekAccount(secrets).current())!.username, name);
    expect(logs.join(' '), isNot(contains('trying another')));
  });

  test('"use my own account" is never replaced', () async {
    await SoulseekAccount(secrets).useOwn('martin', 'secret pw');
    fake.taken.add('martin');
    await expectLater(service().start(), throwsA(isA<SoulseekException>()));
    expect(await secrets.read('soulseek_username'), 'martin');
  });

  test('search, enqueue, follow, cancel', () async {
    final s = service();
    await s.start();
    final c = s.client!;
    await c.startSearch('s-1', 'Daft Punk Get Lucky');
    expect(await c.searchComplete('s-1'), isTrue);
    final responses = await c.searchResponses('s-1');
    final f = responses.single.files.single;
    expect(f.name, '08 Get Lucky.flac');
    expect(f.extension, 'flac');
    expect(f.bitDepth, 16);
    expect(f.lengthSeconds, 369);
    expect(responses.single.hasFreeUploadSlot, isTrue);

    await c.enqueue('alice', f);
    expect(fake.enqueued.single['filename'], f.filename);
    final t = (await c.transfers('alice')).single;
    expect(t.percent, 50);
    expect(t.succeeded, isFalse);
    await c.cancel('alice', t.id);
    expect(fake.calls.last, 'DELETE /api/v0/transfers/downloads/alice/t-1');
  });

  test('a wrong API key is refused', () async {
    final c = SlskdClient(
        Uri.parse('http://127.0.0.1:${fake.server.port}/'), 'wrong');
    await service().start();
    await expectLater(c.server(), throwsA(isA<SoulseekException>()));
    c.close();
  });

  test('logs never contain the password or the API key', () async {
    final s = service();
    final creds = await s.start();
    final key = RegExp(r'key: "([^"]*)"')
        .firstMatch(fake.configFile.readAsStringSync())!
        .group(1)!;
    final all = logs.join('\n');
    expect(all, isNot(contains(creds.password)));
    expect(all, isNot(contains(key)));
    expect(creds.toString(), isNot(contains(creds.password)));
  });
}
