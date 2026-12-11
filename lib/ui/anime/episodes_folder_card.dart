import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../anime/episodes_folder.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// Settings › Anime › Episodes folder (PC): where downloaded episodes are
/// saved. This PC's own; a change applies to the next downloads at once.
class EpisodesFolderCard extends ConsumerStatefulWidget {
  const EpisodesFolderCard({super.key});

  @override
  ConsumerState<EpisodesFolderCard> createState() => _EpisodesFolderState();
}

class _EpisodesFolderState extends ConsumerState<EpisodesFolderCard> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final folder = ref.watch(episodesFolderProvider);
    final pill = OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14));
    return UvCard(gap: 4, children: [
      const SectionTitle('Episodes folder'),
      CardRow(
        label: folder,
        sub: 'Downloaded episodes are saved here, as Show › Show - 01. '
            'This PC\'s own.',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          TextButton(
              onPressed: () => unawaited(_open(folder)),
              child: const Text('Open')),
          OutlinedButton(
              style: pill,
              onPressed: _busy ? null : () => unawaited(_change(folder)),
              child: const Text('Change…')),
        ]),
      ),
    ]);
  }

  Future<void> _open(String folder) async {
    try {
      await Directory(folder).create(recursive: true);
      await Process.run('explorer.exe', [folder]);
    } on Object {
      // Nothing to open; the folder is shown above.
    }
  }

  Future<void> _change(String from) async {
    final picked = (await FilePicker.pickDirectory(
            dialogTitle: 'Choose a folder for your episodes'))
        ?.toFilePath();
    if (picked == null || !mounted) return;
    final paths = ref.read(servicesProvider).paths;
    final error = await checkEpisodesFolder(picked,
        from: from,
        appSupport: paths.appSupport,
        libraryRoot: paths.libraryRoot);
    if (!mounted) return;
    if (error != null) {
      await _tell('Choose another folder', error);
      return;
    }
    final eps = ref.read(episodeRepoProvider);
    final saved = episodesIn(from, await eps.filesHere());
    if (!mounted) return;
    var move = false;
    if (saved.isNotEmpty) {
      final n = saved.length;
      final choice = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                title: const Text('Move your episodes?'),
                content: Text('New downloads go to\n$picked\n\n'
                    '$n ${n == 1 ? 'episode was' : 'episodes were'} saved in '
                    '$from. Move ${n == 1 ? 'it' : 'them'} there too, or '
                    'leave ${n == 1 ? 'it' : 'them'} where ${n == 1 ? 'it is' : 'they are'}? '
                    'Either way ${n == 1 ? 'it plays' : 'they play'} as '
                    'before. Episodes from your own Anime folders are not '
                    'moved.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('Cancel')),
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Leave them')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Move them')),
                ],
              ));
      if (choice == null || !mounted) return;
      move = choice;
    }
    await ref.read(episodesFolderProvider.notifier).set(picked);
    if (!move || !mounted) return;
    setState(() => _busy = true);
    final progress = ValueNotifier<(int, int)>((0, saved.length));
    unawaited(showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
              canPop: false,
              child: AlertDialog(
                title: const Text('Moving episodes'),
                content: ValueListenableBuilder<(int, int)>(
                    valueListenable: progress,
                    builder: (_, v, _) => Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              LinearProgressIndicator(
                                  value: v.$2 == 0 ? null : v.$1 / v.$2),
                              const SizedBox(height: 12),
                              Text('${v.$1} of ${v.$2}'),
                            ])),
              ),
            )));
    EpisodeMove result;
    try {
      result = await moveEpisodes(
        from: from,
        to: picked,
        files: saved,
        record: eps.moveEpisodeFile,
        onProgress: (done, total) => progress.value = (done, total),
      );
    } on Object catch (e) {
      result = EpisodeMove(failed: saved.length);
      Logger('anime.folder').warning('moving episodes failed', e);
    }
    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      setState(() => _busy = false);
    }
    progress.dispose();
    if (!mounted) return;
    if (result.failed > 0 || result.missing > 0) {
      await _tell(
          'Some episodes stayed',
          '${result.moved} moved.'
              '${result.failed > 0 ? ' ${result.failed} could not be moved '
                  '(in use, or no space): they stay in $from and still play '
                  'from there.' : ''}'
              '${result.missing > 0 ? ' ${result.missing} were no longer on '
                  'disk.' : ''}');
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text('${result.moved} '
              '${result.moved == 1 ? 'episode' : 'episodes'} moved.')));
    }
  }

  Future<void> _tell(String title, String text) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
            title: Text(title),
            content: Text(text),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c), child: const Text('OK')),
            ],
          ));
}
