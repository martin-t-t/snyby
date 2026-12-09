import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/theme.dart';
import '../library/importer.dart';
import '../library/music_folder_scan.dart';
import '../providers.dart';
import 'widgets/uv_widgets.dart';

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
  // Running totals: recounting every result on each progress event slowed
  // big imports down.
  final _counts = <ImportStatus, int>{};
  final _failed = <ImportResult>[];

  Future<void> _run(Stream<ImportProgress> s) async {
    setState(() {
      _busy = true;
      _counts.clear();
      _failed.clear();
      _progress = null;
    });
    try {
      await for (final p in s) {
        // Keep reading after the page closes, so the import finishes.
        final r = p.last;
        if (r != null) {
          _counts.update(r.status, (n) => n + 1, ifAbsent: () => 1);
          if (r.status == ImportStatus.failed) _failed.add(r);
        }
        if (mounted) setState(() => _progress = p);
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
    final music = s.musicScan;
    if (mode == ImportMode.reference &&
        music != null &&
        p.equals(p.normalize(dir), p.normalize(music.root))) {
      // The music folder is scanned already.
      await music.run();
      return;
    }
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
    int count(ImportStatus st) => _counts[st] ?? 0;
    final failed = _failed;
    final s = ref.watch(servicesProvider);
    final wide = isWide(context);
    final pad = pagePadding(context);

    final Widget sources;
    if (Platform.isWindows) {
      sources = _twoUp(wide, [
        _SourceCard(
          icon: Icons.folder_outlined,
          title: 'Add a folder',
          text: 'Files stay where they are. SnyBy remembers the folder and '
              'picks up changes when you rescan.',
          button: FilledButton.icon(
            onPressed: _busy ? null : () => _addFolder(ImportMode.reference),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Choose folder'),
          ),
        ),
        _SourceCard(
          icon: Icons.download_rounded,
          title: 'Copy into library',
          text: s.musicScan != null
              ? 'Files are copied into your music folder, sorted by artist '
                  'and album, so they stay available even if the original '
                  'folder moves.'
              : 'Files are copied into the SnyBy library folder, so they '
                  'stay available even if the original folder moves.',
          button: OutlinedButton.icon(
            onPressed: _busy ? null : () => _addFolder(ImportMode.copy),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Choose folder'),
          ),
        ),
      ]);
    } else {
      sources = _twoUp(wide, [
        _SourceCard(
          icon: Icons.audio_file_outlined,
          title: 'Import files',
          text: 'Pick songs from the Files app. They are copied into SnyBy '
              'and play offline.',
          button: FilledButton.icon(
            onPressed: _busy ? null : _pickFiles,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Choose files'),
          ),
        ),
        _SourceCard(
          icon: Icons.inbox_outlined,
          title: 'Scan inbox',
          text: 'Drop files into Files › SnyBy › Inbox, then scan to add '
              'them to your library.',
          button: OutlinedButton.icon(
            onPressed: _busy ? null : _scanInbox,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Scan inbox'),
          ),
        ),
      ]);
    }

    final p = _progress;
    final imported = count(ImportStatus.imported) + count(ImportStatus.revived);
    Widget stat(int n, String label, {Color color = Uv.text}) => Text.rich(
          TextSpan(children: [
            TextSpan(
                text: '$n',
                style: TextStyle(fontWeight: FontWeight.w700, color: color)),
            TextSpan(text: ' $label'),
          ]),
          style: const TextStyle(fontSize: 13, color: Uv.muted),
        );

    return Scaffold(
      body: ListView(padding: pad, children: [
        const PageTitle('Import'),
        const SizedBox(height: 16),
        if (ref.watch(downloadsProvider) != null) ...[
          _SourceCard(
            icon: Icons.link_rounded,
            title: 'Import from a link',
            text: 'A playlist, album or song from Spotify, Deezer, YouTube '
                'Music, Bandcamp or SoundCloud, or a CSV file. SnyBy finds '
                'each song and downloads it.',
            button: FilledButton.icon(
              onPressed: () => context.push('/import/link'),
              icon: const Icon(Icons.link_rounded, size: 18),
              label: const Text('Paste a link'),
            ),
          ),
          const SizedBox(height: 16),
        ],
        sources,
        if (p != null) ...[
          const SizedBox(height: 16),
          UvCard(gap: 10, children: [
            Row(children: [
              Expanded(
                  child: SectionTitle(_busy ? 'Importing…' : 'Import finished')),
              MutedText(p.total == 0 ? '' : '${p.processed} / ${p.total}'),
            ]),
            LinearProgressIndicator(
              minHeight: 6,
              borderRadius: BorderRadius.circular(6),
              value: p.total == 0 ? (_busy ? null : 1) : p.processed / p.total,
            ),
            Wrap(spacing: 24, runSpacing: 4, children: [
              stat(imported, 'imported'),
              stat(count(ImportStatus.duplicate), 'duplicates'),
              stat(count(ImportStatus.skipped), 'skipped'),
              stat(failed.length, 'failed',
                  color: failed.isEmpty ? Uv.text : Uv.error),
            ]),
            for (final f in failed.take(50))
              Row(children: [
                Expanded(
                    child: Text(f.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13))),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(f.reason ?? 'Failed',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Uv.error)),
                ),
              ]),
          ]),
        ],
        if (s.musicScan case final music?) ...[
          const SizedBox(height: 24),
          const SectionTitle('Music folder'),
          const SizedBox(height: 8),
          MusicFolderRow(scan: music),
        ],
        if (Platform.isWindows) ...[
          const SizedBox(height: 24),
          const SectionTitle('Referenced folders'),
          const SizedBox(height: 8),
          if (roots.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: MutedText('No folders yet. Add one above.'),
            ),
          for (final r in roots)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Uv.border))),
              child: Row(children: [
                const Icon(Icons.folder_outlined, color: Uv.muted, size: 20),
                const SizedBox(width: 14),
                Expanded(
                    child: Text(r,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w500))),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14)),
                  onPressed: _busy ? null : () => _rescan(r),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Rescan'),
                ),
                IconButton(
                    tooltip: 'Stop watching this folder',
                    color: Uv.muted,
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () async {
                      await ref.read(servicesProvider).removeImportRoot(r);
                      ref.invalidate(_rootsProvider);
                    }),
              ]),
            ),
        ],
      ]),
    );
  }
}

/// Two cards side by side on desktop, stacked on phone.
Widget _twoUp(bool wide, List<Widget> cards) => wide
    ? IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: cards[0]),
          const SizedBox(width: 16),
          Expanded(child: cards[1]),
        ]),
      )
    : Column(children: [cards[0], const SizedBox(height: 12), cards[1]]);

class _SourceCard extends StatelessWidget {
  const _SourceCard(
      {required this.icon,
      required this.title,
      required this.text,
      required this.button});

  final IconData icon;
  final String title;
  final String text;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    return UvCard(children: [
      Align(
          alignment: Alignment.centerLeft,
          child: Icon(icon, color: Uv.accentText, size: 24)),
      SectionTitle(title),
      MutedText(text),
      Align(alignment: Alignment.centerLeft, child: button),
    ]);
  }
}

/// The Windows music folder: its path, the scan's progress and Rescan.
class MusicFolderRow extends StatelessWidget {
  const MusicFolderRow({super.key, required this.scan});

  final MusicFolderScan scan;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MusicScanState>(
      valueListenable: scan.state,
      builder: (context, st, _) {
        final pr = st.progress;
        final String status;
        if (st.running) {
          status = pr == null || pr.total == 0
              ? 'Looking for songs…'
              : 'Adding songs… ${pr.processed} of ${pr.total}';
        } else if (st.error != null) {
          status = 'The scan stopped: ${st.error}';
        } else if (pr != null) {
          status = pr.total == 0
              ? 'Up to date'
              : '${pr.total} new or changed files added';
        } else {
          status = 'Songs in this folder and its subfolders play where they are.';
        }
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Uv.border))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Icon(Icons.library_music_outlined, color: Uv.muted, size: 20),
              const SizedBox(width: 14),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(scan.root,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w500)),
                    MutedText(status, size: 12),
                  ])),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14)),
                onPressed: st.running ? null : scan.run,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Rescan'),
              ),
            ]),
            if (st.running) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
                value: pr == null || pr.total == 0
                    ? null
                    : pr.processed / pr.total,
              ),
            ],
          ]),
        );
      },
    );
  }
}
