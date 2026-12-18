import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/updates.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/fetcher.dart';

const _setupBytes = [1, 2, 3, 4, 5];
final _setupSha = sha256.convert(_setupBytes).toString();

Map<String, Object> release(String tag,
        {bool prerelease = false, bool draft = false}) =>
    {
      'tag_name': tag,
      'prerelease': prerelease,
      'draft': draft,
      'html_url': 'https://github.com/martin-t-t/snyby/releases/tag/$tag',
      'assets': [
        {
          'name': 'SnyBy-windows.zip',
          'browser_download_url':
              'https://github.com/martin-t-t/snyby/releases/download/$tag/SnyBy-windows.zip',
        },
        {
          'name': 'SnyBy-setup-0.5.1.exe',
          'browser_download_url':
              'https://github.com/martin-t-t/snyby/releases/download/$tag/SnyBy-setup-0.5.1.exe',
        },
        {
          'name': 'SnyBy-0.5.1-android.apk',
          'browser_download_url':
              'https://github.com/martin-t-t/snyby/releases/download/$tag/SnyBy-0.5.1-android.apk',
        },
        {
          'name': 'SHA256SUMS.txt',
          'browser_download_url':
              'https://github.com/martin-t-t/snyby/releases/download/$tag/SHA256SUMS.txt',
        },
      ],
    };

/// GitHub as the update check sees it.
class FakeGitHub implements Fetcher {
  FakeGitHub(this.latest)
      : sums = '$_setupSha  SnyBy-setup-0.5.1.exe\n${'a' * 64}  SnyBy.ipa\n'
            '$_setupSha  SnyBy-0.5.1-android.apk\n';
  Map<String, Object> latest;
  String sums;
  bool offline = false;

  /// Sent instead of [latest] when set: an odd answer.
  String? body;
  final requests = <Uri>[];

  /// The size cap asked for each request (null: none).
  final caps = <String, int?>{};

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async {
    requests.add(uri);
    caps[uri.pathSegments.last] = maxBytes;
    if (offline) throw FetchException('network error');
    if (uri.path.endsWith('SHA256SUMS.txt')) return sums;
    return body ?? jsonEncode(latest);
  }

  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress, int? maxBytes}) async {
    requests.add(uri);
    caps[uri.pathSegments.last] = maxBytes;
    await into.writeAsBytes(_setupBytes);
    onProgress?.call(5, 5);
    return _setupSha;
  }
}

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late Directory tmp;
  late FakeGitHub github;
  late DateTime now;
  late List<(String, List<String>)> launched;
  late int quits;

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    tmp = await Directory.systemTemp.createTemp('upd');
    github = FakeGitHub(release('v0.5.1'));
    now = DateTime(2026, 12, 9, 9);
    launched = [];
    quits = 0;
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  UpdateService service(
          {bool installed = true,
          String current = '0.5.0+6',
          Directory? tempRoot,
          Launcher? launch}) =>
      UpdateService(
        repo: repo,
        fetcher: github,
        tempRoot: tempRoot ?? tmp,
        installed: installed,
        current: current,
        now: () => now,
        launch: launch ?? (exe, args) async => launched.add((exe, args)),
        quit: () async => quits++,
      );

  test('versions: semver plus build number; pre-releases are not versions',
      () {
    AppVersion v(String s) => AppVersion.tryParse(s)!;
    expect(v('v0.5.1') > v('0.5.0+9'), isTrue);
    expect(v('0.5.0+7') > v('0.5.0+6'), isTrue);
    expect(v('1.0.0') > v('0.99.99'), isTrue);
    expect(v('0.10.0') > v('0.9.0'), isTrue);
    expect(v('0.5.0') == v('v0.5.0'), isTrue);
    expect(AppVersion.tryParse('0.5.1-beta'), isNull);
    expect(AppVersion.tryParse('latest'), isNull);
  });

  test('a newer release is found, with its installer and checksums', () async {
    final u = (await service().check())!;
    expect(u.version.toString(), '0.5.1');
    expect(u.installable, isTrue);
    expect(u.setupName, 'SnyBy-setup-0.5.1.exe');
    expect(u.pageUrl.path, '/martin-t-t/snyby/releases/tag/v0.5.1');
    expect(github.requests.single.toString(),
        'https://api.github.com/repos/martin-t-t/snyby/releases/latest');
  });

  test('same, older, pre-release and draft: nothing to install', () async {
    for (final r in [
      release('v0.5.0'),
      release('v0.4.9'),
      release('v0.6.0', prerelease: true),
      release('v0.6.0', draft: true),
      release('v0.6.0-rc1'),
    ]) {
      github.latest = r;
      expect(await service().check(), isNull, reason: '${r['tag_name']}');
    }
  });

  test('at most one start-up check a day, and the switch is respected',
      () async {
    final s = service();
    expect(await s.autoCheck(), isTrue);
    expect(await s.checkIfDue(), isNotNull);
    now = now.add(const Duration(hours: 23));
    expect(await service().checkIfDue(), isNull);
    expect(github.requests, hasLength(1));
    now = now.add(const Duration(hours: 2));
    expect(await service().checkIfDue(), isNotNull);
    expect(github.requests, hasLength(2));

    await s.setAutoCheck(false);
    now = now.add(const Duration(days: 3));
    expect(await service().checkIfDue(), isNull);
    expect(github.requests, hasLength(2));
  });

  test('"Check now" twice within a minute asks GitHub once', () async {
    final s = service();
    await s.check();
    now = now.add(const Duration(seconds: 20));
    expect(await s.check(), isNotNull);
    expect(github.requests, hasLength(1));
    now = now.add(const Duration(minutes: 1));
    await s.check();
    expect(github.requests, hasLength(2));
  });

  test('offline: a clear error; at start, silently nothing', () async {
    github.offline = true;
    await expectLater(service().check(), throwsA(isA<UpdateException>()));
    now = now.add(const Duration(days: 2));
    expect(await service().checkIfDue(), isNull);
  });

  test('a failed check is not "up to date" and does not use up the day',
      () async {
    github.offline = true;
    final s = service();
    await expectLater(s.check(), throwsA(isA<UpdateException>()));
    // Again within the minute: the same error, GitHub asked once.
    now = now.add(const Duration(seconds: 20));
    await expectLater(s.check(), throwsA(isA<UpdateException>()));
    expect(github.requests, hasLength(1));
    // The start-up check failed: the next start tries again.
    github.offline = false;
    expect(await service().checkIfDue(), isNotNull);
    // And after a minute, "Check now" asks again.
    now = now.add(const Duration(minutes: 1));
    expect(await s.check(), isNotNull);
    expect(github.requests, hasLength(3));
  });

  test('an odd answer from GitHub is an error, not a crash', () async {
    for (final body in [
      '[1, 2]',
      '"latest"',
      '{"tag_name": 5}',
      '{"tag_name": "v0.5.1", "assets": "none"}',
      '{"tag_name": "v0.5.1", "assets": [1]}',
      '{"tag_name": "v0.5.1", "assets": [{"name": 3}]}',
      '{"tag_name": "v0.5.1", "html_url": 7}',
      'not json',
    ]) {
      github.body = body;
      await expectLater(service().check(), throwsA(isA<UpdateException>()),
          reason: body);
    }
  });

  test('only SnyBy pages on GitHub are opened', () async {
    final fallback = UpdateService.releasesPage.toString();
    String page(String s) => UpdateService.releasePage(Uri.parse(s)).toString();
    const good = 'https://github.com/martin-t-t/snyby/releases/tag/v0.5.1';
    expect(page(good), good);
    for (final bad in [
      'http://github.com/martin-t-t/snyby/releases/tag/v0.5.1',
      'https://example.com/martin-t-t/snyby/releases',
      'https://github.com.evil.com/martin-t-t/snyby/releases',
      'https://user@github.com/martin-t-t/snyby/releases',
      'https://github.com:8443/martin-t-t/snyby/releases',
      'https://github.com/someone/snyby/releases',
      'https://github.com/martin-t-t/snyby/../../evil',
      'https://github.com/martin-t-t/snyby/releases?x=1',
      'file:///C:/Windows/System32/calc.exe',
      'calc.exe',
    ]) {
      expect(page(bad), fallback, reason: bad);
    }
    expect(UpdateService.releasePage(null).toString(), fallback);

    final r = release('v0.5.1')..['html_url'] = 'file:///C:/x.exe';
    github.latest = r;
    expect((await service().check())!.pageUrl.toString(), fallback);
  });

  group('Android (0.9)', () {
    late List<String> handed;

    UpdateService android({PackageInstaller? installer}) => UpdateService(
          repo: repo,
          fetcher: github,
          tempRoot: tmp,
          installed: true,
          current: '0.5.0+6',
          now: () => now,
          launch: (exe, args) async => launched.add((exe, args)),
          quit: () async => quits++,
          package: UpdatePackage.androidApk,
          installPackage: installer ?? (path) async => handed.add(path),
        );

    setUp(() => handed = []);

    test('the APK is the update, not the Windows setup', () async {
      final u = (await android().check())!;
      expect(u.setupName, 'SnyBy-0.5.1-android.apk');
      expect(u.installable, isTrue);
      final w = (await service().check())!;
      expect(w.setupName, 'SnyBy-setup-0.5.1.exe');
    });

    test('install: checked, handed to Android, nothing quits or launches',
        () async {
      final s = android();
      final u = (await s.check())!;
      await s.install(u);
      expect(handed.single, endsWith('SnyBy-0.5.1-android.apk'));
      expect(File(handed.single).readAsBytesSync(), _setupBytes);
      expect(launched, isEmpty);
      expect(quits, 0);
    });

    test('a wrong checksum is refused before Android sees it', () async {
      github.sums = '${'b' * 64}  SnyBy-0.5.1-android.apk\n';
      final s = android();
      final u = (await s.check())!;
      await expectLater(s.install(u), throwsA(isA<UpdateException>()));
      expect(handed, isEmpty);
    });

    test('Android asking for the permission first: an error, nothing left',
        () async {
      final s = android(
          installer: (_) async =>
              throw const UpdateException('Allow SnyBy to install apps'));
      final u = (await s.check())!;
      await expectLater(s.install(u), throwsA(isA<UpdateException>()));
      expect(tmp.listSync(), isEmpty);
    });

    test('a release without an APK: nothing to install here', () async {
      github.latest = release('v0.5.1')
        ..['assets'] = [
          for (final a in release('v0.5.1')['assets']! as List)
            if (!(a as Map)['name'].toString().endsWith('.apk')) a,
        ];
      final u = (await android().check())!;
      expect(u.installable, isFalse);
    });
  });

  test('install: checked against SHA256SUMS, started silently, then quits',
      () async {
    final s = service();
    final u = (await s.check())!;
    final progress = <int>[];
    await s.install(u, onProgress: (r, _) => progress.add(r));
    expect(progress, [5]);
    final (exe, args) = launched.single;
    expect(exe, endsWith('SnyBy-setup-0.5.1.exe'));
    expect(File(exe).readAsBytesSync(), _setupBytes);
    expect(args.take(4),
        ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/RESTART=1']);
    expect(args, contains('/WAITPID=$pid'));
    expect(args.last, startsWith('/LOG='));
    expect(args.last, endsWith('setup.log'));
    expect(quits, 1);
  });

  test('every download is capped: answer, sums and installer', () async {
    final s = service();
    final u = (await s.check())!;
    await s.install(u);
    expect(github.caps, {
      'latest': UpdateService.maxApiBytes,
      'SHA256SUMS.txt': UpdateService.maxSumsBytes,
      'SnyBy-setup-0.5.1.exe': UpdateService.maxSetupBytes,
    });
    expect(UpdateService.maxSumsBytes, lessThanOrEqualTo(1024 * 1024));
    expect(UpdateService.maxSetupBytes, lessThanOrEqualTo(300 * 1024 * 1024));
  });

  test('a wrong or missing checksum deletes the download and says so',
      () async {
    for (final sums in [
      '${'0' * 64}  SnyBy-setup-0.5.1.exe\n',
      '${'0' * 64}  SnyBy.ipa\n',
    ]) {
      github.sums = sums;
      final s = service();
      final u = (await s.check())!;
      await expectLater(s.install(u), throwsA(isA<UpdateException>()));
      expect(tmp.listSync(), isEmpty, reason: sums);
      expect(launched, isEmpty);
      expect(quits, 0);
    }
  });

  test('an installer that cannot start: an error, nothing left behind',
      () async {
    final s = service(
        launch: (exe, args) async =>
            throw const ProcessException('setup.exe', [], 'quarantined', 5));
    final u = (await s.check())!;
    await expectLater(
        s.install(u),
        throwsA(isA<UpdateException>().having(
            (e) => e.message, 'message', contains('could not start'))));
    expect(tmp.listSync(), isEmpty);
    expect(quits, 0);
  });

  test('no temp folder: an error, not a crash', () async {
    final s = service(
        tempRoot: Directory('${tmp.path}${Platform.pathSeparator}missing'));
    final u = (await s.check())!;
    await expectLater(s.install(u), throwsA(isA<UpdateException>()));
    expect(launched, isEmpty);
    expect(quits, 0);
  });

  test('the downloads of earlier updates are deleted after a few minutes',
      () async {
    final old = Directory('${tmp.path}${Platform.pathSeparator}snyby_update_1')
      ..createSync();
    final other = Directory('${tmp.path}${Platform.pathSeparator}other_1')
      ..createSync();
    await service().setAutoCheck(false);
    now = DateTime.now();
    await service().checkIfDue();
    expect(old.existsSync(), isTrue, reason: 'an update may be running');
    now = DateTime.now().add(const Duration(days: 2));
    await service().checkIfDue();
    expect(old.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });

  test('one update at a time: a second install waits for the first',
      () async {
    final s = service();
    final u = (await s.check())!;
    final first = s.install(u);
    final second = s.install(u);
    expect(s.installing, isTrue);
    await Future.wait([first, second]);
    expect(launched, hasLength(1));
    expect(quits, 1);
    expect(s.installing, isFalse);
  });

  test('the portable zip does not install: it downloads', () async {
    final s = service(installed: false);
    final u = (await s.check())!;
    await expectLater(s.install(u), throwsA(isA<UpdateException>()));
    expect(launched, isEmpty);
    expect(tmp.listSync(), isEmpty);
  });

  test('only GitHub HTTPS downloads are trusted', () async {
    final r = release('v0.5.1');
    (r['assets']! as List<Map<String, String>>)[1]['browser_download_url'] =
        'http://example.com/SnyBy-setup-0.5.1.exe';
    github.latest = r;
    final u = (await service().check())!;
    expect(u.installable, isFalse);
  });

  test('sha256sum lines, with or without a star', () {
    expect(
        UpdateService.expectedHash(
            '${'A' * 64} *SnyBy-setup-1.exe\n', 'SnyBy-setup-1.exe'),
        'a' * 64);
    expect(UpdateService.expectedHash('junk\n', 'x'), isNull);
  });

  test('the real request carries no token, only a User-Agent', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    HttpHeaders? headers;
    server.listen((r) {
      headers = r.headers;
      r.response.write(jsonEncode(release('v0.5.1')));
      r.response.close();
    });
    final s = UpdateService(
        repo: repo,
        fetcher: IoFetcher(),
        tempRoot: tmp,
        installed: true,
        current: '0.5.0',
        api: Uri.parse(
            'http://127.0.0.1:${server.port}/repos/x/releases/latest'),
        quit: () async {});
    expect(await s.check(), isNotNull);
    expect(headers!.value(HttpHeaders.authorizationHeader), isNull);
    expect(headers!.value(HttpHeaders.cookieHeader), isNull);
    expect(headers!.value(HttpHeaders.userAgentHeader), 'SnyBy');
  });
}
