import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:logging/logging.dart';

import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import '../download/process_runner.dart';
import '../player/even_volume.dart';
import '../player/loudness.dart';

final _log = Logger('loudness');

/// Measures how loud each song is (PC, with FFmpeg), for [EvenVolume]: the
/// whole library once, then new songs as they come. One song at a time on
/// one processor core, in the background. The other devices get the result
/// through sync.
class LoudnessService {
  LoudnessService({
    required this.repo,
    required this.evenVolume,
    required this.resolvePath,
    required this.runner,
    required this.ffmpeg,
    this.startDelay = const Duration(minutes: 1),
    this.settle = const Duration(seconds: 30),
    this.gap = const Duration(milliseconds: 200),
    this.timeout = const Duration(minutes: 2),
    this.saveEvery = 50,
  });

  final LibraryRepository repo;
  final EvenVolume evenVolume;
  final Future<String?> Function(String contentHash) resolvePath;
  final ProcessRunner runner;
  final Future<String> Function() ffmpeg;

  /// Lets SnyBy start in peace.
  final Duration startDelay;

  /// How long the library rests after a change before new songs are
  /// looked for.
  final Duration settle;

  /// Rest between two songs.
  final Duration gap;
  final Duration timeout;

  /// Results are saved this many at a time: each save refreshes the lists
  /// on screen and tells the other devices.
  final int saveEvery;

  /// Songs FFmpeg could not measure (their content hashes): not tried again.
  static const failedKey = 'loudness_failed';

  /// This many songs in a row taking too long: the disk is in trouble, and
  /// is left alone until the next start.
  static const maxTimeouts = 3;

  final _left = ValueNotifier<int>(0);
  StreamSubscription<Object?>? _changes;
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  bool _stopped = true;
  bool _gaveUp = false;
  Completer<void> _cancel = Completer<void>();

  /// How many songs are still to measure; 0 when it rests.
  ValueListenable<int> get left => _left;

  void start() {
    if (!_stopped) return;
    _stopped = false;
    _cancel = Completer<void>();
    evenVolume.addListener(_look);
    _changes = repo.db
        .tableUpdates(TableUpdateQuery.onTable(repo.db.tracks))
        .listen((_) => _later(settle));
    _later(startDelay);
  }

  /// Stops at once; what was measured is kept.
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    evenVolume.removeListener(_look);
    _timer?.cancel();
    if (!_cancel.isCompleted) _cancel.complete();
    await _changes?.cancel();
    await _running;
  }

  void _look() => _later(Duration.zero);

  void _later(Duration d) {
    if (_stopped) return;
    // The first look is not brought forward by the changes of a start.
    if (_timer?.isActive ?? false) {
      if (d > Duration.zero) return;
      _timer?.cancel();
    }
    _timer = Timer(d, () => unawaited(run()));
  }

  /// Measures every song that needs it. One pass at a time; a call during
  /// one makes it look again at its end.
  Future<void> run() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _run().whenComplete(() => _running = null);
  }

  Future<void> _run() async {
    try {
      do {
        _again = false;
        await _pass();
      } while (_again && !_done);
    } on Object catch (e, st) {
      _log.warning('songs could not be measured', e, st);
    } finally {
      _left.value = 0;
    }
  }

  bool get _done => _cancel.isCompleted || _gaveUp || !evenVolume.value;

  Future<void> _pass() async {
    if (_done) return;
    final failed = await _failed();
    final songs = [
      for (final s in await _toMeasure())
        if (!failed.contains(s.$2)) s,
    ];
    if (songs.isEmpty) return;
    final exe = await ffmpeg();
    _log.info('${songs.length} songs to measure');
    final found = <String, Loudness>{};
    var timeouts = 0, measured = 0;
    _left.value = songs.length;
    try {
      for (final (id, hash) in songs) {
        if (_done) break;
        final path = await resolvePath(hash);
        if (path == null) {
          _left.value--;
          continue;
        }
        final r = await runner.run(exe, arguments(path),
            timeout: timeout, cancel: _cancel.future);
        if (r.cancelled) break;
        _left.value--;
        final l = r.ok ? parse(r.stderr, hash) : null;
        if (l != null) {
          timeouts = 0;
          measured++;
          found[id] = l;
          if (found.length >= saveEvery) await _save(found);
        } else {
          _log.info('could not measure $path: '
              '${r.timedOut ? 'took too long' : _why(r.stderr)}');
          failed.add(hash);
          await repo.setPref(failedKey, jsonEncode(failed.toList()));
          if (r.timedOut && ++timeouts >= maxTimeouts) {
            _gaveUp = true;
            _log.warning('songs take too long to read: '
                'measuring stops until the next start');
          }
        }
        if (gap > Duration.zero && !_done) await Future<void>.delayed(gap);
      }
    } finally {
      await _save(found);
    }
    _log.info('$measured songs measured');
  }

  Future<void> _save(Map<String, Loudness> found) async {
    if (found.isEmpty) return;
    await repo.setLoudness(found);
    found.clear();
  }

  /// The songs without a measure of the file they have now, newest first.
  Future<List<(String, String)>> _toMeasure() async {
    final db = repo.db;
    final rows = await db.customSelect(
        'SELECT id, content_hash AS h FROM tracks WHERE deleted = 0 '
        "AND (loudness IS NULL OR loudness NOT LIKE '%|' || content_hash) "
        'ORDER BY added_at DESC',
        readsFrom: {db.tracks}).get();
    return [for (final r in rows) (r.read<String>('id'), r.read<String>('h'))];
  }

  Future<Set<String>> _failed() async {
    try {
      final raw = await repo.pref(failedKey);
      return raw == null
          ? {}
          : (jsonDecode(raw) as List<dynamic>).cast<String>().toSet();
    } on Object {
      return {};
    }
  }

  static List<String> arguments(String path) => [
        '-hide_banner', '-nostdin', '-nostats',
        '-threads', '1',
        '-i', path,
        '-vn', '-sn', '-dn',
        '-af', 'ebur128=peak=true:framelog=quiet',
        '-f', 'null', '-', //
      ];

  static final _integrated = RegExp(r'^\s*I:\s*(-?[\d.]+|-inf) LUFS', multiLine: true);
  static final _peak = RegExp(r'^\s*Peak:\s*(-?[\d.]+|-inf) dBFS', multiLine: true);

  /// The summary FFmpeg ends with, as a [Loudness].
  static Loudness? parse(String stderr, String contentHash) {
    // The last ones: a file's own tags are printed before them.
    final i = _integrated.allMatches(stderr).lastOrNull?.group(1);
    final p = _peak.allMatches(stderr).lastOrNull?.group(1);
    if (i == null || p == null) return null;
    double db(String s) => (double.tryParse(s) ?? -70).clamp(-70, 40).toDouble();
    return Loudness(db(i), db(p), contentHash);
  }

  static String _why(String stderr) {
    final lines = const LineSplitter().convert(stderr.trim());
    return lines.isEmpty ? 'FFmpeg failed' : lines.last.trim();
  }
}
