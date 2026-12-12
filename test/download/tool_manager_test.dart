import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/download/tool_manager.dart';

/// Pretends every "zip" holds `pkg/bin/<the zip's text>`.
class FakeUnpacker implements Unpacker {
  @override
  Future<void> unzip(File archive, Directory into) async {
    final name = (await archive.readAsString()).trim();
    if (name == 'nothing') return;
    final f = File(p.join(into.path, 'pkg', 'bin', name));
    await f.create(recursive: true);
    await f.writeAsString('binary');
  }
}

String sha(String s) => sha256.convert(utf8.encode(s)).toString();

void main() {
  late Directory tmp;
  late HttpServer server;
  late IoFetcher fetcher;
  final files = <String, String>{};
  final hits = <String>[];

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}/$path');

  ToolManager manager(List<ToolSpec> specs, {DateTime Function()? now}) =>
      ToolManager(
        root: Directory(p.join(tmp.path, 'tools')),
        fetcher: fetcher,
        unpacker: FakeUnpacker(),
        specs: specs,
        githubBase: url('gh/'),
        githubApi: url('api/'),
        now: now,
      );

  ToolSpec pinned(String version, String body, {String? hash}) => ToolSpec(
        id: ToolId.deno,
        exeName: 'deno.exe',
        version: version,
        url: url('deno-$version.zip').toString(),
        sha256: hash ?? sha(body),
        zip: true,
      );

  const ytdlp = ToolSpec(
    id: ToolId.ytDlp,
    exeName: 'yt-dlp.exe',
    githubRepo: 'yt-dlp/yt-dlp',
    assetName: 'yt-dlp.exe',
    checksumsName: 'SHA2-256SUMS',
  );

  void release(String tag, String exe, {String? sums}) {
    files['api/repos/yt-dlp/yt-dlp/releases/latest'] =
        jsonEncode({'tag_name': tag});
    final base = 'gh/yt-dlp/yt-dlp/releases/download/$tag';
    files['$base/yt-dlp.exe'] = exe;
    files['$base/SHA2-256SUMS'] = sums ??
        '${sha('other')}  yt-dlp_linux\n${sha(exe)}  yt-dlp.exe\n';
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_tools_');
    files.clear();
    hits.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path.substring(1);
      hits.add(path);
      final body = files[path];
      if (body == null) {
        req.response.statusCode = 404;
      } else {
        req.response.write(body);
      }
      await req.response.close();
    });
    fetcher = IoFetcher();
  });
  tearDown(() async {
    fetcher.close();
    await server.close(force: true);
    await tmp.delete(recursive: true);
  });

  Future<List<String>> leftovers() async => [
        await for (final e in Directory(p.join(tmp.path, 'tools', 'deno'))
            .list())
          p.basename(e.path),
      ]..sort();

  test('a pinned tool: download, check, unpack, install, reuse', () async {
    files['deno-2.9.8.zip'] = 'deno.exe';
    final m = manager([pinned('2.9.8', 'deno.exe')]);
    expect((await m.status(ToolId.deno)).installed, isFalse);

    final path = await m.ensure(ToolId.deno);
    expect(p.basename(path), 'deno.exe');
    expect(File(path).existsSync(), isTrue);
    expect(path, contains(p.join('deno', '2.9.8', 'pkg', 'bin')));
    final s = await m.status(ToolId.deno);
    expect(s.version, '2.9.8');

    expect(await m.ensure(ToolId.deno), path);
    expect(hits, ['deno-2.9.8.zip']);
    expect(await leftovers(), ['2.9.8', 'current.json']);
  });

  test('two installs at once download once', () async {
    files['deno-2.9.8.zip'] = 'deno.exe';
    final m = manager([pinned('2.9.8', 'deno.exe')]);
    final ensured = m.ensure(ToolId.deno);
    final installed = m.install(ToolId.deno);
    expect(await ensured, (await installed).exePath);
    expect(hits, hasLength(1));
  });

  test('a bad checksum installs nothing and keeps the previous version',
      () async {
    files['deno-2.9.8.zip'] = 'deno.exe';
    await manager([pinned('2.9.8', 'deno.exe')]).ensure(ToolId.deno);

    files['deno-3.0.0.zip'] = 'deno.exe tampered';
    final m = manager([pinned('3.0.0', 'deno.exe')]);
    await expectLater(m.install(ToolId.deno), throwsA(isA<ToolException>()));
    expect((await m.status(ToolId.deno)).version, '2.9.8');
    expect(await leftovers(), ['2.9.8', 'current.json']);
  });

  test('an archive without the program keeps the previous version', () async {
    files['deno-2.9.8.zip'] = 'deno.exe';
    await manager([pinned('2.9.8', 'deno.exe')]).ensure(ToolId.deno);

    files['deno-3.0.0.zip'] = 'nothing';
    final m = manager([pinned('3.0.0', 'nothing')]);
    await expectLater(m.install(ToolId.deno), throwsA(isA<ToolException>()));
    expect((await m.status(ToolId.deno)).version, '2.9.8');
    expect(await leftovers(), ['2.9.8', 'current.json']);
  });

  test('a download error is a ToolException', () async {
    final m = manager([pinned('2.9.8', 'deno.exe')]); // not served: 404
    await expectLater(m.ensure(ToolId.deno), throwsA(isA<ToolException>()));
    expect((await m.status(ToolId.deno)).installed, isFalse);
  });

  test('a version that leaves the tool folder deletes nothing', () async {
    final keep = Directory(p.join(tmp.path, 'tools', 'keep'));
    await keep.create(recursive: true);
    for (final v in ['..', '.']) {
      files['deno-$v.zip'] = 'deno.exe';
      await expectLater(
          manager([pinned(v, 'deno.exe')]).install(ToolId.deno),
          throwsA(isA<ToolException>()),
          reason: v);
    }
    expect(keep.existsSync(), isTrue);
    expect(Directory(p.join(tmp.path, 'tools', 'deno')).existsSync(), isTrue);
  });

  test('a newer pinned version replaces the old one', () async {
    files['deno-2.9.8.zip'] = 'deno.exe';
    await manager([pinned('2.9.8', 'deno.exe')]).ensure(ToolId.deno);
    files['deno-3.0.0.zip'] = 'deno.exe';
    final s = await manager([pinned('3.0.0', 'deno.exe')]).install(ToolId.deno);
    expect(s.version, '3.0.0');
    expect(await leftovers(), ['3.0.0', 'current.json']);
  });

  group('yt-dlp (latest release, checked against SHA2-256SUMS)', () {
    test('installs the latest release', () async {
      release('2026.12.06', 'ytdlp v1');
      final m = manager([ytdlp]);
      final path = await m.ensure(ToolId.ytDlp);
      expect(File(path).readAsStringSync(), 'ytdlp v1');
      expect((await m.status(ToolId.ytDlp)).version, '2026.12.06');
    });

    test('update does nothing when already on the latest', () async {
      release('2026.12.06', 'ytdlp v1');
      final m = manager([ytdlp]);
      await m.ensure(ToolId.ytDlp);
      hits.clear();
      await m.update(ToolId.ytDlp);
      expect(hits, ['api/repos/yt-dlp/yt-dlp/releases/latest']);
    });

    test('update installs a newer release', () async {
      release('2026.12.06', 'ytdlp v1');
      final m = manager([ytdlp]);
      await m.ensure(ToolId.ytDlp);
      release('2027.01.10', 'ytdlp v2');
      final s = await m.update(ToolId.ytDlp);
      expect(s.version, '2027.01.10');
      expect(File(s.exePath!).readAsStringSync(), 'ytdlp v2');
    });

    test('a file that does not match SHA2-256SUMS is refused', () async {
      release('2026.12.06', 'ytdlp v1');
      final m = manager([ytdlp]);
      await m.ensure(ToolId.ytDlp);
      release('2027.01.10', 'ytdlp v2',
          sums: '${sha('something else')}  yt-dlp.exe\n');
      await expectLater(m.update(ToolId.ytDlp), throwsA(isA<ToolException>()));
      expect((await m.status(ToolId.ytDlp)).version, '2026.12.06');
    });

    test('a checksum file without the asset is refused', () async {
      release('2026.12.06', 'ytdlp v1', sums: '${sha('x')}  yt-dlp_macos\n');
      await expectLater(
          manager([ytdlp]).ensure(ToolId.ytDlp), throwsA(isA<ToolException>()));
    });

    test('a strange release tag is refused', () async {
      release('../../evil', 'ytdlp v1');
      await expectLater(
          manager([ytdlp]).ensure(ToolId.ytDlp), throwsA(isA<ToolException>()));
    });

    group('ensureFresh: at most one release check a day', () {
      const latest = 'api/repos/yt-dlp/yt-dlp/releases/latest';
      var clock = DateTime.utc(2026, 12, 12, 9);
      setUp(() => clock = DateTime.utc(2026, 12, 12, 9));

      test('installs, then does not ask GitHub again the same day', () async {
        release('2026.12.06', 'ytdlp v1');
        final m = manager([ytdlp], now: () => clock);
        final path = await m.ensureFresh(ToolId.ytDlp);
        expect(File(path).readAsStringSync(), 'ytdlp v1');
        hits.clear();
        clock = clock.add(const Duration(hours: 23));
        expect(await m.ensureFresh(ToolId.ytDlp), path);
        expect(hits, isEmpty);
      });

      test('a day later it updates to a newer release', () async {
        release('2026.12.06', 'ytdlp v1');
        final m = manager([ytdlp], now: () => clock);
        await m.ensureFresh(ToolId.ytDlp);
        release('2026.12.13', 'ytdlp v2');
        clock = clock.add(const Duration(days: 1));
        final path = await m.ensureFresh(ToolId.ytDlp);
        expect(File(path).readAsStringSync(), 'ytdlp v2');
        expect((await m.status(ToolId.ytDlp)).version, '2026.12.13');
        hits.clear();
        await m.ensureFresh(ToolId.ytDlp);
        expect(hits, isEmpty);
      });

      test('a tool installed by ensure counts as checked', () async {
        release('2026.12.06', 'ytdlp v1');
        final m = manager([ytdlp], now: () => clock);
        await m.ensure(ToolId.ytDlp);
        hits.clear();
        await m.ensureFresh(ToolId.ytDlp);
        expect(hits, isEmpty);
      });

      test('GitHub unreachable: keeps the installed one, retries a day later',
          () async {
        release('2026.12.06', 'ytdlp v1');
        final m = manager([ytdlp], now: () => clock);
        final path = await m.ensureFresh(ToolId.ytDlp);
        files.remove(latest);
        clock = clock.add(const Duration(days: 2));
        expect(await m.ensureFresh(ToolId.ytDlp), path);
        hits.clear();
        expect(await m.ensureFresh(ToolId.ytDlp), path);
        expect(hits, isEmpty);
      });

      test('nothing installed and GitHub unreachable is an error', () async {
        await expectLater(manager([ytdlp], now: () => clock)
            .ensureFresh(ToolId.ytDlp), throwsA(isA<ToolException>()));
      });

      test('two downloads at once check once', () async {
        release('2026.12.06', 'ytdlp v1');
        final m = manager([ytdlp], now: () => clock);
        await m.ensureFresh(ToolId.ytDlp);
        release('2026.12.13', 'ytdlp v2');
        clock = clock.add(const Duration(days: 1));
        hits.clear();
        final both = await Future.wait(
            [m.ensureFresh(ToolId.ytDlp), m.ensureFresh(ToolId.ytDlp)]);
        expect(both[0], both[1]);
        expect(hits.where((h) => h == latest), hasLength(1));
      });
    });

    test('only date tags are accepted', () async {
      for (final tag in ['..', '.', 'v1.0', 'latest', '2026.12.6',
          '2026.12.06..', '2026.12.06.x', '2026_12_06']) {
        release(tag, 'ytdlp v1');
        await expectLater(manager([ytdlp]).ensure(ToolId.ytDlp),
            throwsA(isA<ToolException>()),
            reason: tag);
      }
      release('2026.12.06.1', 'ytdlp v1');
      final m = manager([ytdlp]);
      await m.ensure(ToolId.ytDlp);
      expect((await m.status(ToolId.ytDlp)).version, '2026.12.06.1');
    });
  });

  test('the shipped Windows specs are pinned or checked', () {
    for (final s in kWindowsTools) {
      if (s.updatable) {
        expect(s.checksumsName, isNotNull, reason: s.id.name);
      } else {
        expect(s.sha256, matches(RegExp(r'^[0-9a-f]{64}$')), reason: s.id.name);
        expect(s.url, startsWith('https://'), reason: s.id.name);
      }
    }
  });
}
