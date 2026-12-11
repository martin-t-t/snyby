import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../providers.dart';
import 'anilist.dart';
import 'anime_service.dart';

final animeRepoProvider =
    Provider<AnimeRepository>((ref) => AnimeRepository(ref.watch(repoProvider)));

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
