import '../data/repo/library_repository.dart';

/// Applies play-count and resume-position rules for the current track:
/// - a play counts once when ≥ 50 % of the duration or ≥ 4 min was listened,
///   whichever comes first (listened time, so seeking does not count);
/// - the position is saved every 10 s while playing and on pause/stop;
/// - when a counted track ends, its saved position resets to 0.
class StatsRecorder {
  StatsRecorder(this.repo, {int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LibraryRepository repo;
  final int Function() _now;

  static const saveEvery = Duration(seconds: 10);
  static const countAfter = Duration(minutes: 4);

  String? _trackId;
  Duration _duration = Duration.zero;
  Duration _lastPos = Duration.zero;
  Duration _listened = Duration.zero;
  Duration _sinceSave = Duration.zero;
  bool _counted = false;
  bool _playing = false;

  bool get counted => _counted;

  void startTrack(String trackId, Duration duration,
      {Duration from = Duration.zero}) {
    _trackId = trackId;
    _duration = duration;
    _lastPos = from;
    _listened = Duration.zero;
    _sinceSave = Duration.zero;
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
    _listened += delta;
    _sinceSave += delta;
    if (!_counted && _reachedThreshold()) {
      _counted = true;
      await repo.incrementPlayCount(id);
      await repo.markPlayed(id, _now());
      _sinceSave = Duration.zero;
      return;
    }
    if (_sinceSave >= saveEvery) {
      _sinceSave = Duration.zero;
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
    await repo.savePosition(id, 0);
    _trackId = null;
  }

  Future<void> stop() async {
    await _saveNow();
    _trackId = null;
  }

  Future<void> _saveNow() async {
    final id = _trackId;
    if (id == null) return;
    _sinceSave = Duration.zero;
    await repo.savePosition(id, _counted ? 0 : _lastPos.inMilliseconds);
  }
}
