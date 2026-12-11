import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anilist.dart';
import '../../anime/anime_providers.dart';
import '../../anime/anime_service.dart';
import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../ink/motion.dart';
import '../ink/page_header.dart';
import '../widgets/uv_widgets.dart';
import 'anime_widgets.dart';

/// Anime › Watching (0.7.0, spec §7.1): the AniList Watching list, shows
/// with episodes to watch first. Without a username, the connect card.
class WatchingPage extends ConsumerStatefulWidget {
  const WatchingPage({super.key});

  @override
  ConsumerState<WatchingPage> createState() => _WatchingPageState();
}

class _WatchingPageState extends ConsumerState<WatchingPage> {
  late final AnimeService _service = ref.read(animeServiceProvider);

  @override
  void initState() {
    super.initState();
    // Refreshes now if stale, then every 30 min while this shows.
    _service.setVisible(true);
  }

  @override
  void dispose() {
    _service.setVisible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appVisibleProvider, (_, v) => _service.setVisible(v));
    final user = ref.watch(aniListUserProvider);
    final status = ref.watch(animeStatusProvider).value ?? _service.status;
    final shows = ref.watch(watchingProvider).value ?? const <AnimeShow>[];
    final wide = isWide(context);
    final hasUser = user.value != null;
    final sub = !hasUser
        ? 'watching · connect AniList'
        : 'watching · ${plural(shows.length, 'show')} · '
            '${animeStatusLine(status, DateTime.now())}';
    void refresh() => unawaited(_service.refresh());
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Anime', subtitle: sub, actions: [
          if (hasUser)
            wide
                ? OutlinedButton.icon(
                    onPressed: status.refreshing ? null : refresh,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Refresh'))
                : IconButton(
                    tooltip: 'Refresh',
                    onPressed: status.refreshing ? null : refresh,
                    icon: const Icon(Icons.refresh_rounded)),
        ]),
        Expanded(
          child: !user.hasValue
              ? const SizedBox.shrink()
              : !hasUser
                  ? ListView(
                      padding: pagePadding(context),
                      children: const [AniListConnectCard()])
                  : RefreshIndicator(
                      onRefresh: _service.refresh,
                      child: _List(shows: shows, status: status),
                    ),
        ),
      ]),
    );
  }
}

class _List extends StatelessWidget {
  const _List({required this.shows, required this.status});

  final List<AnimeShow> shows;
  final AnimeStatus status;

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final ordered = watchOrder(shows);
    final now = DateTime.now();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: pagePadding(context),
      children: [
        if (status.privateOrUnknown)
          const Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: UvCard(children: [
              Text(AniListPrivateOrUnknown.message,
                  style: TextStyle(fontSize: 14, color: Uv.warning)),
              AniListConnectCard(embedded: true),
            ]),
          ),
        if (shows.isEmpty && !status.privateOrUnknown)
          MutedText(status.refreshing
              ? 'Loading your list…'
              : status.offline
                  ? "AniList can't be reached. Your list shows here once "
                      'SnyBy has read it.'
                  : 'Nothing on your Watching list. Shows you mark '
                      'Watching on AniList appear here.'),
        if (wide)
          Wrap(spacing: 16, runSpacing: 16, children: [
            for (final s in ordered)
              SizedBox(width: 310, child: AnimeShowCard(show: s, now: now)),
          ])
        else
          for (final s in ordered)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AnimeShowCard(show: s, now: now),
            ),
        if (wide && shows.isNotEmpty) ...[
          const SizedBox(height: 20),
          const MutedText('Sorted: episodes to watch first, then by last '
              'updated on AniList. Click a show for its episodes.'),
        ],
      ],
    );
  }
}

/// One show on the list: cover, titles, progress, airing and its state.
class AnimeShowCard extends StatelessWidget {
  const AnimeShowCard({super.key, required this.show, required this.now});

  final AnimeShow show;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final native = show.titleNative ?? show.titleRomaji;
    final sub = show.title == show.titleRomaji ? native : show.titleRomaji;
    return Material(
      color: Uv.surface,
      shape: RoundedRectangleBorder(
          side: const BorderSide(color: Uv.border),
          borderRadius: BorderRadius.circular(Uv.radiusCard)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/anime/show/${show.mediaId}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            height: 138,
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimeCover(show: show, width: 92, height: 138),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(show.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: Uv.text)),
                          Text(sub.toLowerCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: serifSub(14)),
                          const SizedBox(height: 8),
                          MutedText(progressLine(show), maxLines: 1),
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: progressShare(show),
                            minHeight: 3,
                            color: Inks.blue,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          const SizedBox(height: 8),
                          MutedText(airingLine(show, now), maxLines: 1),
                          const Spacer(),
                          Row(children: [
                            Expanded(child: AnimeStateChip(show)),
                            const Icon(Icons.chevron_right_rounded,
                                size: 18, color: Uv.muted),
                          ]),
                        ]),
                  ),
                ]),
          ),
        ),
      ),
    );
  }
}

/// "Add your AniList username": the field, Connect, and what happens next.
/// Read only: SnyBy never signs in to AniList (D3).
class AniListConnectCard extends ConsumerStatefulWidget {
  const AniListConnectCard({super.key, this.embedded = false});

  /// Inside another card (the private-list message): no card of its own.
  final bool embedded;

  @override
  ConsumerState<AniListConnectCard> createState() => _ConnectState();
}

class _ConnectState extends ConsumerState<AniListConnectCard> {
  final _name = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final name = _name.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(animeRepoProvider).setUserName(name);
      await ref.read(animeServiceProvider).refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final field = Row(children: [
      Expanded(
        child: TextField(
          controller: _name,
          enabled: !_busy,
          autocorrect: false,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => unawaited(_connect()),
          decoration: const InputDecoration(
              hintText: 'AniList username', isDense: true),
        ),
      ),
      const SizedBox(width: 10),
      FilledButton(
          onPressed: _busy ? null : () => unawaited(_connect()),
          child: Text(_busy ? 'Connecting…' : 'Connect')),
    ]);
    if (widget.embedded) return field;
    return UvCard(children: [
      Text('Add your AniList username',
          style: serifTitle(26, weight: FontWeight.w400)),
      const MutedText(
          'SnyBy reads your public Watching list: the shows, the episode '
          "you're on and the next to air. Read only, no password: your "
          'list must be public on AniList.'),
      field,
    ]);
  }
}
