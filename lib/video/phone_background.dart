import 'dart:async';

import 'package:logging/logging.dart';

import '../app/background_work.dart';
import 'video_downloads.dart';

final _log = Logger('anime.phone');

/// What a phone's episode downloads do when SnyBy leaves the screen.
///
/// iPhone ([work] null): they are saved and stop, and go on when SnyBy is
/// back. Android: they go on while [work] keeps the app running, on Wi-Fi
/// only; without Wi-Fi they wait for it.
class PhoneEpisodesInBackground {
  PhoneEpisodesInBackground({
    required this.hold,
    required this.resume,
    required this.suspend,
    required this.onWifi,
    this.work,
    this.checkEvery = const Duration(seconds: 10),
  });

  /// Tells the queue to stand still or not.
  final void Function(bool hold) hold;
  final Future<void> Function() resume;

  /// Saves where the torrents were and stops them.
  final Future<void> Function() suspend;
  final Future<bool> Function() onWifi;
  final BackgroundWork? work;
  final Duration checkEvery;

  static const workName = 'episodes';

  bool _visible = true;
  bool _held = false;
  Timer? _timer;

  void shown() {
    _visible = true;
    _timer?.cancel();
    _timer = null;
    _go();
  }

  Future<void> hidden() async {
    if (!_visible) return;
    _visible = false;
    final w = work;
    if (w == null) return _pause();
    final kept = await w.keeps(workName);
    if (_visible) return; // back already
    if (!kept) return _pause();
    _timer = Timer.periodic(checkEvery, (_) => unawaited(_checkWifi()));
    await _checkWifi();
  }

  /// The app is no longer kept running: stop cleanly before Android
  /// freezes it.
  void ended() {
    _timer?.cancel();
    _timer = null;
    if (!_visible) unawaited(_pause());
  }

  Future<void> _checkWifi() async {
    var wifi = false;
    try {
      wifi = await onWifi();
    } on Object catch (e) {
      _log.info('network unknown: $e');
    }
    if (_visible || _timer == null || wifi != _held) return;
    if (wifi) {
      _log.info('Wi-Fi is back: episodes go on');
      _go();
    } else {
      _log.info('no Wi-Fi: episodes wait');
      await _pause();
    }
  }

  void _go() {
    _held = false;
    hold(false);
    unawaited(resume());
  }

  Future<void> _pause() {
    _held = true;
    hold(true);
    return suspend();
  }

  /// Tells [work] what [queue] does, after each of its passes.
  static StreamSubscription<Object?> report(
          VideoDownloads queue, BackgroundWork work) =>
      queue.live.listen((live) {
        var done = 0, total = 0;
        for (final d in live.values) {
          done += d.status.completedLength;
          total += d.status.totalLength;
        }
        final percent = total > 0 ? ' (${done * 100 ~/ total}%)' : '';
        work.set(workName,
            label: queue.busy ? 'Downloading an episode$percent' : null,
            progress: done);
      });
}
