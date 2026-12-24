import 'dart:async';

import '../data/repo/library_repository.dart';

/// Counts the plays of the current track:
/// - every song listened to counts, once, after [countAfter] (half of it
///   when it is under 10 s long): only songs skipped at once are left
///   out. It is listened time, so seeking does not count;
/// - a counted play is added to the play history (M4), and its listened
///   time is brought up to date every 30 s, on pause, stop, track change
///   and end.
///
/// Nothing else is written while a song plays: each write also wakes the
/// sync. (The place in the song is kept with the queue, by PlayerService.)
class StatsRecorder {
  StatsRecorder(this.repo, {int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LibraryRepository repo;
  final int Function() _now;

  static const flushEvery = Duration(seconds: 30);
  static const countAfter = Duration(seconds: 5);

  String? _trackId;
  Duration _duration = Duration.zero;
  Duration _lastPos = Duration.zero;
  Duration _listened = Duration.zero;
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
      return;
    }
    if (_playId != null && _sinceFlush >= flushEvery) {
      _sinceFlush = Duration.zero;
      await _flushPlay();
    }
  }

  bool _reachedThreshold() =>
      _listened >= countAfter ||
      (_duration > Duration.zero && _listened * 2 >= _duration);

  Future<void> onPlaying(bool playing) async {
    final was = _playing;
    _playing = playing;
    if (was && !playing) await _flushPlay();
  }

  /// Track finished naturally.
  Future<void> onCompleted() async {
    if (_trackId == null) return;
    await _flushPlay();
    _trackId = null;
  }

  Future<void> stop() async {
    await _flushPlay();
    _trackId = null;
  }

  /// Brings the current play's listened time up to date.
  Future<void> _flushPlay() async {
    final play = _playId;
    if (play == null) return;
    await repo.updatePlayListened(play, _listened.inMilliseconds);
  }
}
