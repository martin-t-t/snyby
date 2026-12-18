import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/theme.dart';
import '../../catalog/ytmusic.dart';
import '../../core/device_kind.dart';
import '../../core/ids.dart';
import '../../import/import_service.dart';
import '../../import/sources.dart';
import '../../providers.dart';
import '../search/search_widgets.dart';
import '../widgets/uv_widgets.dart';

enum _Show { all, found, inLibrary, notFound }

/// Import a playlist, album or songs from a link or a CSV file, review the
/// matches, then create the playlist (mockup UV-D-ImportLink).
class ImportLinkPage extends ConsumerStatefulWidget {
  const ImportLinkPage({super.key, this.initialText = ''});
  final String initialText;

  @override
  ConsumerState<ImportLinkPage> createState() => _ImportLinkPageState();
}

class _ImportLinkPageState extends ConsumerState<ImportLinkPage> {
  late final _text = TextEditingController(text: widget.initialText);
  final _name = TextEditingController();
  String? _step; // "Reading…", "Matching 12 of 200…"
  String? _error;
  ImportReview? _review;
  String _suggested = '';
  var _show = _Show.all;

  /// iPhone: "Download on this iPhone" (D6); null = the default for the
  /// import's size.
  bool? _onThisPhone;

  /// Bigger imports download on the PC by default.
  static const bigImport = kBigImport;

  @override
  void initState() {
    super.initState();
    if (widget.initialText.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _read());
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _step = null;
    });
  }

  ImportService get _imports => ref.read(downloadsProvider)!.imports;

  Future<void> _run(Future<SourceList> Function() read) async {
    setState(() {
      _step = 'Reading…';
      _error = null;
      _review = null;
      _onThisPhone = null;
    });
    try {
      final list = await read();
      if (!mounted) return;
      setState(() => _step = 'Finding ${plural(list.length, 'song')} on YouTube Music…');
      final review = await _imports.match(list, onProgress: (done, total) {
        if (mounted) setState(() => _step = 'Finding songs… $done of $total');
      });
      final name = await _imports.uniqueName(list.name);
      if (!mounted) return;
      setState(() {
        _review = review;
        _suggested = name;
        _name.text = name;
        _step = null;
      });
    } on ImportException catch (e) {
      _fail(e.message);
    } on Object catch (e) {
      _fail('Import failed: $e');
    }
  }

  Future<void> _read() => _run(() => _imports.read(_text.text,
      onProgress: (done, total) {
        if (mounted) setState(() => _step = 'Reading songs… $done of $total');
      }));

  Future<void> _csv() async {
    final files = await FilePicker.pickFiles(
        dialogTitle: 'Choose a CSV file',
        type: FileType.custom,
        allowedExtensions: ['csv']);
    final path = files.map((f) => f.path).whereType<String>().firstOrNull;
    if (path == null) return;
    await _run(() async => parseCsv(await File(path).readAsString(),
        name: p.basenameWithoutExtension(path)));
  }

  Future<void> _confirm(ImportReview r) async {
    setState(() => _step = 'Creating the playlist…');
    try {
      final d = ref.read(downloadsProvider)!;
      if (d.mobile && d.canDownload && !_downloadHere(r)) {
        // Before adding, so this iPhone never starts them.
        await d.leaveToOtherDevices([
          for (final i in r.items)
            if (i.match case final m? when !i.skipped)
              wantedIdForSource(m.sourceKey),
        ]);
      }
      final pl = await _imports.confirm(r, name: _name.text.trim());
      if (!mounted) return;
      // The Import tab keeps this page: leave it ready for the next one.
      setState(() {
        _step = null;
        _review = null;
      });
      context.go('/library/playlist/${pl.id}');
    } on Object catch (e) {
      _fail('Import failed: $e');
    }
  }

  bool _downloadHere(ImportReview r) =>
      _onThisPhone ?? r.toDownload <= bigImport;

  Future<void> _search(ReviewItem item) async {
    final picked = await showDialog<CatalogSong>(
        context: context,
        builder: (_) => _PickSongDialog(
            query: '${item.artist} ${coreTitle(item.title)}'.trim()));
    if (picked != null && mounted) {
      setState(() {
        item.match = picked;
        item.skipped = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _review;
    final d = ref.watch(downloadsProvider);
    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        BackLink('Import', onTap: () => backTo(context, '/import')),
        const SizedBox(height: 12),
        if (r == null) ...[
          const PageTitle('Import from a link'),
          const SizedBox(height: 8),
          MutedText(
              'A playlist, album or song from Spotify, Deezer, YouTube Music, '
              'Bandcamp or SoundCloud. '
              '${Platform.isWindows ? 'For a whole Spotify playlist, select '
                  'all its songs in the Spotify app (Ctrl+A, Ctrl+C) and paste '
                  'them here.' : 'A Spotify link gives the first 100 songs; '
                  'for a whole playlist, import it on your PC (Ctrl+A, Ctrl+C '
                  'in the Spotify app) or from a CSV file.'}',
              size: 13),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            minLines: 1,
            maxLines: 6,
            decoration: const InputDecoration(
                hintText: 'https://open.spotify.com/playlist/…'),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 10, children: [
            FilledButton(
                onPressed: _step != null || d == null ? null : _read,
                child: const Text('Read')),
            OutlinedButton.icon(
                onPressed: _step != null || d == null ? null : _csv,
                icon: const Icon(Icons.table_chart_outlined, size: 18),
                label: const Text('CSV file')),
          ]),
        ],
        if (_step != null) ...[
          const SizedBox(height: 20),
          Row(children: [
            const SizedBox.square(
                dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Expanded(child: MutedText(_step!, size: 14)),
          ]),
        ],
        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(_error!, style: const TextStyle(color: Uv.error, fontSize: 14)),
        ],
        if (r != null) ..._reviewSection(context, r),
        const LegalLine(),
      ]),
    );
  }

  List<Widget> _reviewSection(BuildContext context, ImportReview r) {
    final l = r.list;
    final items = switch (_show) {
      _Show.all => r.items,
      _Show.found => [for (final i in r.items) if (i.found && !i.inLibrary) i],
      _Show.inLibrary => [for (final i in r.items) if (i.found && i.inLibrary) i],
      _Show.notFound => [for (final i in r.items) if (!i.found) i],
    };
    final d = ref.read(downloadsProvider)!;
    final renamed = _suggested.isNotEmpty && _suggested != l.name;
    return [
      Eyebrow('Import from ${l.site.label}'),
      const SizedBox(height: 8),
      PageTitle(l.name, maxLines: 2),
      const SizedBox(height: 6),
      MutedText(
          '${switch (l.kind) {
            LinkKind.album => 'Album',
            LinkKind.track => 'Song',
            LinkKind.playlist => 'Playlist',
          }} · ${plural(r.items.length, 'song')} · ${r.summary}',
          size: 14),
      if (l.warning != null) ...[
        const SizedBox(height: 12),
        UvCard(padding: const EdgeInsets.all(14), children: [
          Text(l.warning!, style: const TextStyle(fontSize: 13)),
        ]),
      ],
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (s, label) in [
          (_Show.all, 'All ${r.items.length}'),
          (_Show.found, '${r.toDownload} to download'),
          (_Show.inLibrary, '${r.inLibrary} already in library'),
          (_Show.notFound, '${r.notFound} not found'),
        ])
          ChoiceChip(
              label: Text(label),
              selected: _show == s,
              onSelected: (_) => setState(() => _show = s)),
      ]),
      const SizedBox(height: 12),
      for (final i in items)
        _ReviewRow(
          item: i,
          onSearch: () => _search(i),
          onSkip: () => setState(() => i.skipped = !i.skipped),
        ),
      const SizedBox(height: 20),
      UvCard(gap: 10, children: [
        const SectionTitle('Options'),
        TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Playlist name')),
        if (renamed)
          MutedText(
              '"${l.name}" already exists, so this one is named "$_suggested".',
              size: 12),
        if (d.canDownload && d.mobile) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Download on ${DeviceKind.here}'),
            value: _downloadHere(r),
            onChanged: (v) => setState(() => _onThisPhone = v),
          ),
          MutedText(
              _downloadHere(r)
                  ? 'Keep SnyBy open while it downloads. Songs it cannot get '
                      'are left to your PC.'
                  : 'Your PC downloads these songs next time it is on; they '
                      'arrive here through sync.',
              size: 12),
        ] else
          MutedText(
              d.canDownload
                  ? 'Downloads on this PC. You can keep using SnyBy, or close '
                      'the window: it keeps downloading from the system tray.'
                  : 'Your PC downloads these songs next time it is on; they '
                      'arrive here through sync.',
              size: 12),
        if (l.url != null)
          MutedText(
              '"Update from ${l.site.label}" in the playlist adds new songs later.',
              size: 12),
        // Wraps onto two lines on a phone rather than overflowing.
        Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
          TextButton(
              onPressed: () => setState(() => _review = null),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: _step != null || r.found == 0 ? null : () => _confirm(r),
            child: Text(r.toDownload > 0
                ? 'Create playlist · download ${plural(r.toDownload, 'song')}'
                : 'Create playlist'),
          ),
        ]),
      ]),
    ];
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow(
      {required this.item, required this.onSearch, required this.onSkip});
  final ReviewItem item;
  final VoidCallback onSearch;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final s = item.source;
    final m = item.match;
    String line(String artist, int ms) =>
        [artist, if (ms > 0) clock(ms)].where((x) => x.isNotEmpty).join(' · ');
    final left = s == null
        ? null
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            MutedText(line(s.artist, s.durationMs), size: 12, maxLines: 1),
          ]);
    final right = m == null
        ? Row(children: [
            Text(item.skipped ? 'Skipped' : 'Not found',
                style: const TextStyle(color: Uv.muted, fontSize: 13)),
            const Spacer(),
            TextButton(onPressed: onSearch, child: const Text('Search')),
            TextButton(
                onPressed: onSkip,
                child: Text(item.skipped ? 'Keep' : 'Skip')),
          ])
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: item.skipped ? Uv.muted : Uv.text)),
            MutedText(
                [
                  line(m.artist, m.durationMs),
                  if (item.inLibrary) 'in library',
                  if (item.skipped) 'skipped',
                ].where((x) => x.isNotEmpty).join(' · '),
                size: 12,
                maxLines: 1),
          ]);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Uv.border))),
      child: isWide(context) && left != null
          ? Row(children: [
              Expanded(child: left),
              const SizedBox(width: 16),
              Expanded(child: right),
              if (m != null)
                IconButton(
                    tooltip: item.skipped ? 'Keep' : 'Skip',
                    color: Uv.muted,
                    icon: Icon(item.skipped
                        ? Icons.undo_rounded
                        : Icons.close_rounded, size: 18),
                    onPressed: onSkip),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ?left,
              const SizedBox(height: 4),
              right,
            ]),
    );
  }
}

class _PickSongDialog extends ConsumerWidget {
  const _PickSongDialog({required this.query});
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final results = ref.watch(songSearchProvider(query));
    return AlertDialog(
      title: Text('Pick "$query"'),
      content: SizedBox(
        width: 480,
        height: 360,
        child: results.when(
          data: (songs) => songs.isEmpty
              ? const Center(child: MutedText('Nothing found'))
              : ListView(children: [
                  for (final s in songs)
                    ListTile(
                      title: Text(s.title),
                      subtitle: Text([
                        s.artist,
                        if (s.album != null) s.album!.title,
                        if (s.durationMs > 0) clock(s.durationMs),
                      ].join(' · ')),
                      onTap: () => Navigator.pop(context, s),
                    ),
                ]),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => const Center(child: MutedText('Search failed')),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
      ],
    );
  }
}
