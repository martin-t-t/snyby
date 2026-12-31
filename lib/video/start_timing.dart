import 'dart:async';

/// Where the start of a video spends its time, for the log: when each step
/// was reached since the page opened, and how long the window was stuck
/// meanwhile (its own timer, running late).
class StartTiming {
  StartTiming({required this.log, this.within = const Duration(seconds: 20)}) {
    _last = _clock.elapsedMilliseconds;
    _beat = Timer.periodic(_every, (_) => _tick());
    _end = Timer(within, finish);
  }

  final void Function(String line) log;

  /// Written after this long even when the video never played.
  final Duration within;

  static const _every = Duration(milliseconds: 50);
  final _clock = Stopwatch()..start();
  final _steps = <String, int>{};
  late final Timer _beat;
  late final Timer _end;
  int _last = 0;
  int _stuck = 0;
  int _stuckAt = 0;
  bool _done = false;

  void _tick() {
    final now = _clock.elapsedMilliseconds;
    final late = now - _last - _every.inMilliseconds;
    if (late > _stuck) {
      _stuck = late;
      _stuckAt = _last;
    }
    _last = now;
  }

  /// The first time [step] is reached; later ones are ignored.
  void mark(String step) {
    if (!_done) _steps.putIfAbsent(step, () => _clock.elapsedMilliseconds);
  }

  /// Writes the line, once.
  void finish() {
    if (_done) return;
    _tick();
    cancel();
    String s(int ms) => (ms / 1000).toStringAsFixed(2);
    log([
      for (final e in _steps.entries) '${e.key} ${s(e.value)}',
      'window stuck at most ${s(_stuck)} s (at ${s(_stuckAt)})',
    ].join(', '));
  }

  /// Stops without a line: the page was closed.
  void cancel() {
    _done = true;
    _beat.cancel();
    _end.cancel();
  }
}
