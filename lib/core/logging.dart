import 'dart:collection';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _secretParam = RegExp(
    r'((?<=[?&;\s]|^)(?:token|secret|key|password|passwd|fp|fingerprint|t|f)=)[^&\s]+',
    caseSensitive: false);
final _userInfo = RegExp(r'([a-z][a-z0-9+.-]*://)[^/\s@]+@', caseSensitive: false);
final _jsonSecret = RegExp(
    r'''(["']?(?:token|secret|key|password|fingerprint)["']?\s*[:=]\s*["']?)[^"',\s}]+''',
    caseSensitive: false);

/// Masks secrets so exported logs can be shared safely: URL query values for
/// sensitive keys (incl. pairing `t`/`f`), URL userinfo, and key/value pairs.
String redact(String s) => s
    .replaceAllMapped(_userInfo, (m) => '${m[1]}***@')
    .replaceAllMapped(_secretParam, (m) => '${m[1]}***')
    .replaceAllMapped(_jsonSecret, (m) => '${m[1]}***');

/// In-memory ring buffer + daily log files (kept [keepDays] days).
class AppLog {
  AppLog({required this.dir, this.capacity = 2000, this.keepDays = 7,
      DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final String dir;
  final int capacity;
  final int keepDays;
  final DateTime Function() _now;
  final _buffer = ListQueue<String>();

  List<String> get recent => List.unmodifiable(_buffer);

  String _fileFor(DateTime d) =>
      p.join(dir, 'snyby-${d.toIso8601String().substring(0, 10)}.log');

  /// Routes `package:logging` records here.
  void attach({Level level = Level.INFO}) {
    Logger.root.level = level;
    Logger.root.onRecord.listen((r) {
      final err = r.error == null ? '' : ' | ${r.error}';
      add('${r.time.toIso8601String()} ${r.level.name} ${r.loggerName}: ${r.message}$err'
          '${r.level >= Level.SEVERE ? _where(r.stackTrace) : ''}');
    });
  }

  /// The first lines of [stack], to find where a severe error came from.
  static String _where(StackTrace? stack) {
    final lines = '${stack ?? ''}'
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .take(15);
    return [for (final l in lines) '\n    ${l.trim()}'].join();
  }

  void add(String line) {
    final safe = redact(line);
    _buffer.addLast(safe);
    while (_buffer.length > capacity) {
      _buffer.removeFirst();
    }
    try {
      Directory(dir).createSync(recursive: true);
      File(_fileFor(_now())).writeAsStringSync('$safe\n', mode: FileMode.append);
    } on FileSystemException {
      // Logging must never crash the app.
    }
  }

  /// Deletes log files older than [keepDays].
  Future<void> prune() async {
    final d = Directory(dir);
    if (!await d.exists()) return;
    final files = (await d.list().toList())
        .whereType<File>()
        .where((f) => p.basename(f.path).startsWith('snyby-'))
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    for (final f in files.skip(keepDays)) {
      await f.delete();
    }
  }

  /// Concatenates the kept log files into one export file and returns its path.
  Future<String> export() async {
    await prune();
    final out = File(p.join(dir, 'snyby-logs-export.txt'));
    final sink = out.openWrite();
    final files = (await Directory(dir).list().toList())
        .whereType<File>()
        .where((f) =>
            p.basename(f.path).startsWith('snyby-') &&
            p.basename(f.path).endsWith('.log'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      sink.writeln('===== ${p.basename(f.path)}');
      sink.write(await f.readAsString());
    }
    await sink.close();
    return out.path;
  }

  /// Warning text if the wall clock looks wrong relative to the max persisted
  /// HLC (more than 24 h earlier) — a wrong clock corrupts sync ordering.
  static String? clockWarning(DateTime now, int? maxPersistedMillis) {
    if (maxPersistedMillis == null) return null;
    if (now.millisecondsSinceEpoch < maxPersistedMillis - 24 * 3600 * 1000) {
      return 'Device clock is more than 24 h behind the library. Check date & time settings.';
    }
    return null;
  }
}
