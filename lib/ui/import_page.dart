import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../library/importer.dart';
import '../providers.dart';

final _rootsProvider = FutureProvider.autoDispose<List<String>>(
    (ref) => ref.watch(servicesProvider).importRoots());

class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  bool _busy = false;
  ImportProgress? _progress;
  final _results = <ImportResult>[];

  Future<void> _run(Stream<ImportProgress> s) async {
    setState(() {
      _busy = true;
      _results.clear();
      _progress = null;
    });
    try {
      await for (final p in s) {
        setState(() {
          _progress = p;
          if (p.last != null) _results.add(p.last!);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addFolder(ImportMode mode) async {
    final dir = (await FilePicker.pickDirectory(dialogTitle: 'Choose a music folder'))
        ?.toFilePath();
    if (dir == null) return;
    final s = ref.read(servicesProvider);
    if (mode == ImportMode.reference) {
      await s.addImportRoot(dir);
      ref.invalidate(_rootsProvider);
    }
    await _run(s.importer.importFolder(dir, mode: mode, origin: ImportOrigin.userImport));
  }

  Future<void> _rescan(String root) =>
      _run(ref.read(servicesProvider).importer.importFolder(root));

  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles(dialogTitle: 'Choose audio files', type: FileType.audio);
    final paths = [for (final f in files) if (f.path != null) f.path!];
    if (paths.isEmpty) return;
    final importer = ref.read(servicesProvider).importer;
    await _run(() async* {
      var i = 0;
      for (final path in paths) {
        final r = await importer.importFile(path);
        yield ImportProgress(++i, paths.length, r);
      }
    }());
  }

  Future<void> _scanInbox() async {
    final s = ref.read(servicesProvider);
    await _run(() async* {
      final results = await s.importer.scanInbox(s.paths.inbox);
      var i = 0;
      for (final r in results) {
        yield ImportProgress(++i, results.length, r);
      }
      if (results.isEmpty) yield const ImportProgress(0, 0, null);
    }());
  }

  @override
  Widget build(BuildContext context) {
    final roots = ref.watch(_rootsProvider).value ?? [];
    int count(ImportStatus st) => _results.where((r) => r.status == st).length;
    final failed = _results.where((r) => r.status == ImportStatus.failed).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Import')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (Platform.isWindows) ...[
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => _addFolder(ImportMode.reference),
              icon: const Icon(Icons.create_new_folder_outlined),
              label: const Text('Add folder (keep files in place)'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _addFolder(ImportMode.copy),
              icon: const Icon(Icons.copy),
              label: const Text('Copy folder into library'),
            ),
          ]),
          const SizedBox(height: 16),
          Text('Referenced folders', style: Theme.of(context).textTheme.titleMedium),
          if (roots.isEmpty) const ListTile(title: Text('None yet')),
          for (final r in roots)
            ListTile(
              leading: const Icon(Icons.folder),
              title: Text(r),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                    tooltip: 'Rescan',
                    icon: const Icon(Icons.refresh),
                    onPressed: _busy ? null : () => _rescan(r)),
                IconButton(
                    tooltip: 'Stop watching this folder',
                    icon: const Icon(Icons.close),
                    onPressed: () async {
                      await ref.read(servicesProvider).removeImportRoot(r);
                      ref.invalidate(_rootsProvider);
                    }),
              ]),
            ),
        ] else ...[
          FilledButton.icon(
            onPressed: _busy ? null : _pickFiles,
            icon: const Icon(Icons.audio_file),
            label: const Text('Import files…'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _scanInbox,
            icon: const Icon(Icons.inbox),
            label: const Text('Scan inbox (Files › SnyBy › Inbox)'),
          ),
        ],
        const SizedBox(height: 24),
        if (_progress != null) ...[
          LinearProgressIndicator(
              value: _progress!.total == 0 ? (_busy ? null : 1) : _progress!.processed / _progress!.total),
          const SizedBox(height: 8),
          Text('${_progress!.processed} / ${_progress!.total} processed — '
              '${count(ImportStatus.imported) + count(ImportStatus.revived)} imported, '
              '${count(ImportStatus.duplicate)} duplicates, '
              '${count(ImportStatus.skipped)} skipped, ${failed.length} failed'),
          for (final f in failed.take(50))
            ListTile(
              dense: true,
              leading: const Icon(Icons.error_outline),
              title: Text(f.path, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(f.reason ?? ''),
            ),
        ],
      ]),
    );
  }
}
