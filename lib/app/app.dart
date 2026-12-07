import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'router.dart';

class SnyByApp extends StatefulWidget {
  const SnyByApp({super.key, this.router});

  /// Injectable for tests.
  final GoRouter? router;

  @override
  State<SnyByApp> createState() => _SnyByAppState();
}

class _SnyByAppState extends State<SnyByApp> {
  late final GoRouter _router = widget.router ?? buildRouter();

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'SnyBy',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.teal,
          brightness: Brightness.dark,
          useMaterial3: true),
      routerConfig: _router,
    );
  }
}
