import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../anime/anime_providers.dart';
import '../../anime/anime_service.dart';
import '../../app/theme.dart';
import '../../data/repo/anime_repository.dart';
import '../widgets/uv_widgets.dart';
import 'show_page.dart';
import 'watching_page.dart';

/// Settings › Anime (0.7.0): the AniList username, Refresh, Disconnect and
/// "Open my AniList". The username is shared with the other devices.
class AnimeSettingsCard extends ConsumerWidget {
  const AnimeSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(aniListUserProvider).value;
    final service = ref.watch(animeServiceProvider);
    final status = ref.watch(animeStatusProvider).value ?? service.status;
    return UvCard(gap: 4, children: [
      const SectionTitle('Anime'),
      if (user == null) ...[
        const MutedText(
            'Add your AniList username to see your Watching list. Read '
            'only: SnyBy never signs in, and your list must be public.'),
        const SizedBox(height: 8),
        const AniListConnectCard(embedded: true),
      ] else ...[
        CardRow(
          label: 'AniList · $user',
          sub: '${animeStatusLine(status, DateTime.now())} · '
              'shared with your devices',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(
                onPressed: status.refreshing
                    ? null
                    : () => unawaited(service.refresh()),
                child: const Text('Refresh')),
            TextButton(
                onPressed: () => unawaited(
                    ref.read(animeRepoProvider).setUserName(null)),
                child: const Text('Disconnect')),
          ]),
        ),
        if (Platform.isWindows)
          CardRow(
            label: 'Open my AniList',
            trailing: const Icon(Icons.open_in_new_rounded,
                size: 18, color: Uv.muted),
            onTap: () => unawaited(openInBrowser(Uri.https(
                'anilist.co', '/user/${Uri.encodeComponent(user)}/animelist'))),
          ),
      ],
    ]);
  }
}

/// Settings › Anime › Folders (0.7.1, PC): folders you already have. Their
/// video files are matched to your shows and play where they are.
class AnimeFoldersCard extends ConsumerWidget {
  const AnimeFoldersCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(folderScanProvider);
    final scanner = ref.read(folderScanProvider.notifier);
    final scan = st.scan;
    return UvCard(gap: 4, children: [
      const SectionTitle('Anime folders'),
      const MutedText('Episodes you already have. SnyBy reads the file '
          'names, matches them to your shows and plays them where they are; '
          'nothing is copied.'),
      for (final f in st.folders)
        CardRow(
          label: f,
          trailing: IconButton(
            tooltip: 'Remove this folder',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () => unawaited(scanner.remove(f)),
          ),
        ),
      if (scan != null)
        CardRow(
          label: '${scan.matched.length} episodes matched'
              '${scan.unmatched.isEmpty ? '' : ' · ${scan.unmatched.length} not matched'}',
          sub: st.scanning ? 'reading the folders…' : null,
          trailing: scan.unmatched.isEmpty
              ? null
              : TextButton(
                  onPressed: () => unawaited(showDialog<void>(
                      context: context,
                      builder: (_) => const _UnmatchedDialog())),
                  child: const Text('Match by hand')),
        ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: const Text('Add a folder'),
          onPressed: () async {
            final dir = await FilePicker.pickDirectory(
                dialogTitle: 'Choose a folder of episodes');
            if (dir != null) await scanner.add(dir.toFilePath());
          },
        ),
        if (st.folders.isNotEmpty)
          TextButton(
            onPressed: st.scanning ? null : () => unawaited(scanner.rescan()),
            child: const Text('Read again'),
          ),
      ]),
    ]);
  }
}

class _UnmatchedDialog extends ConsumerStatefulWidget {
  const _UnmatchedDialog();

  @override
  ConsumerState<_UnmatchedDialog> createState() => _UnmatchedDialogState();
}

class _UnmatchedDialogState extends ConsumerState<_UnmatchedDialog> {
  String? _path;
  int? _show;
  final _episode = TextEditingController();

  @override
  void dispose() {
    _episode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final files = ref.watch(folderScanProvider).scan?.unmatched ?? const [];
    final shows = ref.watch(watchingProvider).value ?? const [];
    final ep = int.tryParse(_episode.text.trim());
    return AlertDialog(
      title: const Text('Match a file'),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            key: ValueKey('${files.length}|$_path'),
            isExpanded: true,
            initialValue: _path,
            decoration: const InputDecoration(labelText: 'File'),
            items: [
              for (final f in files)
                DropdownMenuItem(
                    value: f.path,
                    child: Text(p.basename(f.path),
                        overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _path = v),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: _show,
            decoration: const InputDecoration(labelText: 'Show'),
            items: [
              for (final s in shows)
                DropdownMenuItem(value: s.mediaId, child: Text(s.title)),
            ],
            onChanged: (v) => setState(() => _show = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _episode,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Episode'),
            onChanged: (_) => setState(() {}),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close')),
        FilledButton(
          onPressed: _path == null || _show == null || ep == null || ep < 1
              ? null
              : () async {
                  await ref
                      .read(folderScanProvider.notifier)
                      .matchByHand(_path!, _show!, ep);
                  if (mounted) setState(() => _path = null);
                },
          child: const Text('Match'),
        ),
      ],
    );
  }
}
