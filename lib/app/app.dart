import 'package:material_ui/material_ui.dart';

class SnyByApp extends StatelessWidget {
  const SnyByApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SnyBy',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.teal,
          brightness: Brightness.dark,
          useMaterial3: true),
      home: Scaffold(appBar: AppBar(title: const Text('SnyBy'))),
    );
  }
}
