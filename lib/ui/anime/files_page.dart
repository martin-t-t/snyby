import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../anime/episode_copy.dart' show episodeFileName;
import '../../anime/episode_files.dart';
import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../../core/format_bytes.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../ink/page_header.dart';
import '../widgets/uv_widgets.dart';

/// Anime › Downloaded: the episode files on this device, by show, with
/// the space they use; each plays from here (0.8.14), opens in another
/// player on the PC, or can be deleted from the disk.
class AnimeFilesPage extends ConsumerWidget {
  const AnimeFilesPage({super.key});

  /// "on this PC", "on this iPhone".
  static String get _here => DeviceKind.here;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final files = ref.watch(filesHereProvider).value ?? const <AnimeEpisode>[];
    final shows = groupFilesByShow(files,
        deviceId: ref.watch(repoProvider).deviceId,
        shows: ref.watch(allShowsProvider).value ?? const {});
    final count = shows.fold<int>(0, (a, s) => a + s.files.length);
    final sub = shows.isEmpty
        ? 'anime · nothing on $_here'
        : 'anime · ${count == 1 ? '1 episode' : '$count episodes'} · '
            '${formatBytes(totalBytes(shows))} on $_here';
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Downloaded', subtitle: sub),
        Expanded(
          child: ListView(padding: pagePadding(context), children: [
            if (shows.isEmpty)
              MutedText(DeviceKind.isPhone
                  ? 'Episodes you copy from your PC show here.'
                  : 'Episodes you download, add from a link or find in '
                      'your folders show here.'),
            for (final s in shows) ...[
              _ShowFiles(show: s),
              const SizedBox(height: 20),
            ],
          ]),
        ),
      ]),
    );
  }
}

class _ShowFiles extends ConsumerWidget {
  const _ShowFiles({required this.show});
  final ShowFiles show;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = show;
    final n = s.files.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: InkWell(
            onTap: () => context.go('/anime/show/${s.mediaId}'),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Uv.text)),
                  Text(
                      '${n == 1 ? '1 episode' : '$n episodes'} · '
                      '${formatBytes(s.bytes)}',
                      style: const TextStyle(fontSize: 12, color: Uv.muted)),
                ]),
          ),
        ),
        const SizedBox(width: 10),
        TextButton.icon(
          icon: const Icon(Icons.delete_sweep_outlined, size: 18),
          label: const Text('Remove all'),
          onPressed: () => unawaited(removeEpisodes(context, ref,
              files: s.files,
              what: n == 1
                  ? '1 episode of ${s.title}'
                  : 'all $n episodes of ${s.title}')),
        ),
      ]),
      const SizedBox(height: 6),
      for (final f in s.files) _FileRow(file: f, title: s.title),
    ]);
  }
}

class _FileRow extends ConsumerWidget {
  const _FileRow({required this.file, required this.title});
  final AnimeEpisode file;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = file;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Uv.border))),
      child: Row(children: [
        SizedBox(
          width: 56,
          child: Text('Ep ${f.episode}',
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: const TextStyle(fontSize: 14, color: Uv.text)),
        ),
        Expanded(
          child: Tooltip(
            message: f.path,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.releaseName ?? episodeFileName(f.path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Uv.text)),
                  Text(f.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Uv.muted)),
                ]),
          ),
        ),
        const SizedBox(width: 10),
        Text(formatBytes(f.size),
            style: const TextStyle(fontSize: 12, color: Uv.muted)),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Play',
          visualDensity: VisualDensity.compact,
          color: Uv.accentText,
          icon: const Icon(Icons.play_circle_outline_rounded, size: 22),
          // The player is in the Watching section: go there.
          onPressed: () => context.go('/anime/play/${f.mediaId}/${f.episode}'),
        ),
        if (Platform.isWindows)
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: const Icon(Icons.more_horiz_rounded, size: 20),
            onSelected: (v) => unawaited(v == 'open'
                ? openInOtherPlayer(context, f.path)
                : Process.run('explorer.exe', ['/select,', f.path])),
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'open',
                  child: ListTile(
                      leading: Icon(Icons.open_in_new_rounded),
                      title: Text('Open in another player'))),
              PopupMenuItem(
                  value: 'folder',
                  child: ListTile(
                      leading: Icon(Icons.folder_open_rounded),
                      title: Text('Show in folder'))),
            ],
          ),
        IconButton(
          tooltip: 'Remove',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          onPressed: () => unawaited(removeEpisodes(context, ref,
              files: [f], what: 'episode ${f.episode} of $title')),
        ),
      ]),
    );
  }
}

/// Opens the video at [path] in the player Windows uses for it (VLC, the
/// Films & TV app…). Says so when the file is gone.
Future<void> openInOtherPlayer(BuildContext context, String path) async {
  if (!File(path).existsSync()) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('This file is no longer on the disk.')));
    return;
  }
  // explorer.exe opens a file with its default app, without a console.
  await Process.run('explorer.exe', [path]);
}

/// Deletes [files] from the disk after asking; [what] names them ("episode
/// 4 of Show"). Tells when some couldn't be deleted.
Future<void> removeEpisodes(BuildContext context, WidgetRef ref,
    {required List<AnimeEpisode> files, required String what}) async {
  final bytes = files.fold<int>(0, (a, f) => a + f.size);
  final them =
      files.length == 1 ? 'the file' : 'the ${files.length} files';
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Remove $what?'),
      content: Text('This deletes $them from ${AnimeFilesPage._here} and '
          'frees ${formatBytes(bytes)}. It cannot be undone.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remove')),
      ],
    ),
  );
  if (ok != true) return;
  final failed = await deleteEpisodeFiles(ref.read(episodeRepoProvider),
      ref.read(servicesProvider).paths.animeRoot, files);
  if (failed.isEmpty || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed.length == 1
          ? 'Episode ${failed.single.episode} could not be deleted: it may '
              'be in use (playing or sharing). Try again later.'
          : '${failed.length} files could not be deleted: they may be in '
              'use (playing or sharing). Try again later.')));
}
