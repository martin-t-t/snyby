import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anilist.dart';
import '../../anime/anime_providers.dart';
import '../../anime/anime_service.dart';
import '../../anime/episode_views.dart';
import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../providers.dart';
import '../ink/motion.dart';
import '../ink/page_header.dart';
import '../widgets/uv_widgets.dart';
import 'anime_widgets.dart';
import 'feed_download.dart';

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
          wide
              ? OutlinedButton.icon(
                  onPressed: () => context.go('/anime/search'),
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: const Text('Search'))
              : IconButton(
                  tooltip: 'Search',
                  onPressed: () => context.go('/anime/search'),
                  icon: const Icon(Icons.search_rounded)),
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
    final pad = pagePadding(context);
    return LayoutBuilder(
      builder: (context, c) => CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: pad,
            sliver: SliverMainAxisGroup(slivers: [
              if (status.privateOrUnknown)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: 16),
                    child: UvCard(children: [
                      Text(AniListPrivateOrUnknown.message,
                          style: TextStyle(fontSize: 14, color: Uv.warning)),
                      AniListConnectCard(embedded: true),
                    ]),
                  ),
                ),
              if (shows.isEmpty && !status.privateOrUnknown)
                SliverToBoxAdapter(
                  child: MutedText(status.refreshing
                      ? 'Loading your list…'
                      : status.offline
                          ? "AniList can't be reached. Your list shows here "
                              'once SnyBy has read it.'
                          : 'Nothing on your Watching list. Shows you mark '
                              'Watching on AniList appear here.'),
                ),
              AnimeShowGrid(
                  shows: watchOrder(shows),
                  width: c.maxWidth - pad.horizontal,
                  onOpen: (s) => context.go('/anime/show/${s.mediaId}')),
              if (wide && !isCompactWide(context) && shows.isNotEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 20),
                    child: MutedText('Sorted: episodes to watch first, then '
                        'by last updated on AniList. Click a show for its '
                        'episodes.'),
                  ),
                ),
            ]),
          ),
        ],
      ),
    );
  }
}

/// Shows as cards, in columns when there is room; as covers on a small
/// screen held sideways. A sliver, [width] wide: only the rows in view are
/// built.
class AnimeShowGrid extends StatelessWidget {
  const AnimeShowGrid(
      {super.key,
      required this.shows,
      required this.width,
      required this.onOpen});

  final List<AnimeShow> shows;

  /// The room there is, padding taken off. Not read from the sliver's own
  /// constraints: those change at every step of a scroll.
  final double width;
  final void Function(AnimeShow show) onOpen;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    // A small screen held sideways (the AYN Thor): covers, several to a
    // row.
    final covers = isCompactWide(context);
    final int cols;
    final double w, gap, rowGap;
    if (covers) {
      (gap, rowGap) = (12, 14);
      cols = ((width + gap) / (92 + gap)).floor().clamp(3, 12);
      // Rounded down: a rounding error must not make a row too wide.
      w = ((width - gap * (cols - 1)) / cols).floorToDouble();
    } else if (isWide(context)) {
      (gap, rowGap) = (16, 16);
      cols = math.max(1, ((width + gap) / (310 + gap)).floor());
      w = math.min(310, width);
    } else {
      (gap, rowGap) = (0, 12);
      cols = 1;
      w = width;
    }
    Widget card(AnimeShow s) => covers
        ? AnimePosterTile(
            key: ValueKey(s.mediaId),
            show: s,
            width: w,
            onOpen: () => onOpen(s))
        : SizedBox(
            key: ValueKey(s.mediaId),
            width: w,
            child: AnimeShowCard(show: s, now: now, onOpen: () => onOpen(s)));
    return SliverList.separated(
      itemCount: (shows.length / cols).ceil(),
      separatorBuilder: (_, _) => SizedBox(height: rowGap),
      itemBuilder: (_, row) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          for (final s in shows.skip(row * cols).take(cols)) card(s),
        ],
      ),
    );
  }
}

/// One show as its cover, with the progress along its bottom edge, the
/// title and one line of state: several fit in a row of the AYN Thor's
/// screen.
class AnimePosterTile extends ConsumerWidget {
  const AnimePosterTile(
      {super.key,
      required this.show,
      required this.width,
      required this.onOpen});

  final AnimeShow show;
  final double width;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(nextEpisodeProvider(show));
    final (state, color) =
        next == null ? AnimeStateChip.of(show) : NextEpisodeChip.of(next);
    final h = (width * 1.4).roundToDouble();
    return SizedBox(
      width: width,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(Uv.radiusRow),
          onTap: onOpen,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(Uv.radiusRow),
                  child: Stack(children: [
                    AnimeCover(show: show, width: width, height: h, radius: 0),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progressShare(show),
                        minHeight: 4,
                        color: Uv.pink,
                        backgroundColor: Colors.black54,
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 5),
                Text(show.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Uv.text)),
                Text(state,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: color)),
              ]),
        ),
      ),
    );
  }
}

/// One show on the list: cover, titles, progress, airing and its state;
/// in 0.7.1 its next episode (ready, downloading, available) and Watch /
/// Get.
class AnimeShowCard extends ConsumerWidget {
  const AnimeShowCard(
      {super.key,
      required this.show,
      required this.now,
      required this.onOpen});

  final AnimeShow show;
  final DateTime now;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(nextEpisodeProvider(show));
    final native = show.titleNative ?? show.titleRomaji;
    final sub = show.title == show.titleRomaji ? native : show.titleRomaji;
    return Material(
      color: Uv.surface,
      shape: RoundedRectangleBorder(
          side: const BorderSide(color: Uv.border),
          borderRadius: BorderRadius.circular(Uv.radiusCard)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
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
                            Expanded(
                                child: next == null
                                    ? AnimeStateChip(show)
                                    : NextEpisodeChip(next)),
                            NextEpisodeAction(show: show, next: next),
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

/// "ep 6 ready", "ep 6 · 40 %", "ep 6 available".
class NextEpisodeChip extends StatelessWidget {
  const NextEpisodeChip(this.next, {super.key});

  final NextEpisode next;

  static (String, Color) of(NextEpisode n) => switch (n) {
        NextReady(here: true) => ('ep ${n.episode} ready', Uv.success),
        NextReady() => ('ep ${n.episode} on your PC', Uv.success),
        NextDownloading(:final share) => (
            share == null
                ? 'ep ${n.episode} · waiting'
                : 'ep ${n.episode} · ${(share * 100).floor()} %',
            Inks.orange
          ),
        NextAvailable() => ('ep ${n.episode} available', Inks.blue),
      };

  @override
  Widget build(BuildContext context) {
    final (text, color) = of(next);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Flexible(
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      ),
    ]);
  }
}

/// Watch (ready on this PC) or Get (a feed has it); else the chevron.
class NextEpisodeAction extends ConsumerWidget {
  const NextEpisodeAction({super.key, required this.show, this.next});

  final AnimeShow show;
  final NextEpisode? next;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const chevron =
        Icon(Icons.chevron_right_rounded, size: 18, color: Uv.muted);
    if (!Platform.isWindows) return chevron;
    final style = FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12));
    return switch (next) {
      NextReady(here: true, :final episode) => FilledButton.tonalIcon(
          style: style,
          icon: const Icon(Icons.play_arrow_rounded, size: 16),
          label: const Text('Watch'),
          onPressed: () =>
              context.push('/anime/play/${show.mediaId}/$episode'),
        ),
      NextAvailable(:final offer) => OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12)),
          icon: const Icon(Icons.download_rounded, size: 16),
          label: const Text('Get'),
          onPressed: () =>
              unawaited(confirmFeedDownload(context, ref, offer)),
        ),
      _ => chevron,
    };
  }
}
