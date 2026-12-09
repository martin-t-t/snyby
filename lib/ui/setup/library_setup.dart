import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/theme.dart';
import '../../core/library_location.dart';
import '../../data/db/database.dart';
import '../../library/library_move.dart';
import '../widgets/uv_widgets.dart';

/// Moves SnyBy's files from one folder to the music folder (progress:
/// files done, total).
typedef LibraryMover = Future<void> Function(
    String from, String to, void Function(int done, int total) onProgress);

/// Windows, before the library opens: asks for the music folder the first
/// time, and moves SnyBy's files when the folder changed (Settings ›
/// Library folder). Returns when the library can open.
Future<void> runLibrarySetupIfNeeded(String appSupport) async {
  final location = LibraryLocation(appSupport);
  final setting = await location.read();
  if (setting.chosen && setting.moveFrom == null) return;
  // The move needs the index (names come from the tracks): the database
  // opens for it alone, before the app does.
  Future<void> mover(String from, String to,
      void Function(int done, int total) onProgress) async {
    final db = AppDatabase.file(File(p.join(appSupport, 'snyby.db')));
    try {
      await moveLibrary(
          db: db,
          from: from,
          to: to,
          journal: File(p.join(appSupport, 'library_move.journal')),
          onProgress: onProgress);
    } finally {
      await db.close();
    }
  }

  final done = Completer<void>();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildUltravioletTheme(),
    darkTheme: buildUltravioletTheme(),
    themeMode: ThemeMode.dark,
    home: LibrarySetupPage(
      location: location,
      initial: setting,
      onDone: done.complete,
      moveToMusicFolder: mover,
    ),
  ));
  await done.future;
}

class LibrarySetupPage extends StatefulWidget {
  const LibrarySetupPage({
    super.key,
    required this.location,
    required this.initial,
    required this.onDone,
    this.pickFolder,
    this.moveToMusicFolder,
  });

  final LibraryLocation location;
  final LibrarySetting initial;
  final VoidCallback onDone;

  /// The folder picker (a fake in tests).
  final Future<String?> Function()? pickFolder;

  /// Moves SnyBy's files into a music folder ([LibrarySetting.musicFolder])
  /// using the index. Without it (and for folders chosen before the music
  /// folder existed) the `objects` folder moves as is ([moveStore]).
  final LibraryMover? moveToMusicFolder;

  @override
  State<LibrarySetupPage> createState() => _LibrarySetupPageState();
}

class _LibrarySetupPageState extends State<LibrarySetupPage> {
  late String _folder = LibraryLocation.defaultMusicFolder();
  String? _error;
  bool _moving = false;
  int _done = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    // Settings changed the folder: move straight away.
    final from = widget.initial.moveFrom;
    final root = widget.initial.root;
    if (from != null && root != null) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _move(from, root, musicFolder: widget.initial.musicFolder));
    }
  }

  Future<void> _choose() async {
    final picked = await (widget.pickFolder ??
        () async => (await FilePicker.pickDirectory(
                dialogTitle: 'Choose your music folder'))
            ?.toFilePath())();
    if (picked == null || !mounted) return;
    setState(() {
      _folder = picked;
      _error = null;
    });
  }

  Future<void> _confirm() async {
    final error = await checkLibraryFolder(_folder);
    if (!mounted) return;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    // Music already in the old default folder (SnyBy before 0.4.1) moves.
    final old = LibraryLocation.defaultRoot();
    final hasOld = !p.equals(p.normalize(old), p.normalize(_folder)) &&
        await Directory(p.join(old, 'objects')).exists();
    await widget.location.write(LibrarySetting(
        root: _folder, moveFrom: hasOld ? old : null, musicFolder: true));
    if (hasOld) {
      await _move(old, _folder, musicFolder: true);
    } else {
      widget.onDone();
    }
  }

  Future<void> _move(String from, String to, {required bool musicFolder}) async {
    setState(() {
      _moving = true;
      _error = null;
    });
    void progress(int done, int total) {
      if (mounted) {
        setState(() {
          _done = done;
          _total = total;
        });
      }
    }

    try {
      final mover = widget.moveToMusicFolder;
      if (musicFolder && mover != null) {
        await mover(from, to, progress);
      } else {
        await moveStore(from, to, onProgress: progress);
      }
      await widget.location
          .write(LibrarySetting(root: to, musicFolder: musicFolder));
      widget.onDone();
    } on Object catch (e) {
      // Nothing is lost: the move resumes at the next start or on retry.
      if (mounted) {
        setState(() {
          _moving = false;
          _error = 'Moving your music stopped: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final from = widget.initial.moveFrom;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: UvCard(gap: 12, children: [
              const SectionTitle('Where is your music?', size: 20),
              if (_moving) ...[
                MutedText(
                    _total == 0
                        ? 'Moving your music…'
                        : 'Moving your music… $_done of $_total files',
                    size: 14),
                LinearProgressIndicator(
                    value: _total == 0 ? null : _done / _total),
                const MutedText(
                    'Keep SnyBy open. If it stops, it carries on next time.',
                    size: 12),
              ] else ...[
                const MutedText(
                    'SnyBy plays the songs in this folder and all its '
                    'subfolders, where they are. Songs you import, download '
                    'or get from your other devices are saved here too, '
                    'sorted by artist and album. You can change it later in '
                    'Settings › Library folder.',
                    size: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: Uv.tint, borderRadius: BorderRadius.circular(10)),
                  child: Text(widget.initial.root ?? _folder,
                      style: const TextStyle(fontSize: 14, color: Uv.text)),
                ),
                if (_error != null)
                  Text(_error!,
                      style: const TextStyle(fontSize: 13, color: Colors.redAccent)),
                Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                  if (from == null)
                    OutlinedButton(
                        onPressed: _choose,
                        child: const Text('Choose another folder…')),
                  FilledButton(
                    onPressed: from == null
                        ? _confirm
                        : () => _move(from, widget.initial.root!,
                            musicFolder: widget.initial.musicFolder),
                    child: Text(from == null ? 'Use this folder' : 'Try again'),
                  ),
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
