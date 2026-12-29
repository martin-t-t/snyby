import 'dart:async';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

final _log = Logger('background');

/// What keeps the app running: Android's foreground service
/// (`BackgroundWork.kt`), or a fake in tests.
abstract interface class BackgroundHost {
  /// Whether it started; [text] is its notification.
  Future<bool> start(String text);
  Future<void> update(String text);
  Future<void> stop();

  /// Called when Android ends it by itself.
  set onStopped(void Function() f);
}

class AndroidBackgroundHost implements BackgroundHost {
  static const _channel = MethodChannel('snyby/background_work');

  @override
  Future<bool> start(String text) async =>
      await _channel.invokeMethod<bool>('start', text) ?? false;
  @override
  Future<void> update(String text) =>
      _channel.invokeMethod<void>('update', text);
  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');
  @override
  set onStopped(void Function() f) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'stopped') f();
      });
}

/// Android: downloads, torrents and syncs go on when SnyBy leaves the
/// screen, for as long as there is work.
///
/// Each kind of work says what it does ([set], [run]). Once some has lasted
/// [startAfter], or as soon as the user leaves ([leaving]), the [host]
/// starts: Android only allows it while the app is on the screen. It stops
/// [linger] after the last work ended. In the background, work that has not
/// moved for [stall] no longer counts, so a torrent without sources doesn't
/// drain the battery.
class BackgroundWork {
  BackgroundWork({
    BackgroundHost? host,
    this.startAfter = const Duration(seconds: 3),
    this.linger = const Duration(seconds: 10),
    this.stall = const Duration(minutes: 15),
    this.checkEvery = const Duration(seconds: 30),
    DateTime Function()? now,
  })  : _host = host ?? AndroidBackgroundHost(),
        _now = now ?? DateTime.now {
    _host.onStopped = _stoppedByAndroid;
  }

  final BackgroundHost _host;
  final Duration startAfter;
  final Duration linger;
  final Duration stall;
  final Duration checkEvery;
  final DateTime Function() _now;

  final _items = <String, _Item>{};
  int _runs = 0;
  bool _visible = true;
  bool _running = false;

  /// Android said no: not asked again until the app is on the screen.
  bool _refused = false;
  Future<bool>? _starting;
  String? _shown;
  Timer? _startTimer;
  Timer? _stopTimer;
  Timer? _check;

  /// Told when the app is no longer kept running.
  void Function()? onEnded;

  bool get running => _running;

  /// [name] is at work, shown as [label], or done when null. [progress]
  /// changes as it moves forward.
  void set(String name, {required String? label, Object? progress}) {
    if (label == null) {
      if (_items.remove(name) == null) return;
    } else {
      final old = _items[name];
      _items[name] = _Item(label, progress,
          old != null && old.progress == progress ? old.movedAt : _now());
    }
    _refresh();
  }

  /// Keeps the app running during [body].
  Future<T> run<T>(String label, Future<T> Function() body) async {
    final name = 'run-${_runs++}';
    set(name, label: label);
    try {
      return await body();
    } finally {
      set(name, label: null);
    }
  }

  /// The work of [run] moved forward.
  void runsMoved() {
    final now = _now();
    for (final e in _items.entries) {
      if (e.key.startsWith('run-')) e.value.movedAt = now;
    }
  }

  /// The app is about to leave the screen: the last moment to start.
  void leaving() {
    _refused = false;
    if (!_running && _labels.isNotEmpty) unawaited(_start());
  }

  /// The app is on the screen or not.
  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (visible) _refused = false;
    final now = _now();
    for (final i in _items.values) {
      i.movedAt = now;
    }
    _refresh();
  }

  /// Whether [name] has work and the app is kept running for it, starting
  /// it now if needed.
  Future<bool> keeps(String name) async =>
      _items.containsKey(name) && await _start();

  Set<String> get _labels {
    final now = _now();
    return {
      for (final i in _items.values)
        if (_visible || now.difference(i.movedAt) < stall) i.label,
    };
  }

  void _refresh() {
    final labels = _labels;
    if (labels.isEmpty) {
      _startTimer?.cancel();
      _startTimer = null;
      if (_running) _stopTimer ??= Timer(linger, () => unawaited(_stop()));
      return;
    }
    _stopTimer?.cancel();
    _stopTimer = null;
    if (_running) {
      final text = labels.join(' · ');
      if (text == _shown) return;
      _shown = text;
      unawaited(_host.update(text).catchError((Object e) {
        _log.fine('notification not updated: $e');
      }));
    } else if (!_refused) {
      _startTimer ??= Timer(startAfter, () => unawaited(_start()));
    }
  }

  Future<bool> _start() {
    if (_running) return Future.value(true);
    return _starting ??= _startHost().whenComplete(() => _starting = null);
  }

  Future<bool> _startHost() async {
    _startTimer?.cancel();
    _startTimer = null;
    final text = _labels.join(' · ');
    var ok = false;
    try {
      ok = await _host.start(text);
    } on Object catch (e) {
      _log.warning('could not start: $e');
    }
    _running = ok;
    _refused = !ok;
    if (!ok) {
      _log.info('Android did not let the work go on in the background');
      return false;
    }
    _shown = text;
    _check?.cancel();
    _check = Timer.periodic(checkEvery, (_) => _refresh());
    _refresh(); // the work may have ended meanwhile
    return true;
  }

  Future<void> _stop() async {
    _ended();
    try {
      await _host.stop();
    } on Object catch (e) {
      _log.info('could not stop: $e');
    }
  }

  void _stoppedByAndroid() {
    _log.info('Android ended the work in the background');
    _refused = true;
    _ended();
  }

  void _ended() {
    _running = false;
    _shown = null;
    _stopTimer?.cancel();
    _stopTimer = null;
    _check?.cancel();
    _check = null;
    onEnded?.call();
  }

  void dispose() {
    _startTimer?.cancel();
    _stopTimer?.cancel();
    _check?.cancel();
  }
}

class _Item {
  _Item(this.label, this.progress, this.movedAt);
  final String label;
  final Object? progress;
  DateTime movedAt;
}
