import 'dart:async';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../app/theme.dart';
import '../core/device_kind.dart';

final _log = Logger('window');

/// SnyBy's own title bar on Windows, in place of the system one: the whole
/// bar drags the window (double-click maximizes), with minimize, maximize
/// and close at the right. Close does what the system button did (to the
/// tray when that is on).
class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.child});

  final Widget child;

  /// Set once the system title bar is hidden ([hideSystemTitleBar]).
  static bool enabled = false;

  /// Full screen (the episode player): the title bar is hidden, and the
  /// window covers the whole screen, taskbar included.
  static final fullscreen = ValueNotifier(false);

  /// A video fills the window: the shell hides its sidebar, bars and
  /// players (0.7.8).
  static final immersive = ValueNotifier(false);

  /// The window full screen works on; a fake in tests.
  @visibleForTesting
  static FullscreenWindow window = const _ManagedWindow();

  static ({bool maximized, Rect bounds, bool onTop})? _before;
  static Future<void> _pending = Future<void>.value();
  static final _keeper = _FullscreenKeeper();

  /// Puts the window in or out of full screen. Calls run one after the
  /// other; leaving puts the window back as it was (maximised, or its
  /// size and place).
  static Future<void> setFullscreen(bool on) =>
      _pending = _pending.then((_) => _setFullscreen(on));

  static Future<void> _setFullscreen(bool on) async {
    if (fullscreen.value == on) return;
    // Phones: landscape, without the status bar (0.7.8).
    if (DeviceKind.isPhone) {
      await SystemChrome.setEnabledSystemUIMode(
          on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(on
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight
            ]
          : const []);
      fullscreen.value = on;
      return;
    }
    try {
      if (on) {
        await _enter();
      } else {
        await _leave();
      }
    } on Object catch (e) {
      _log.warning('full screen unavailable: $e');
    }
  }

  /// window_manager keeps a maximised window maximised in full screen (its
  /// style, with the hidden title bar, and Windows keeps the taskbar over
  /// it): the window is restored first, then made frameless over the whole
  /// monitor, and kept on top of the taskbar while it has the focus.
  static Future<void> _enter() async {
    final w = window;
    final maximized = await w.isMaximized();
    _before = (
      maximized: maximized,
      bounds: await w.getBounds(),
      onTop: await w.isAlwaysOnTop(),
    );
    if (maximized) {
      await w.unmaximize();
      // Windows restores it a moment later (a posted message).
      for (var i = 0; i < 25 && await w.isMaximized(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
    await w.setFullScreen(true);
    fullscreen.value = true;
    w.addListener(_keeper);
    await w.focus();
    await w.setAlwaysOnTop(true);
  }

  static Future<void> _leave() async {
    final w = window;
    w.removeListener(_keeper);
    await w.setFullScreen(false);
    fullscreen.value = false;
    final before = _before;
    _before = null;
    await w.setAlwaysOnTop(before?.onTop ?? false);
    if (enabled) await w.restoreTitleBar();
    if (before == null) return;
    if (before.maximized) {
      await w.maximize();
    } else {
      await w.setBounds(before.bounds);
    }
  }

  static const height = 32.0;

  /// Hides Windows' title bar; on failure the system one simply stays.
  static Future<void> hideSystemTitleBar() async {
    try {
      await windowManager.ensureInitialized();
      await const _ManagedWindow().restoreTitleBar();
      enabled = true;
    } on Object catch (e, st) {
      _log.warning('custom title bar unavailable; keeping the system one',
          e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return ValueListenableBuilder(
      valueListenable: fullscreen,
      builder: (_, full, child) => Column(children: [
        if (!full) const TitleBar(),
        Expanded(child: child!),
      ]),
      child: child,
    );
  }
}

/// What full screen needs from the window.
abstract class FullscreenWindow {
  const FullscreenWindow();
  Future<bool> isMaximized();
  Future<void> maximize();
  Future<void> unmaximize();
  Future<Rect> getBounds();
  Future<void> setBounds(Rect bounds);
  Future<void> setFullScreen(bool on);
  Future<bool> isAlwaysOnTop();
  Future<void> setAlwaysOnTop(bool on);
  Future<void> focus();

  /// SnyBy's own title bar again: the system one hidden.
  Future<void> restoreTitleBar();
  void addListener(WindowListener listener);
  void removeListener(WindowListener listener);
}

class _ManagedWindow extends FullscreenWindow {
  const _ManagedWindow();
  @override
  Future<bool> isMaximized() => windowManager.isMaximized();
  @override
  Future<void> maximize() => windowManager.maximize();
  @override
  Future<void> unmaximize() => windowManager.unmaximize();
  @override
  Future<Rect> getBounds() => windowManager.getBounds();
  @override
  Future<void> setBounds(Rect bounds) => windowManager.setBounds(bounds);
  @override
  Future<void> setFullScreen(bool on) => windowManager.setFullScreen(on);
  @override
  Future<bool> isAlwaysOnTop() => windowManager.isAlwaysOnTop();
  @override
  Future<void> setAlwaysOnTop(bool on) => windowManager.setAlwaysOnTop(on);
  @override
  Future<void> focus() => windowManager.focus();
  @override
  Future<void> restoreTitleBar() => windowManager
      .setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
  @override
  void addListener(WindowListener listener) =>
      windowManager.addListener(listener);
  @override
  void removeListener(WindowListener listener) =>
      windowManager.removeListener(listener);
}

/// In full screen, the window stays over the taskbar while it has the
/// focus, and lets other windows over it when you switch to them.
class _FullscreenKeeper with WindowListener {
  @override
  void onWindowFocus() {
    if (WindowFrame.fullscreen.value) {
      unawaited(_onTop(true));
    }
  }

  @override
  void onWindowBlur() {
    if (WindowFrame.fullscreen.value) {
      unawaited(_onTop(false));
    }
  }

  static Future<void> _onTop(bool on) async {
    try {
      await WindowFrame.window.setAlwaysOnTop(on);
    } on Object catch (e) {
      _log.fine('always on top: $e');
    }
  }
}

class TitleBar extends StatefulWidget {
  const TitleBar({super.key});

  @override
  State<TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<TitleBar> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(windowManager.isMaximized().then((m) {
      if (mounted) setState(() => _maximized = m);
    }));
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Uv.surface,
      child: Container(
        height: WindowFrame.height,
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Uv.border))),
        child: Row(children: [
          const Expanded(child: DragToMoveArea(child: SizedBox.expand())),
          _CaptionButton(
            tooltip: 'Minimize',
            icon: Icons.remove_rounded,
            onPressed: () => unawaited(windowManager.minimize()),
          ),
          _CaptionButton(
            tooltip: _maximized ? 'Restore' : 'Maximize',
            icon: _maximized
                ? Icons.filter_none_rounded
                : Icons.crop_square_rounded,
            iconSize: _maximized ? 13 : 15,
            onPressed: () => unawaited(_maximized
                ? windowManager.unmaximize()
                : windowManager.maximize()),
          ),
          _CaptionButton(
            tooltip: 'Close',
            icon: Icons.close_rounded,
            danger: true,
            onPressed: () => unawaited(windowManager.close()),
          ),
        ]),
      ),
    );
  }
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton(
      {required this.tooltip,
      required this.icon,
      required this.onPressed,
      this.iconSize = 16,
      this.danger = false});

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final double iconSize;

  /// Close: red on hover, as in Windows.
  final bool danger;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final active = _hover || _down;
    final bg = !active
        ? Colors.transparent
        : widget.danger
            ? const Color(0xFFE81123).withValues(alpha: _down ? 0.8 : 1)
            : Uv.text.withValues(alpha: _down ? 0.14 : 0.08);
    final fg = active && widget.danger ? Colors.white : Uv.muted;
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: widget.onPressed,
          child: Container(
            width: 46,
            height: WindowFrame.height,
            color: bg,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: widget.iconSize, color: fg),
          ),
        ),
      ),
    );
  }
}
