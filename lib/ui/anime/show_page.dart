import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../anime/episode_views.dart';
import '../../anime/feeds.dart';
import '../../app/theme.dart';
import '../../core/format_bytes.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../data/repo/episode_repository.dart';
import '../../providers.dart';
import '../widgets/track_list.dart' show formatDuration;
import '../widgets/uv_widgets.dart';
import 'add_link.dart';
import 'anime_widgets.dart';
import 'feed_download.dart';
import 'find_episodes.dart';

final _log = Logger('anime');

/// An episode's place for the user.
enum EpisodeState { watched, next, aired, notAired }

/// The episodes to list for [show] (1 to the last aired, plus the next to
/// air) and the state of each.
List<(int, EpisodeState)> episodeStates(AnimeShow show) {
  final aired = show.aired ?? show.progress;
  final last = show.nextEpisode ?? aired;
  return [
    for (var ep = 1; ep <= last; ep++)
      (
        ep,
        ep <= show.progress
            ? EpisodeState.watched
            : ep > aired
                ? EpisodeState.notAired
                : ep == show.progress + 1
                    ? EpisodeState.next
                    : EpisodeState.aired,
      ),
  ];
}

/// Opens [url] in the browser (Windows; elsewhere nothing yet, as the
/// release pages).
Future<void> openInBrowser(Uri url) async {
  if (!Platform.isWindows) return;
  try {
    await Process.start('explorer.exe', [url.toString()]);
  } on Object catch (e) {
    _log.warning('could not open $url: $e');
  }
}

/// Anime › a show (spec §7.2): where you are, and its episodes; in 0.7.1
/// where each one is, with Play, Download or its progress.
class AnimeShowPage extends ConsumerWidget {
  const AnimeShowPage({super.key, required this.mediaId});

  final int mediaId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(animeShowProvider(mediaId)).value;
    return Scaffold(
      body: show == null
          ? ListView(padding: pagePadding(context), children: [
              BackLink('Watching', onTap: () => backTo(context, '/anime')),
            ])
          : _Show(show: show),
    );
  }
}

class _Show extends ConsumerWidget {
  const _Show({required this.show});

  final AnimeShow show;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meta = [
      if (show.titleNative != null) show.titleNative!,
      if (show.title != show.titleRomaji) show.titleRomaji,
      if (show.format != null) show.format!.replaceAll('_', ' '),
      if (show.season != null && show.seasonYear != null)
        '${show.season!.toLowerCase()} ${show.seasonYear}',
      progressLine(show),
      airingLine(show, DateTime.now()),
    ].join(' · ');
    final id = show.mediaId;
    final eps = episodeViews(
      show: show,
      deviceId: ref.watch(repoProvider).deviceId,
      files: ref.watch(showEpisodesProvider(id)).value ?? const [],
      positions: ref.watch(showPositionsProvider(id)).value ?? const [],
      requests: ref.watch(animeRequestsProvider).value ?? const [],
      offers: ref.watch(feedOffersProvider).value?[id] ?? const [],
    );
    final windows = Platform.isWindows;
    return ListView(padding: pagePadding(context), children: [
      Align(
          alignment: Alignment.centerLeft,
          child: BackLink('Watching', onTap: () => backTo(context, '/anime'))),
      const SizedBox(height: 12),
      DetailHero(
        cover: (size) =>
            AnimeCover(show: show, width: size * 2 / 3, height: size),
        kind: 'anime',
        title: show.title,
        meta: meta,
        actions: [
          AnimeStateChip(show),
          if (windows)
            OutlinedButton.icon(
                onPressed: () =>
                    unawaited(openInBrowser(aniListPage(show.mediaId))),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Open on AniList')),
        ],
      ),
      const SizedBox(height: 28),
      const SectionTitle('Episodes'),
      const SizedBox(height: 8),
      if (eps.isEmpty)
        const MutedText('No episode has aired yet.')
      else
        for (final v in eps) EpisodeRow(show: show, view: v),
      const SizedBox(height: 20),
      UvCard(gap: 6, children: [
        const SectionTitle('Getting episodes'),
        MutedText(windows
            ? 'From your feeds, your folders, a search on nyaa.si and links '
                'you add. Nothing downloads until you click.'
            : 'Episodes play on your PC for now. A link you add here is '
                'downloaded by your PC.'),
        const SizedBox(height: 6),
        Wrap(spacing: 10, runSpacing: 8, children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.search_rounded, size: 18),
            label: const Text('Find episodes'),
            onPressed: () =>
                unawaited(showFindEpisodesDialog(context, ref, show)),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.add_link_rounded, size: 18),
            label: const Text('Add a link'),
            onPressed: () =>
                unawaited(showAddLinkDialog(context, ref, mediaId: id)),
          ),
        ]),
      ]),
      const SizedBox(height: 16),
      const MutedText('Progress comes from AniList: change it there.'),
    ]);
  }
}

/// One episode: its state, and Play, Download or its progress.
class EpisodeRow extends ConsumerWidget {
  const EpisodeRow({super.key, required this.show, required this.view});

  final AnimeShow show;
  final EpisodeView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = view;
    final windows = Platform.isWindows;
    final watched = v.watchedOnAniList || v.watchedHere;
    final (IconData icon, Color color) = watched
        ? (Icons.check_circle_rounded, Uv.muted)
        : v.next
            ? (Icons.play_circle_outline_rounded, Inks.blue)
            : v.aired
                ? (Icons.circle_outlined, Uv.text)
                : (Icons.schedule_rounded, Uv.muted);
    final Widget trailing = switch (v.where) {
      EpisodeWhere.here when windows => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                [
                  if (v.resumeAt != null)
                    'stopped at ${formatDuration(v.resumeAt!)}',
                  if (v.watchedHere) 'watched here',
                  formatBytes(v.fileHere!.size),
                ].join(' · '),
                style: const TextStyle(fontSize: 12, color: Uv.muted)),
            const SizedBox(width: 10),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Play'),
              onPressed: () =>
                  context.push('/anime/play/${show.mediaId}/${v.episode}'),
            ),
          ],
        ),
      EpisodeWhere.here || EpisodeWhere.elsewhere => _label(
          windows ? 'on another device' : 'on your PC', Inks.blue),
      EpisodeWhere.downloading => _Progress(v.request!),
      EpisodeWhere.offered when windows => _Offer(v.offer!),
      EpisodeWhere.offered => _label('available · get it on your PC', Uv.muted),
      EpisodeWhere.none => _label(
          watched
              ? (v.watchedOnAniList ? 'watched' : 'watched here')
              : v.next
                  ? 'up next'
                  : v.aired
                      ? 'aired'
                      : 'not aired yet',
          v.next ? Inks.blue : Uv.muted),
    };
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: v.next ? Uv.surface : null,
        border: Border(
          top: const BorderSide(color: Uv.border),
          left: BorderSide(
              color: v.next ? Inks.blue : Colors.transparent, width: 2),
        ),
      ),
      child: Row(children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 14),
        Expanded(
          child: Text('Episode ${v.episode}',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: v.next ? FontWeight.w600 : FontWeight.w400,
                  color: watched || !v.aired ? Uv.muted : Uv.text)),
        ),
        Flexible(child: Align(alignment: Alignment.centerRight, child: trailing)),
      ]),
    );
  }

  static Widget _label(String text, Color color) => Text(text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: color));
}

class _Progress extends ConsumerWidget {
  const _Progress(this.request);
  final AnimeRequest request;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final share = request.share;
    final waiting = request.requestState == RequestState.waiting;
    final text = waiting
        ? (Platform.isWindows ? 'waiting' : 'waiting for your PC')
        : share == null
            ? 'starting'
            : 'downloading · ${(share * 100).floor()} %';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(text, style: const TextStyle(fontSize: 12, color: Inks.orange)),
      if (share != null && !waiting) ...[
        const SizedBox(width: 10),
        SizedBox(
          width: 80,
          child: LinearProgressIndicator(
              value: share,
              minHeight: 3,
              color: Inks.orange,
              borderRadius: BorderRadius.circular(3)),
        ),
      ],
    ]);
  }
}

class _Offer extends ConsumerWidget {
  const _Offer(this.offer);
  final FeedOffer offer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = offer;
    final info = [
      o.feedName,
      if (o.release.resolution != null) '${o.release.resolution}p',
      if (o.release.group != null) o.release.group!,
      if (o.item.size != null) formatBytes(o.item.size!),
      if (o.release.batch) 'batch',
    ].join(' · ');
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(
        child: Text(info,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Uv.muted)),
      ),
      const SizedBox(width: 10),
      OutlinedButton(
        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
        onPressed: () => unawaited(confirmFeedDownload(context, ref, o)),
        child: const Text('Download'),
      ),
    ]);
  }
}
