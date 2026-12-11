import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/theme.dart';
import '../../core/library_location.dart';
import '../../data/db/database.dart';
import '../../library/content_store.dart';
import '../widgets/uv_widgets.dart';

/// Windows, before the library opens: asks where to keep the music the
/// first time, and moves the files when the folder changed (Settings ›
/// Library folder). Returns when the library can open.
Future<void> runLibrarySetupIfNeeded(String appSupport) async {
  final location = LibraryLocation(appSupport);
  final setting = await location.read();
  if (setting.chosen && setting.moveFrom == null) return;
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
  });

  final LibraryLocation location;
  final LibrarySetting initial;
  final VoidCallback onDone;

  /// The folder picker (a fake in tests).
  final Future<String?> Function()? pickFolder;

  @override
  State<LibrarySetupPage> createState() => _LibrarySetupPageState();
}

class _LibrarySetupPageState extends State<LibrarySetupPage> {
  late String _folder = LibraryLocation.defaultRoot();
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
      WidgetsBinding.instance.addPostFrameCallback((_) => _move(from, root));
    }
  }

  Future<void> _choose() async {
    final picked = await (widget.pickFolder ??
        () async => (await FilePicker.pickDirectory(
                dialogTitle: 'Where should SnyBy keep your music?'))
            ?.toFilePath())();
    if (picked == null || !mounted) return;
    setState(() {
      _folder = libraryFolderIn(picked);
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
    await widget.location
        .write(LibrarySetting(root: _folder, moveFrom: hasOld ? old : null));
    if (hasOld) {
      await _move(old, _folder);
    } else {
      widget.onDone();
    }
  }

  Future<void> _move(String from, String to) async {
    setState(() {
      _moving = true;
      _error = null;
    });
    // The library's own files: the database knows which files of the old
    // folder SnyBy saved (the user's own music there stays).
    final dbFile = File(p.join(widget.location.appSupport, 'snyby.db'));
    var db = await dbFile.exists() ? AppDatabase.file(dbFile) : null;
    try {
      final owned = db == null ? <String>[] : await storeFilePaths(db);
      final renamed = <String, String>{};
      await moveStore(from, to, owned: owned, renamed: renamed,
          onProgress: (done, total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      });
      if (db != null) {
        await renameStoreFiles(db, renamed);
        // Closed before the library opens it again.
        await db.close();
        db = null;
      }
      await widget.location.write(LibrarySetting(root: to));
      widget.onDone();
    } on Object catch (e) {
      // Nothing is lost: the move resumes at the next start or on retry.
      if (mounted) {
        setState(() {
          _moving = false;
          _error = 'Moving your music stopped: $e';
        });
      }
    } finally {
      await db?.close();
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
              const SectionTitle('Where should SnyBy keep your music?', size: 20),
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
                    'Pick the folder with your music: SnyBy adds what is '
                    'already there, and saves the songs you download or '
                    'import in it, as Artist › Album › 01 Title. You can '
                    'change it later in Settings › Library folder.',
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
                        : () => _move(from, widget.initial.root!),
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
