import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/version.dart';
import '../data/repo/library_repository.dart';
import '../download/fetcher.dart';

final _log = Logger('updates');

/// A version as SnyBy numbers them: `x.y.z`, optionally `+build`.
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, [this.build = 0]);

  final int major, minor, patch, build;

  /// Parses `0.5.1`, `v0.5.1` or `0.5.1+7`. Pre-releases (`0.5.1-beta`)
  /// and anything else give null.
  static AppVersion? tryParse(String s) {
    final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$').firstMatch(s.trim());
    if (m == null) return null;
    return AppVersion(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!),
        m[4] == null ? 0 : int.parse(m[4]!));
  }

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
      (build, other.build),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    return 0;
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;
  @override
  int get hashCode => Object.hash(major, minor, patch, build);

  @override
  String toString() => '$major.$minor.$patch';
}

/// A newer SnyBy on GitHub.
class AvailableUpdate {
  const AvailableUpdate(
      {required this.version,
      required this.pageUrl,
      this.setupUrl,
      this.setupName,
      this.sumsUrl});

  final AppVersion version;

  /// The release page ("What's new", and "Download" for the zip).
  final Uri pageUrl;
  final Uri? setupUrl;
  final String? setupName;
  final Uri? sumsUrl;

  bool get installable => setupUrl != null && sumsUrl != null;
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What an update installs on this device.
enum UpdatePackage {
  /// Windows: `SnyBy-setup-<version>.exe`, run silently.
  windowsSetup(r'^SnyBy-setup-[\w.+-]+\.exe$'),

  /// Android (0.9): `SnyBy-<version>-android.apk`, handed to Android's
  /// installer, which asks the user to confirm.
  androidApk(r'^SnyBy-[\w.+-]+-android\.apk$');

  const UpdatePackage(this.pattern);

  /// The release asset's name.
  final String pattern;

  bool matches(String name) => RegExp(pattern).hasMatch(name);
}

/// Hands a downloaded, checked APK to Android's installer.
typedef PackageInstaller = Future<void> Function(String path);

/// Starts a program and does not wait for it.
typedef Launcher = Future<void> Function(String exe, List<String> args);

Future<void> _launchDetached(String exe, List<String> args) async {
  await Process.start(exe, args, mode: ProcessStartMode.detached);
}

/// Checks GitHub for a newer SnyBy and installs it (M4 Task 10, D10).
/// No token and no personal data: one anonymous request to the public API,
/// at start at most once a day, or on "Check now".
class UpdateService {
  UpdateService({
    required this.repo,
    required this.fetcher,
    required this.tempRoot,
    required this.installed,
    required this.quit,
    String current = appVersion,
    Uri? api,
    this.launch = _launchDetached,
    this.package = UpdatePackage.windowsSetup,
    this.installPackage,
    DateTime Function()? now,
  })  : current = AppVersion.tryParse(current) ?? const AppVersion(0, 0, 0),
        api = api ?? Uri.https('api.github.com', '/repos/martin-t-t/snyby/releases/latest'),
        _now = now ?? DateTime.now;

  final LibraryRepository repo;
  final Fetcher fetcher;
  final Directory tempRoot;

  /// Installed with the setup (not the portable zip): updates install in
  /// one click. The zip gets "Download" instead.
  final bool installed;

  /// Quits SnyBy cleanly (downloads paused, sync stopped).
  final Future<void> Function() quit;
  final AppVersion current;
  final Uri api;
  final Launcher launch;

  /// The asset this device installs.
  final UpdatePackage package;

  /// Android: gives the APK to the system installer ([package] is
  /// [UpdatePackage.androidApk]).
  final PackageInstaller? installPackage;
  final DateTime Function() _now;

  static const autoKey = 'update_check_auto';
  static const lastKey = 'update_check_last';
  static const every = Duration(days: 1);

  /// How long an update's download is left alone: its setup may still be
  /// running from it.
  static const setupGrace = Duration(minutes: 10);

  /// Manual checks closer than this reuse the last answer, well inside
  /// GitHub's 60 anonymous requests an hour.
  static const minGap = Duration(minutes: 1);

  /// Where SnyBy's releases are: the fallback for an odd release page URL.
  static final releasesPage =
      Uri.https('github.com', '/martin-t-t/snyby/releases');

  /// The update downloads in the temp folder ("snyby_update_…").
  static const tempPrefix = 'snyby_update_';

  /// Size caps of what an update reads: GitHub's release answer, the
  /// SHA-256 sums and the installer (about 30 MB today). A larger answer
  /// fails rather than filling the memory or the disk.
  static const maxApiBytes = 2 * 1024 * 1024;
  static const maxSumsBytes = 1024 * 1024;
  static const maxSetupBytes = 300 * 1024 * 1024;

  // The last answer from GitHub, or the last failure, within [minGap].
  DateTime? _lastManual;
  AvailableUpdate? _lastAnswer;
  UpdateException? _lastError;

  Future<bool> autoCheck() async => await repo.pref(autoKey) != '0';
  Future<void> setAutoCheck(bool on) => repo.setPref(autoKey, on ? '1' : '0');

  /// The start-up check: only when the switch is on and the last check is a
  /// day old.
  Future<AvailableUpdate?> checkIfDue() async {
    await cleanStaleDownloads();
    if (!await autoCheck()) return null;
    final last = int.tryParse(await repo.pref(lastKey) ?? '');
    if (last != null &&
        _now().difference(DateTime.fromMillisecondsSinceEpoch(last)) < every) {
      return null;
    }
    try {
      return await check();
    } on Object catch (e) {
      // At start, silently nothing: "Check now" tells.
      _log.info('update check failed: $e');
      return null;
    }
  }

  /// "Check now". Null when SnyBy is up to date. Within [minGap] of the
  /// last check, its answer again (or its error): GitHub is asked once.
  /// Only an answer counts as the day's check.
  Future<AvailableUpdate?> check() async {
    final now = _now();
    final m = _lastManual;
    if (m != null && now.difference(m) < minGap) {
      final e = _lastError;
      if (e != null) throw e;
      return _lastAnswer;
    }
    try {
      final u = await _ask();
      _lastManual = now;
      _lastAnswer = u;
      _lastError = null;
      await repo.setPref(lastKey, '${now.millisecondsSinceEpoch}');
      return u;
    } on UpdateException catch (e) {
      _lastManual = now;
      _lastAnswer = null;
      _lastError = e;
      rethrow;
    }
  }

  Future<AvailableUpdate?> _ask() async {
    final String body;
    try {
      body = await fetcher.getText(api, maxBytes: maxApiBytes);
    } on FetchException catch (e) {
      throw UpdateException('GitHub is not reachable (${e.message})');
    }
    try {
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) throw const FormatException();
      return _parse(json);
    } on FormatException {
      throw const UpdateException('GitHub sent an unexpected answer');
    } on TypeError {
      // A field of an unexpected type ("assets": "…", a number for a name).
      throw const UpdateException('GitHub sent an unexpected answer');
    }
  }

  AvailableUpdate? _parse(Map<String, dynamic> j) {
    if (j['draft'] == true || j['prerelease'] == true) return null;
    final v = AppVersion.tryParse(j['tag_name'] as String? ?? '');
    if (v == null || !(v > current)) return null;
    final assets = (j['assets'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>()
        .toList();
    Map<String, dynamic>? asset(bool Function(String) test) =>
        assets.where((a) => test(a['name'] as String? ?? '')).firstOrNull;
    final setup = asset(package.matches);
    final sums = asset((n) => n == 'SHA256SUMS.txt');
    Uri? url(Map<String, dynamic>? a) => a == null
        ? null
        : Uri.tryParse(a['browser_download_url'] as String? ?? '');
    return AvailableUpdate(
      version: v,
      pageUrl: releasePage(Uri.tryParse(j['html_url'] as String? ?? '')),
      setupUrl: _isGitHub(url(setup)) ? url(setup) : null,
      setupName: setup?['name'] as String?,
      sumsUrl: _isGitHub(url(sums)) ? url(sums) : null,
    );
  }

  /// [u] when it is a page of SnyBy on GitHub, else [releasesPage]: the
  /// URL is opened by the shell, so nothing else gets through.
  static Uri releasePage(Uri? u) {
    final ok = u != null &&
        u.scheme == 'https' &&
        u.host == 'github.com' &&
        !u.hasPort &&
        u.userInfo.isEmpty &&
        !u.hasQuery &&
        !u.hasFragment &&
        u.path.startsWith('/martin-t-t/snyby/') &&
        !u.pathSegments.any((s) => s == '..' || s == '.') &&
        RegExp(r'^[\w./%+-]+$').hasMatch(u.path);
    return ok ? u : releasesPage;
  }

  /// Downloads only from GitHub over HTTPS.
  static bool _isGitHub(Uri? u) =>
      u != null &&
      u.scheme == 'https' &&
      (u.host == 'github.com' || u.host.endsWith('.githubusercontent.com'));

  /// Downloads the setup, checks it against the release's SHA-256 sums,
  /// starts it silently and quits SnyBy. The installer closes what is left
  /// and starts the new SnyBy.
  Future<void>? _installing;

  /// Whether an update is being downloaded or started now.
  bool get installing => _installing != null;

  /// One update at a time: a second call while one runs (the banner and
  /// Settings, a double click) waits for that one instead of starting
  /// another setup.
  Future<void> install(AvailableUpdate u,
      {void Function(int received, int? total)? onProgress}) {
    final running = _installing;
    if (running != null) return running;
    final next = _install(u, onProgress: onProgress);
    _installing = next;
    unawaited(next.then((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_installing, next)) _installing = null;
    }));
    return next;
  }

  Future<void> _install(AvailableUpdate u,
      {void Function(int received, int? total)? onProgress}) async {
    if (!u.installable || !installed) {
      throw const UpdateException('This copy of SnyBy updates by download.');
    }
    final Directory dir;
    try {
      dir = await tempRoot.createTemp(tempPrefix);
    } on FileSystemException catch (e) {
      throw UpdateException('The download could not be saved (${e.message})');
    }
    final setup = File(p.join(dir.path, u.setupName!));
    try {
      final sums =
          await fetcher.getText(u.sumsUrl!, maxBytes: maxSumsBytes);
      final hash = await fetcher.download(u.setupUrl!, setup,
          onProgress: onProgress, maxBytes: maxSetupBytes);
      final expected = expectedHash(sums, u.setupName!);
      if (expected == null) {
        throw const UpdateException(
            'The release has no checksum for the installer.');
      }
      if (expected != hash) {
        throw const UpdateException(
            'The download does not match the release checksum.');
      }
      if (package == UpdatePackage.androidApk) {
        // Android's installer asks, then replaces this SnyBy (and stops
        // it): nothing to quit here. The APK stays until the next start.
        final installer = installPackage;
        if (installer == null) {
          throw const UpdateException('This copy of SnyBy updates by download.');
        }
        await installer(setup.path);
        return;
      }
      // The setup waits for this SnyBy to have quit (/WAITPID) before it
      // replaces files: SnyBy still closing held them, and a silent setup
      // then gave up without a word. Its log stays next to the download.
      await launch(setup.path, [
        '/SILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/RESTART=1',
        '/WAITPID=$pid',
        '/LOG=${p.join(dir.path, 'setup.log')}',
      ]);
    } on Object catch (e) {
      // Nothing is left behind, whatever went wrong.
      await _delete(dir);
      if (e is UpdateException) rethrow;
      _log.warning('update failed: $e');
      throw UpdateException(switch (e) {
        FetchException(:final message) => 'The download failed ($message)',
        FileSystemException(:final message) =>
          'The download could not be saved ($message)',
        ProcessException(:final message) =>
          'The installer could not start ($message)',
        _ => 'The update failed ($e)',
      });
    }
    await quit();
  }

  /// Deletes the downloads of earlier updates (the setup cannot delete its
  /// own folder) once they are [setupGrace] old: a setup still running is
  /// left alone, every other one goes at the next start.
  Future<void> cleanStaleDownloads() async {
    try {
      await for (final e in tempRoot.list(followLinks: false)) {
        if (e is! Directory || !p.basename(e.path).startsWith(tempPrefix)) {
          continue;
        }
        final modified = (await e.stat()).modified;
        if (_now().difference(modified) >= setupGrace) await _delete(e);
      }
    } on FileSystemException catch (e) {
      _log.info('temp clean-up skipped: ${e.message}');
    }
  }

  /// The SHA-256 `sha256sum` lists for [name], or null.
  static String? expectedHash(String sums, String name) {
    for (final line in const LineSplitter().convert(sums)) {
      final m = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$').firstMatch(line);
      if (m != null && m[2] == name) return m[1]!.toLowerCase();
    }
    return null;
  }

  static Future<void> _delete(Directory d) async {
    try {
      await d.delete(recursive: true);
    } on FileSystemException catch (_) {}
  }

  /// Whether this SnyBy was installed by the setup: its uninstaller sits
  /// next to it.
  static bool isInstalled(String exePath) =>
      File(p.join(p.dirname(exePath), 'unins000.exe')).existsSync();
}
