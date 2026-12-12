import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'fetcher.dart';
import 'process_runner.dart';

final _log = Logger('tools');

/// The external programs SnyBy downloads on the PC (plan Task 3).
enum ToolId { ytDlp, deno, ffmpeg, slskd, aria2 }

class ToolException implements Exception {
  ToolException(this.message);
  final String message;
  @override
  String toString() => 'ToolException: $message';
}

/// Where a tool comes from and how to check it.
class ToolSpec {
  const ToolSpec({
    required this.id,
    required this.exeName,
    this.version,
    this.url,
    this.sha256,
    this.zip = false,
    this.githubRepo,
    this.assetName,
    this.checksumsName,
  });

  final ToolId id;

  /// File name of the program, found anywhere in the unpacked download.
  final String exeName;

  // --- pinned: one version, one SHA-256 ---
  final String? version;
  final String? url;
  final String? sha256;
  final bool zip;

  // --- updatable: the latest GitHub release, checked against its own
  // checksum file (yt-dlp's SHA2-256SUMS) ---
  final String? githubRepo;
  final String? assetName;
  final String? checksumsName;

  bool get updatable => githubRepo != null;
}

/// Tools for Windows. Pinned hashes are GitHub's asset digests, 2026-12-08.
const kWindowsTools = [
  ToolSpec(
    id: ToolId.ytDlp,
    exeName: 'yt-dlp.exe',
    githubRepo: 'yt-dlp/yt-dlp',
    assetName: 'yt-dlp.exe',
    checksumsName: 'SHA2-256SUMS',
  ),
  ToolSpec(
    id: ToolId.deno,
    exeName: 'deno.exe',
    version: '2.9.8',
    url: 'https://github.com/denoland/deno/releases/download/v2.9.8/'
        'deno-x86_64-pc-windows-msvc.zip',
    sha256: 'cba84b26e0df5ae7f74fc66b86a95b866872a86292ebd84fa1e959927edd93bf',
    zip: true,
  ),
  ToolSpec(
    id: ToolId.ffmpeg,
    exeName: 'ffmpeg.exe',
    version: '9.1',
    url: 'https://github.com/GyanD/codexffmpeg/releases/download/9.1/'
        'ffmpeg-9.1-essentials_build.zip',
    sha256: 'b9bbbb3acece000cbeec994f856649354e52c773807841e78908374b24d658fd',
    zip: true,
  ),
  ToolSpec(
    id: ToolId.slskd,
    exeName: 'slskd.exe',
    version: '0.26.2',
    url: 'https://github.com/slskd/slskd/releases/download/0.26.2/'
        'slskd-0.26.2-win-x64.zip',
    sha256: 'ffe186ecbedce15bf19b6a690c6213c669f34acc793ef53aa92390a5cd9c48f0',
    zip: true,
  ),
  // Anime torrents (0.7.1, E2). GitHub lists no digest for this asset:
  // the SHA-256 was taken from the official zip (2 475 379 bytes),
  // 2026-12-11.
  ToolSpec(
    id: ToolId.aria2,
    exeName: 'aria2c.exe',
    version: '1.37.0',
    url: 'https://github.com/aria2/aria2/releases/download/release-1.37.0/'
        'aria2-1.37.0-win-64bit-build1.zip',
    sha256: '67d015301eef0b612191212d564c5bb0a14b5b9c4796b76454276a4d28d9b288',
    zip: true,
  ),
];

class ToolStatus {
  const ToolStatus(this.id, {this.version, this.exePath});
  final ToolId id;
  final String? version;

  /// Absolute path of the installed program, or null when not installed.
  final String? exePath;
  bool get installed => exePath != null;
}

/// Unpacks a zip archive into a directory.
abstract interface class Unpacker {
  Future<void> unzip(File archive, Directory into);
}

/// Uses the system's own tools: `tar` ships with Windows 10+ and reads zip.
class SystemUnpacker implements Unpacker {
  const SystemUnpacker(this.runner);
  final ProcessRunner runner;

  @override
  Future<void> unzip(File archive, Directory into) async {
    final r = Platform.isWindows
        ? await runner.run(
            p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows',
                'System32', 'tar.exe'),
            ['-xf', archive.path, '-C', into.path],
            timeout: const Duration(minutes: 5))
        : await runner.run('unzip', ['-q', '-o', archive.path, '-d', into.path],
            timeout: const Duration(minutes: 5));
    if (!r.ok) throw ToolException('could not unpack ${p.basename(archive.path)}');
  }
}

/// Downloads, checks and installs the external programs.
///
/// Layout under [root]: `<tool>/<version>/…` plus `<tool>/current.json`
/// (`{version, exe}`, exe relative to the version directory). An install
/// goes download → SHA-256 check → unpack into a staging directory → rename
/// into place → rewrite `current.json` (write + rename). Any failure leaves
/// the previous version in use.
class ToolManager {
  ToolManager({
    required this.root,
    required this.fetcher,
    required this.unpacker,
    this.specs = kWindowsTools,
    Uri? githubBase,
    Uri? githubApi,
    this.updateEvery = const Duration(days: 1),
    DateTime Function()? now,
  })  : githubBase = githubBase ?? Uri.parse('https://github.com/'),
        githubApi = githubApi ?? Uri.parse('https://api.github.com/'),
        _now = now ?? DateTime.now;

  final Directory root;
  final Fetcher fetcher;
  final Unpacker unpacker;
  final List<ToolSpec> specs;
  final Uri githubBase;
  final Uri githubApi;

  /// How often [ensureFresh] looks for a newer release of an updatable
  /// tool. YouTube changes often and an old yt-dlp gets refused (or
  /// "asked to slow down") where a current one works.
  final Duration updateEvery;
  final DateTime Function() _now;

  final _locks = <ToolId, Future<void>>{};
  final _random = Random.secure();

  ToolSpec spec(ToolId id) => specs.firstWhere((s) => s.id == id);

  Directory _dir(ToolId id) => Directory(p.join(root.path, id.name));
  File _current(ToolId id) => File(p.join(_dir(id).path, 'current.json'));
  File _checked(ToolId id) => File(p.join(_dir(id).path, 'checked.json'));

  Future<ToolStatus> status(ToolId id) async {
    final f = _current(id);
    if (!await f.exists()) return ToolStatus(id);
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final version = j['version'] as String;
      final exe = p.join(_dir(id).path, version, j['exe'] as String);
      if (!await File(exe).exists()) return ToolStatus(id);
      return ToolStatus(id, version: version, exePath: exe);
    } on Object {
      return ToolStatus(id);
    }
  }

  Future<List<ToolStatus>> statuses() =>
      Future.wait([for (final s in specs) status(s.id)]);

  /// The program's path, installing it first if needed.
  Future<String> ensure(ToolId id) async {
    final s = await status(id);
    if (s.exePath case final path?) return path;
    final installed = await install(id);
    if (spec(id).updatable) await _markChecked(id);
    return installed.exePath!;
  }

  /// Like [ensure], but an updatable tool (yt-dlp) is first updated to the
  /// latest release when it was last checked more than [updateEvery] ago.
  /// When the check fails (offline, GitHub busy) the installed version is
  /// used and the next check waits [updateEvery] again.
  Future<String> ensureFresh(ToolId id) async {
    final s = spec(id);
    if (!s.updatable) return ensure(id);
    final installed = await status(id);
    if (installed.installed && !await _checkDue(id)) {
      return installed.exePath!;
    }
    await _locked(id, () async {
      // Another caller may have just checked.
      final current = await status(id);
      if (current.installed && !await _checkDue(id)) return;
      try {
        await _install(s);
      } on Object catch (e) {
        if (!current.installed) {
          if (e is FetchException) {
            throw ToolException('could not download ${id.name}: ${e.message}');
          }
          rethrow;
        }
        _log.info('could not update ${id.name}, keeping ${current.version}: $e');
      }
      await _markChecked(id);
    });
    return ensure(id);
  }

  Future<bool> _checkDue(ToolId id) async {
    try {
      final j = jsonDecode(await _checked(id).readAsString())
          as Map<String, dynamic>;
      final at = DateTime.fromMillisecondsSinceEpoch(j['at'] as int);
      final age = _now().difference(at);
      // A clock set back counts as due.
      return age.isNegative || age >= updateEvery;
    } on Object {
      return true;
    }
  }

  Future<void> _markChecked(ToolId id) async {
    try {
      await _dir(id).create(recursive: true);
      await _checked(id).writeAsString(
          jsonEncode({'at': _now().millisecondsSinceEpoch}),
          flush: true);
    } on FileSystemException catch (e) {
      _log.info('could not record the ${id.name} check: ${e.message}');
    }
  }

  /// Installs [id]: its pinned version, or for an updatable tool the latest
  /// release. When that version is already installed nothing is downloaded.
  Future<ToolStatus> install(ToolId id) => _locked(id, () async {
        try {
          return await _install(spec(id));
        } on FetchException catch (e) {
          throw ToolException('could not download ${id.name}: ${e.message}');
        }
      });

  Future<ToolStatus> _install(ToolSpec s) async {
    final id = s.id;
    final String version;
    final Uri url;
    final String expected;
    if (s.updatable) {
      version = await _latestTag(s.githubRepo!);
      final current = await status(id);
      if (current.installed && current.version == version) return current;
      final base = githubBase.resolve(
          '${s.githubRepo}/releases/download/$version/');
      url = base.resolve(s.assetName!);
      expected = _checksumFor(
          await fetcher.getText(base.resolve(s.checksumsName!)),
          s.assetName!);
    } else {
      version = s.version!;
      final current = await status(id);
      if (current.installed && current.version == version) return current;
      url = Uri.parse(s.url!);
      expected = s.sha256!;
    }
    return _installFrom(s, version, url, expected.toLowerCase());
  }

  /// "Update yt-dlp": installs the latest release if it is newer.
  Future<ToolStatus> update(ToolId id) async {
    final s = await install(id);
    if (spec(id).updatable) await _markChecked(id);
    return s;
  }

  Future<T> _locked<T>(ToolId id, Future<T> Function() body) {
    final prev = _locks[id] ?? Future<void>.value();
    final next = prev.then((_) => body());
    _locks[id] = next.then((_) {}, onError: (_) {});
    return next;
  }

  static final _releaseTag = RegExp(r'^\d{4}\.\d{2}\.\d{2}(\.\d+)?$');

  Future<String> _latestTag(String repo) async {
    final text =
        await fetcher.getText(githubApi.resolve('repos/$repo/releases/latest'));
    final Object? tag;
    try {
      tag = (jsonDecode(text) as Map<String, dynamic>)['tag_name'];
    } on Object {
      throw ToolException('unreadable release info for $repo');
    }
    // yt-dlp's tags are dates (`2026.12.06`, sometimes `2026.12.06.1`):
    // anything else, `..` included, never names a folder.
    if (tag is! String || !_releaseTag.hasMatch(tag)) {
      throw ToolException('bad release tag for $repo');
    }
    return tag;
  }

  /// Reads `<sha256>  <name>` lines (sha256sum format).
  static String _checksumFor(String sums, String asset) {
    for (final line in const LineSplitter().convert(sums)) {
      final m = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line.trim());
      if (m != null && m.group(2)!.trim() == asset) return m.group(1)!;
    }
    throw ToolException('no checksum for $asset');
  }

  Future<ToolStatus> _installFrom(
      ToolSpec s, String version, Uri url, String expected) async {
    final dir = _dir(s.id);
    await dir.create(recursive: true);
    final tag = _random.nextInt(1 << 32).toRadixString(16);
    final staging = Directory(p.join(dir.path, '.staging-$tag'));
    final download = File(p.join(dir.path, '.download-$tag'));
    try {
      await staging.create();
      _log.info('downloading ${s.id.name} $version');
      final got = await fetcher.download(url, download);
      if (got != expected) {
        throw ToolException('${s.id.name} $version failed its checksum');
      }
      if (s.zip) {
        await unpacker.unzip(download, staging);
      } else {
        await download.rename(p.join(staging.path, s.exeName));
      }
      final exe = await _find(staging, s.exeName);
      if (exe == null) throw ToolException('${s.exeName} missing from download');
      final relExe = p.relative(exe, from: staging.path);

      final target = Directory(p.join(dir.path, version));
      // Never delete or replace anything outside the tool's own folder.
      final parent = p.dirname(p.normalize(target.path));
      if (!p.equals(parent, p.normalize(dir.path))) {
        throw ToolException('bad version folder for ${s.id.name}: $version');
      }
      if (await target.exists()) await target.delete(recursive: true);
      await staging.rename(target.path);

      final tmp = File(p.join(dir.path, 'current.json.$tag'));
      await tmp.writeAsString(
          jsonEncode({'version': version, 'exe': p.posix.joinAll(p.split(relExe))}),
          flush: true);
      await tmp.rename(_current(s.id).path);
      await _removeOldVersions(dir, keep: version);
      _log.info('installed ${s.id.name} $version');
      return await status(s.id);
    } finally {
      if (await download.exists()) await download.delete();
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  static Future<String?> _find(Directory dir, String name) async {
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File && p.basename(e.path) == name) return e.path;
    }
    return null;
  }

  static Future<void> _removeOldVersions(Directory dir,
      {required String keep}) async {
    await for (final e in dir.list(followLinks: false)) {
      if (e is Directory &&
          p.basename(e.path) != keep &&
          !p.basename(e.path).startsWith('.staging-')) {
        try {
          await e.delete(recursive: true);
        } on FileSystemException {
          // Still running (Windows locks it): removed next time.
        }
      }
    }
  }
}
