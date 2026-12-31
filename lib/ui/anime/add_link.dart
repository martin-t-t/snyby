import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_links.dart';
import '../../anime/anime_providers.dart';
import '../../anime/release_name.dart';
import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../providers.dart';

/// The notice (E6), once per device, before the first feed or link.
/// False when you cancel.
Future<bool> confirmAnimeNotice(BuildContext context, WidgetRef ref) async {
  final repo = ref.read(repoProvider);
  if (await repo.pref(animeNoticeKey) == '1') return true;
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Before you add a source'),
      content: const SizedBox(width: 440, child: Text(animeDownloadNotice)),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('I understand')),
      ],
    ),
  );
  if (ok == true) await repo.setPref(animeNoticeKey, '1');
  return ok == true;
}

/// "Add a link" (plan 0.7.1, Task 7): a magnet, a `.torrent` or a video
/// link; SnyBy guesses the show and episodes, you confirm. [mediaId] is
/// the show page you came from.
Future<void> showAddLinkDialog(BuildContext context, WidgetRef ref,
    {int? mediaId}) async {
  if (!await confirmAnimeNotice(context, ref)) return;
  if (!context.mounted) return;
  final added = await showDialog<bool>(
      context: context, builder: (_) => AddLinkDialog(mediaId: mediaId));
  if (added == true && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(Platform.isWindows
            ? 'Download added'
            : 'Download added · it runs on your PC')));
  }
}

class AddLinkDialog extends ConsumerStatefulWidget {
  const AddLinkDialog({super.key, this.mediaId});
  final int? mediaId;

  @override
  ConsumerState<AddLinkDialog> createState() => _AddLinkDialogState();
}

class _AddLinkDialogState extends ConsumerState<AddLinkDialog> {
  final _link = TextEditingController();
  final _episodes = TextEditingController();
  LinkGuess? _guess;
  String? _problem;
  int? _show;

  @override
  void initState() {
    super.initState();
    _show = widget.mediaId;
  }

  @override
  void dispose() {
    _link.dispose();
    _episodes.dispose();
    super.dispose();
  }

  static List<ShowTitles> _titles(List<AnimeShow> shows) => [
        for (final s in shows)
          ShowTitles(s.mediaId, [
            s.titleRomaji,
            if (s.titleEnglish != null) s.titleEnglish!,
            if (s.titleNative != null) s.titleNative!,
            ...s.synonymList,
          ])
      ];

  /// Your list, and the show you came from when it is not on it.
  List<AnimeShow> _shows(List<AnimeShow>? list, Map<int, AnimeShow>? all) => [
        ...?list,
        if (all?[widget.mediaId] case final s? when !s.onList) s,
      ];

  void _read(String text) {
    final shows = _shows(
        ref.read(watchingProvider).value, ref.read(allShowsProvider).value);
    if (text.trim().isEmpty) {
      setState(() {
        _guess = null;
        _problem = null;
      });
      return;
    }
    try {
      final g = readLink(text, _titles(shows));
      setState(() {
        _guess = g;
        _problem = null;
        _show = g.mediaId ?? widget.mediaId ?? _show;
        if (g.episodes.isNotEmpty) {
          _episodes.text = g.episodes.length == 1
              ? '${g.episodes.single}'
              : '${g.episodes.first}-${g.episodes.last}';
        }
      });
    } on LinkProblem catch (e) {
      setState(() {
        _guess = null;
        _problem = e.message;
      });
    }
  }

  Future<void> _pickTorrent() async {
    final r = await FilePicker.pickFiles(
        dialogTitle: 'Choose a .torrent file',
        type: FileType.custom,
        allowedExtensions: const ['torrent']);
    final path = r.map((f) => f.path).whereType<String>().firstOrNull;
    if (path == null) return;
    _link.text = path;
    _read(path);
  }

  /// True while [_add] runs: a double click adds one download, not two.
  bool _adding = false;
  String? _addError;

  Future<void> _add() async {
    final g = _guess;
    final eps = parseEpisodes(_episodes.text);
    if (_adding || g == null || _show == null || eps == null) return;
    setState(() {
      _adding = true;
      _addError = null;
    });
    final shows = _shows(
        ref.read(watchingProvider).value, ref.read(allShowsProvider).value);
    final show = shows.where((s) => s.mediaId == _show).firstOrNull;
    try {
      await ref.read(episodeRepoProvider).addRequest(
            kind: g.kind,
            link: g.link,
            title: g.name.isNotEmpty
                ? g.name
                : '${show?.title ?? 'Episode'} · ${_episodes.text.trim()}',
            mediaId: _show,
            episodes: eps,
            runBy: await newRequestRunBy(ref),
          );
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _adding = false;
          _addError = 'Could not add it: $e';
        });
      }
      return;
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final shows = _shows(
        ref.watch(watchingProvider).value, ref.watch(allShowsProvider).value);
    final g = _guess;
    final eps = parseEpisodes(_episodes.text);
    final ready = g != null && _show != null && eps != null;
    return AlertDialog(
      title: const Text('Add a link'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _link,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Magnet, .torrent or video link',
                errorText: _problem,
                suffixIcon: Platform.isWindows
                    ? IconButton(
                        tooltip: 'Choose a .torrent file',
                        icon: const Icon(Icons.folder_open_outlined),
                        onPressed: () => unawaited(_pickTorrent()))
                    : null,
              ),
              onChanged: _read,
            ),
            if (g != null) ...[
              const SizedBox(height: 10),
              Text(
                '${g.name.isEmpty ? 'No name in this link' : g.name}'
                '${g.release.resolution != null ? ' · ${g.release.resolution}p' : ''}'
                '${g.release.batch ? ' · batch' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                key: ValueKey(_show),
                isExpanded: true,
                initialValue: shows.any((s) => s.mediaId == _show) ? _show : null,
                decoration: InputDecoration(
                    labelText: 'Show',
                    helperText: g.mediaId == null
                        ? 'SnyBy couldn’t tell the show from the name'
                        : 'Guessed from the name'),
                items: [
                  for (final s in shows)
                    DropdownMenuItem(value: s.mediaId, child: Text(s.title)),
                ],
                onChanged: (v) => setState(() => _show = v),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _episodes,
                decoration: const InputDecoration(
                    labelText: 'Episodes', helperText: 'For example 6, or 1-12'),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (_addError != null)
          Text(_addError!, style: const TextStyle(color: Uv.error)),
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: ready && !_adding ? () => unawaited(_add()) : null,
            child: const Text('Download')),
      ],
    );
  }
}
