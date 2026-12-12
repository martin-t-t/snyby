import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/db/open_database.dart';
import '../widgets/uv_widgets.dart';

final _log = Logger('database');

/// Opens the library database in [appSupport]. When it cannot open (a
/// damaged or locked file, a failed upgrade), shows [DatabaseRecoveryPage]
/// instead of a blank window, and returns once a database is open.
Future<AppDatabase> openDatabaseOrRecover(String appSupport) async {
  final file = File(p.join(appSupport, 'snyby.db'));
  try {
    return await openAppDatabase(file);
  } on Object catch (e, st) {
    _log.severe('the database cannot open', e, st);
    final done = Completer<AppDatabase>();
    runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildUltravioletTheme(),
      darkTheme: buildUltravioletTheme(),
      themeMode: ThemeMode.dark,
      home: DatabaseRecoveryPage(
        file: file,
        error: e,
        onOpened: (db) {
          if (!done.isCompleted) done.complete(db);
        },
      ),
    ));
    return done.future;
  }
}

/// The database did not open: says so, and offers to try again or to start
/// with a new one (the old one is kept aside, never deleted).
class DatabaseRecoveryPage extends StatefulWidget {
  const DatabaseRecoveryPage({
    super.key,
    required this.file,
    required this.error,
    required this.onOpened,
    this.open = openAppDatabase,
    this.setAside = setAsideDatabase,
  });

  final File file;

  /// Why it did not open.
  final Object error;
  final void Function(AppDatabase db) onOpened;

  /// Opens the database (a fake in tests).
  final Future<AppDatabase> Function(File file) open;

  /// Renames the database out of the way; returns its new path.
  final Future<String> Function(File file) setAside;

  @override
  State<DatabaseRecoveryPage> createState() => _DatabaseRecoveryPageState();
}

class _DatabaseRecoveryPageState extends State<DatabaseRecoveryPage> {
  late Object _error = widget.error;
  bool _busy = false;
  bool _opened = false;

  Future<void> _run(Future<void> Function() step) async {
    if (_busy || _opened) return;
    setState(() => _busy = true);
    try {
      await step();
    } on Object catch (e, st) {
      _log.warning('the database still cannot open', e, st);
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted && !_opened) setState(() => _busy = false);
    }
  }

  Future<void> _open() async {
    final db = await widget.open(widget.file);
    _opened = true;
    widget.onOpened(db);
  }

  Future<void> _tryAgain() => _run(_open);

  Future<void> _startNew() => _run(() async {
        final aside = await widget.setAside(widget.file);
        _log.warning('database put aside as $aside; starting a new one');
        await _open();
      });

  @override
  Widget build(BuildContext context) {
    final name = p.basename(widget.file.path);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: UvCard(gap: 12, children: [
              const SectionTitle('SnyBy cannot open its library', size: 20),
              const MutedText(
                  'The library database (songs, playlists, play counts) did '
                  'not open. Your music files are not touched.',
                  size: 14),
              Text('$_error',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 12, color: Colors.redAccent)),
              MutedText(
                  'If another SnyBy is open, close it, then try again. '
                  'Else start with a new database: the old one is kept as '
                  '$name.broken-…, and your library comes back from the '
                  'music folder and from your paired devices (you may '
                  'have to pair them again).',
                  size: 13),
              Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                        onPressed: _busy ? null : _startNew,
                        child: const Text('Start with a new database')),
                    FilledButton(
                        onPressed: _busy ? null : _tryAgain,
                        child: const Text('Try again')),
                  ]),
            ]),
          ),
        ),
      ),
    );
  }
}
