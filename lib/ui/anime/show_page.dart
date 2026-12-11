import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../widgets/uv_widgets.dart';
import 'anime_widgets.dart';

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

/// Anime › a show (0.7.0, spec §7.2): where the user is, and its episodes.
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

class _Show extends StatelessWidget {
  const _Show({required this.show});

  final AnimeShow show;

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (show.titleNative != null) show.titleNative!,
      if (show.title != show.titleRomaji) show.titleRomaji,
      if (show.format != null) show.format!.replaceAll('_', ' '),
      if (show.season != null && show.seasonYear != null)
        '${show.season!.toLowerCase()} ${show.seasonYear}',
      progressLine(show),
      airingLine(show, DateTime.now()),
    ].join(' · ');
    final eps = episodeStates(show);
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
        for (final (ep, state) in eps) _EpisodeRow(episode: ep, state: state),
      const SizedBox(height: 16),
      const MutedText('Progress comes from AniList: change it there. '
          'Downloading and watching episodes come in a later version.'),
    ]);
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.episode, required this.state});

  final int episode;
  final EpisodeState state;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (state) {
      EpisodeState.watched => (
          'watched',
          Uv.muted,
          Icons.check_circle_rounded
        ),
      EpisodeState.next => (
          'up next',
          Inks.blue,
          Icons.play_circle_outline_rounded
        ),
      EpisodeState.aired => ('aired', Uv.text, Icons.circle_outlined),
      EpisodeState.notAired => (
          'not aired yet',
          Uv.muted,
          Icons.schedule_rounded
        ),
    };
    final dim = state == EpisodeState.watched || state == EpisodeState.notAired;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Uv.border))),
      child: Row(children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 14),
        Expanded(
          child: Text('Episode $episode',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: state == EpisodeState.next
                      ? FontWeight.w600
                      : FontWeight.w400,
                  color: dim ? Uv.muted : Uv.text)),
        ),
        Text(label, style: TextStyle(fontSize: 12, color: color)),
      ]),
    );
  }
}
