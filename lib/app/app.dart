import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/widgets/focus_ring.dart';
import '../ui/window_frame.dart';
import 'router.dart';
import 'theme.dart';

class SnyByApp extends StatefulWidget {
  const SnyByApp({super.key, this.router});

  /// Injectable for tests.
  final GoRouter? router;

  @override
  State<SnyByApp> createState() => _SnyByAppState();
}

class _SnyByAppState extends State<SnyByApp> {
  late final GoRouter _router = widget.router ?? buildRouter();
  final ThemeData _theme = buildUltravioletTheme();

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'SnyBy',
      debugShowCheckedModeBanner: false,
      theme: _theme,
      darkTheme: _theme,
      themeMode: ThemeMode.dark,
      routerConfig: _router,
      // SnyBy's own title bar on Windows (nothing elsewhere), and the
      // focus ring for D-pads and keyboards (0.9).
      builder: (context, child) => WindowFrame(
          child: FocusRing(
              child: CallbackShortcuts(bindings: {
        // A handheld's B (the AYN Thor, a game controller) goes back, as
        // Android's back does: Flutter keeps the key, so Android never
        // turns it into "back" itself. Nothing at a part's first page: B
        // does not quit SnyBy. A page's own B (the episode player) wins.
        const SingleActivator(LogicalKeyboardKey.gameButtonB): () {
          if (_router.canPop()) unawaited(_router.routerDelegate.popRoute());
        },
      }, child: child!))),
    );
  }
}
