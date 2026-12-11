import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../anime/feeds.dart';
import '../../anime/release_search.dart';
import '../../core/format_bytes.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../data/repo/episode_repository.dart';
import '../../providers.dart';
import 'add_link.dart';

/// "Find episodes" (after nyaascraper): searches nyaa.si for [show]'s
/// episodes from one group at one resolution, and adds the ones you tick
/// to the downloads.
Future<void> showFindEpisodesDialog(
    BuildContext context, WidgetRef ref, AnimeShow show) async {
  if (!await confirmAnimeNotice(context, ref)) return;
  if (!context.mounted) return;
  final n = await showDialog<int>(
      context: context, builder: (_) => FindEpisodesDialog(show: show));
  if (n != null && n > 0 && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text('${n == 1 ? 'Episode' : '$n episodes'} added to '
            'Downloads${Platform.isWindows ? '' : ' · they run on your PC'}')));
  }
}

class FindEpisodesDialog extends ConsumerStatefulWidget {
  const FindEpisodesDialog(
      {super.key, required this.show, this.fetch = fetchFeedOverHttp});
  final AnimeShow show;
  final FetchText fetch;

  @override
  ConsumerState<FindEpisodesDialog> createState() => _FindEpisodesState();
}

class _FindEpisodesState extends ConsumerState<FindEpisodesDialog> {
  late final _text = TextEditingController(text: widget.show.titleRomaji);
  final _group = TextEditingController();
  late final _from = TextEditingController(text: '${widget.show.progress + 1}');
  late final _to = TextEditingController(
      text: '${widget.show.aired ?? widget.show.progress + 1}');
  int? _resolution = 1080;
  bool _searching = false;
  String? _problem;
  List<EpisodeFind>? _found;
  final _picked = <int>{};

  int get _id => widget.show.mediaId;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPrefs());
  }

  /// Your resolution and the group you last picked for this show.
  Future<void> _loadPrefs() async {
    final repo = ref.read(repoProvider);
    final res = await repo.pref(FeedService.resolutionKey);
    final group = await repo.pref(FeedService.groupKey(_id));
    if (!mounted) return;
    setState(() {
      _resolution = int.tryParse(res ?? '') ?? 1080;
      if (group != null && _group.text.isEmpty) _group.text = group;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _group.dispose();
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  /// Episodes here, on another device, or on their way.
  Future<Set<int>> _have() async {
    final eps = ref.read(episodeRepoProvider);
    return {
      for (final f in await eps.watchEpisodes(_id).first) f.episode,
      for (final r in await eps.requestsIn(
          {RequestState.waiting, RequestState.downloading}))
        if (r.mediaId == _id) ...r.episodeList,
    };
  }

  Future<void> _search() async {
    final from = int.tryParse(_from.text.trim());
    final to = int.tryParse(_to.text.trim());
    if (_text.text.trim().isEmpty || from == null || to == null || to < from) {
      setState(() => _problem = 'Give a title and episodes, like 5 to 8.');
      return;
    }
    if (to - from >= 100) {
      setState(() => _problem = 'At most 100 episodes at a time.');
      return;
    }
    setState(() {
      _searching = true;
      _problem = null;
      _found = null;
    });
    try {
      final group = _group.text.trim();
      final found = await findReleases(
        show: widget.show,
        q: ReleaseQuery(
          text: _text.text,
          from: from,
          to: to,
          group: group.isEmpty ? null : group,
          resolution: _resolution,
        ),
        fetch: widget.fetch,
        have: await _have(),
      );
      if (!mounted) return;
      setState(() {
        _found = found;
        _picked
          ..clear()
          ..addAll([for (final f in found) if (f.found) f.episode]);
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() => _problem =
            'nyaa.si didn’t answer: ${e is FeedProblem ? e.message : e}');
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _download() async {
    final eps = ref.read(episodeRepoProvider);
    final repo = ref.read(repoProvider);
    var n = 0;
    String? group;
    for (final f in _found ?? const <EpisodeFind>[]) {
      final it = f.item;
      if (it == null || !_picked.contains(f.episode)) continue;
      await eps.addRequest(
        kind: it.kind,
        link: it.link,
        title: it.title,
        mediaId: _id,
        episodes: [f.episode],
      );
      group ??= f.release?.group;
      n++;
    }
    if (group != null) await repo.setPref(FeedService.groupKey(_id), group);
    if (mounted) Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final missing = found?.where((f) => !f.found).length ?? 0;
    return AlertDialog(
      title: const Text('Find episodes on nyaa.si'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _text,
              decoration: const InputDecoration(labelText: 'Search for'),
              onSubmitted: (_) => unawaited(_search()),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _group,
                  decoration: const InputDecoration(
                      labelText: 'Group', hintText: 'any, or SubsPlease…'),
                  onSubmitted: (_) => unawaited(_search()),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<int?>(
                  // Rebuilt when your saved quality arrives.
                  key: ValueKey(_resolution),
                  initialValue: _resolution,
                  decoration: const InputDecoration(labelText: 'Quality'),
                  items: const [
                    DropdownMenuItem(value: 1080, child: Text('1080p')),
                    DropdownMenuItem(value: 720, child: Text('720p')),
                    DropdownMenuItem(value: 480, child: Text('480p')),
                    DropdownMenuItem(value: null, child: Text('Any')),
                  ],
                  onChanged: (v) => setState(() => _resolution = v),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _from,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'From episode'),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _to,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'To'),
                ),
              ),
              const Spacer(),
              FilledButton.tonal(
                onPressed: _searching ? null : () => unawaited(_search()),
                child: Text(_searching ? 'Searching…' : 'Search'),
              ),
            ]),
            if (_problem != null) ...[
              const SizedBox(height: 10),
              Text(_problem!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (_searching) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
            if (found != null) ...[
              const SizedBox(height: 12),
              Text(
                found.isEmpty
                    ? 'You already have these episodes, or they’re on their '
                        'way.'
                    : missing == 0
                        ? 'Found every episode. Batches are left out.'
                        : '$missing not found. Batches are left out: try '
                            'another group or quality, or Add a link.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView(shrinkWrap: true, children: [
                  for (final f in found) _row(f),
                ]),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, 0),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: _picked.isEmpty || _searching
              ? null
              : () => unawaited(_download()),
          child: Text(_picked.length <= 1
              ? 'Download'
              : 'Download ${_picked.length}'),
        ),
      ],
    );
  }

  Widget _row(EpisodeFind f) {
    final it = f.item;
    final ep = 'Episode ${f.episode}';
    if (it == null) {
      return ListTile(
        dense: true,
        enabled: false,
        leading: const SizedBox(width: 40),
        title: Text(ep),
        subtitle: const Text('Not found'),
      );
    }
    final info = [
      if (f.release?.group != null) f.release!.group!,
      if (f.release?.resolution != null) '${f.release!.resolution}p',
      if (it.size != null) formatBytes(it.size!),
      if (it.seeders != null) '${it.seeders} seeders',
    ].join(' · ');
    return CheckboxListTile(
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: _picked.contains(f.episode),
      onChanged: (on) => setState(() {
        if (on ?? false) {
          _picked.add(f.episode);
        } else {
          _picked.remove(f.episode);
        }
      }),
      title: Text(ep),
      subtitle: Text('$info\n${it.title}',
          maxLines: 2, overflow: TextOverflow.ellipsis),
      isThreeLine: true,
    );
  }
}
