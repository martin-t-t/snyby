import 'dart:async';

import '../data/repo/library_repository.dart';

/// Applies play-count and resume-position rules for the current track:
/// - a play counts once when ≥ 50 % of the duration or ≥ 4 min was listened,
///   whichever comes first (listened time, so seeking does not count);
/// - a counted play is added to the play history (M4), and its listened
///   time is brought up to date every 30 s, on pause, stop, track change
///   and end;
/// - the position is saved every 10 s while playing and on pause/stop;
/// - when a counted track ends, its saved position resets to 0.
class StatsRecorder {
  StatsRecorder(this.repo, {int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LibraryRepository repo;
  final int Function() _now;

  static const saveEvery = Duration(seconds: 10);
  static const flushEvery = Duration(seconds: 30);
  static const countAfter = Duration(minutes: 4);

  String? _trackId;
  Duration _duration = Duration.zero;
  Duration _lastPos = Duration.zero;
  Duration _listened = Duration.zero;
  Duration _sinceSave = Duration.zero;
  Duration _sinceFlush = Duration.zero;
  bool _counted = false;
  bool _playing = false;

  /// When listening to the current track started, epoch ms.
  int? _startedAt;

  /// The current track's play-history row, once counted.
  String? _playId;

  /// Bumped by [startTrack]: a write still running for the previous
  /// track must not touch the new one.
  int _gen = 0;

  bool get counted => _counted;

  void startTrack(String trackId, Duration duration,
      {Duration from = Duration.zero}) {
    unawaited(_flushPlay());
    _gen++;
    _playId = null;
    _startedAt = null;
    _trackId = trackId;
    _duration = duration;
    _lastPos = from;
    _listened = Duration.zero;
    _sinceSave = Duration.zero;
    _sinceFlush = Duration.zero;
    _counted = false;
  }

  void setDuration(Duration d) => _duration = d;

  /// Feed every position update from the engine.
  Future<void> onPosition(Duration pos) async {
    final id = _trackId;
    if (id == null) return;
    final delta = pos - _lastPos;
    _lastPos = pos;
    // Only small forward steps count as listening; jumps are seeks.
    if (!_playing || delta <= Duration.zero || delta > const Duration(seconds: 2)) {
      return;
    }
    _startedAt ??= _now() - _listened.inMilliseconds - delta.inMilliseconds;
    _listened += delta;
    _sinceSave += delta;
    _sinceFlush += delta;
    if (!_counted && _reachedThreshold()) {
      _counted = true;
      _sinceFlush = Duration.zero;
      final gen = _gen;
      final playedAt = _startedAt!;
      final listened = _listened.inMilliseconds;
      final play = await repo.countPlay(id,
          atMillis: _now(), playedAt: playedAt, listenedMs: listened);
      if (gen != _gen) return; // another track started meanwhile
      _playId = play.id;
      _sinceSave = Duration.zero;
      return;
    }
    final save = _sinceSave >= saveEvery;
    if (save) _sinceSave = Duration.zero;
    if (_playId != null && _sinceFlush >= flushEvery) {
      _sinceFlush = Duration.zero;
      await _flushPlay();
    }
    if (save && id == _trackId) {
      await repo.savePosition(id, pos.inMilliseconds);
    }
  }

  bool _reachedThreshold() =>
      _listened >= countAfter ||
      (_duration > Duration.zero && _listened * 2 >= _duration);

  Future<void> onPlaying(bool playing) async {
    final was = _playing;
    _playing = playing;
    if (was && !playing) await _saveNow();
  }

  /// Track finished naturally.
  Future<void> onCompleted() async {
    final id = _trackId;
    if (id == null) return;
    await _flushPlay();
    await repo.savePosition(id, 0);
    _trackId = null;
  }

  Future<void> stop() async {
    await _saveNow();
    _trackId = null;
  }

  /// Brings the current play's listened time up to date.
  Future<void> _flushPlay() async {
    final play = _playId;
    if (play == null) return;
    await repo.updatePlayListened(play, _listened.inMilliseconds);
  }

  Future<void> _saveNow() async {
    final id = _trackId;
    if (id == null) return;
    await _flushPlay();
    _sinceSave = Duration.zero;
    await repo.savePosition(id, _counted ? 0 : _lastPos.inMilliseconds);
  }
}
