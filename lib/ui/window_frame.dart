import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../app/theme.dart';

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

  /// Full screen (the episode player): the title bar is hidden.
  static final fullscreen = ValueNotifier(false);

  /// A video fills the window: the shell hides its sidebar, bars and
  /// players (0.7.8).
  static final immersive = ValueNotifier(false);

  /// Puts the window in or out of full screen.
  static Future<void> setFullscreen(bool on) async {
    if (fullscreen.value == on) return;
    // The iPhone: landscape, without the status bar (0.7.8).
    if (Platform.isIOS) {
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
      await windowManager.setFullScreen(on);
      fullscreen.value = on;
    } on Object catch (e) {
      _log.warning('full screen unavailable: $e');
    }
  }

  static const height = 32.0;

  /// Hides Windows' title bar; on failure the system one simply stays.
  static Future<void> hideSystemTitleBar() async {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden,
          windowButtonVisibility: false);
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
