import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/ui/window_frame.dart';
import 'package:window_manager/window_manager.dart';

/// A window that records what full screen asks of it.
class _FakeWindow extends FullscreenWindow {
  _FakeWindow({this.maximized = false});

  bool maximized;
  bool full = false;
  bool onTop = false;
  Rect bounds = const Rect.fromLTWH(100, 80, 1200, 700);
  final calls = <String>[];
  final listeners = <WindowListener>[];

  @override
  Future<bool> isMaximized() async => maximized;
  @override
  Future<void> maximize() async {
    calls.add('maximize');
    maximized = true;
  }

  @override
  Future<void> unmaximize() async {
    calls.add('unmaximize');
    maximized = false;
  }

  @override
  Future<Rect> getBounds() async => bounds;
  @override
  Future<void> setBounds(Rect b) async {
    calls.add('setBounds');
    bounds = b;
  }

  @override
  Future<void> setFullScreen(bool on) async {
    calls.add('setFullScreen($on)');
    full = on;
    if (on) bounds = const Rect.fromLTWH(0, 0, 1920, 1080);
  }

  @override
  Future<bool> isAlwaysOnTop() async => onTop;
  @override
  Future<void> setAlwaysOnTop(bool on) async {
    calls.add('setAlwaysOnTop($on)');
    onTop = on;
  }

  @override
  Future<void> focus() async => calls.add('focus');
  @override
  Future<void> restoreTitleBar() async => calls.add('restoreTitleBar');
  @override
  void addListener(WindowListener listener) => listeners.add(listener);
  @override
  void removeListener(WindowListener listener) => listeners.remove(listener);
}

void main() {
  late FullscreenWindow real;
  setUp(() => real = WindowFrame.window);
  tearDown(() async {
    await WindowFrame.setFullscreen(false);
    WindowFrame.window = real;
  });

  test('a maximised window is restored, then covers the screen', () async {
    final w = _FakeWindow(maximized: true);
    WindowFrame.window = w;
    await WindowFrame.setFullscreen(true);
    expect(WindowFrame.fullscreen.value, isTrue);
    expect(w.full, isTrue);
    expect(w.maximized, isFalse);
    expect(w.onTop, isTrue, reason: 'over the taskbar');
    expect(w.calls.indexOf('unmaximize'),
        lessThan(w.calls.indexOf('setFullScreen(true)')));

    await WindowFrame.setFullscreen(false);
    expect(WindowFrame.fullscreen.value, isFalse);
    expect(w.full, isFalse);
    expect(w.maximized, isTrue, reason: 'maximised again, as before');
    expect(w.onTop, isFalse);
    expect(w.listeners, isEmpty);
  });

  test('a window of its own size gets its size and place back', () async {
    final w = _FakeWindow();
    WindowFrame.window = w;
    await WindowFrame.setFullscreen(true);
    expect(w.calls, isNot(contains('unmaximize')));
    expect(w.bounds, const Rect.fromLTWH(0, 0, 1920, 1080));

    await WindowFrame.setFullscreen(false);
    expect(w.bounds, const Rect.fromLTWH(100, 80, 1200, 700));
    expect(w.maximized, isFalse);
  });

  test('switching to another app lets it over the full screen', () async {
    final w = _FakeWindow();
    WindowFrame.window = w;
    await WindowFrame.setFullscreen(true);
    expect(w.listeners, hasLength(1));
    w.listeners.single.onWindowBlur();
    await Future<void>.delayed(Duration.zero);
    expect(w.onTop, isFalse);
    w.listeners.single.onWindowFocus();
    await Future<void>.delayed(Duration.zero);
    expect(w.onTop, isTrue);
  });

  test('toggles run in order', () async {
    final w = _FakeWindow(maximized: true);
    WindowFrame.window = w;
    final a = WindowFrame.setFullscreen(true);
    final b = WindowFrame.setFullscreen(false);
    await Future.wait([a, b]);
    expect(WindowFrame.fullscreen.value, isFalse);
    expect(w.maximized, isTrue);
    expect(w.calls.where((c) => c.startsWith('setFullScreen')),
        ['setFullScreen(true)', 'setFullScreen(false)']);
  });
}
