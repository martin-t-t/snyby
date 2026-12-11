import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/episode_repository.dart';
import '../providers.dart';
import 'anilist.dart';
import 'anime_service.dart';

final animeRepoProvider =
    Provider<AnimeRepository>((ref) => AnimeRepository(ref.watch(repoProvider)));

/// Episode files, positions, feeds and downloads (0.7.1).
final episodeRepoProvider = Provider<EpisodeRepository>(
    (ref) => EpisodeRepository(ref.watch(repoProvider)));

/// Every device's files for one show.
final showEpisodesProvider =
    StreamProvider.family<List<AnimeEpisode>, int>((ref, mediaId) =>
        ref.watch(episodeRepoProvider).watchEpisodes(mediaId));

/// Where you stopped in each episode of one show.
final showPositionsProvider =
    StreamProvider.family<List<AnimeWatchData>, int>((ref, mediaId) =>
        ref.watch(episodeRepoProvider).watchPositions(mediaId));

/// Every live episode file (for the Watching chips).
final allEpisodesProvider = StreamProvider<List<AnimeEpisode>>(
    (ref) => ref.watch(episodeRepoProvider).watchAllEpisodes());

/// Downloads, newest first.
final animeRequestsProvider = StreamProvider<List<AnimeRequest>>(
    (ref) => ref.watch(episodeRepoProvider).watchRequests());

/// Your feeds.
final animeFeedsProvider = StreamProvider<List<AnimeSource>>(
    (ref) => ref.watch(episodeRepoProvider).watchFeeds());

/// AniList over the network; tests override it with a fake transport.
final aniListClientProvider = Provider<AniListClient>((ref) => AniListClient());

final animeServiceProvider = Provider<AnimeService>((ref) {
  final s = AnimeService(
      anime: ref.watch(animeRepoProvider),
      client: ref.watch(aniListClientProvider));
  ref.onDispose(s.dispose);
  return s;
});

final animeStatusProvider = StreamProvider<AnimeStatus>(
    (ref) => ref.watch(animeServiceProvider).watchStatus());

/// The AniList username, null when none is set.
final aniListUserProvider = StreamProvider<String?>(
    (ref) => ref.watch(animeRepoProvider).watchUserName());

/// The Watching list, most recently updated first.
final watchingProvider = StreamProvider.autoDispose<List<AnimeShow>>(
    (ref) => ref.watch(animeRepoProvider).watchWatching());

final animeShowProvider = StreamProvider.autoDispose.family<AnimeShow?, int>(
    (ref, id) => ref.watch(animeRepoProvider).watchShow(id));
