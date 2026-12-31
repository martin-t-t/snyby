import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/kept_pictures.dart';
import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/anime_video_store.dart';
import '../data/repo/episode_repository.dart';
import '../video/video_store.dart' show VideoStore;
import '../providers.dart';
import '../catalog/ytmusic.dart';
import 'anilist.dart';
import 'anime_downloads.dart';
import 'anime_folders.dart';
import 'anime_music.dart';
import 'anime_service.dart';
import 'anime_themes.dart';
import 'episode_copy.dart';
import 'episode_views.dart';
import 'episodes_folder.dart';
import 'feeds.dart';

final animeRepoProvider =
    Provider<AnimeRepository>((ref) => AnimeRepository(ref.watch(repoProvider)));

/// Episode files, positions, feeds and downloads (0.7.1).
final episodeRepoProvider = Provider<EpisodeRepository>(
    (ref) => EpisodeRepository(ref.watch(repoProvider)));

/// The same, as the player asks for them.
final animeVideoStoreProvider = Provider<VideoStore>(
    (ref) => AnimeVideoStore(ref.watch(episodeRepoProvider)));

/// Copies of episodes from the PC (0.7.8). Null without sync.
final episodeCopierProvider = Provider<EpisodeCopier?>((ref) {
  final sync = ref.watch(syncProvider);
  if (sync == null) return null;
  final copier = EpisodeCopier(
    eps: ref.watch(episodeRepoProvider),
    animeRoot: ref.watch(servicesProvider).paths.animeRoot,
    fetch: (device, id, ep, dest, {onProgress}) =>
        sync.copyEpisode(device, id, ep, dest, onProgress: onProgress),
  );
  ref.onDispose(copier.dispose);
  return copier;
});

/// Where downloaded episodes go on this device (on the PC, the folder
/// chosen in Settings; main.dart reads it at start).
final episodesFolderProvider =
    NotifierProvider<EpisodesFolderNotifier, String>(EpisodesFolderNotifier.new);

class EpisodesFolderNotifier extends Notifier<String> {
  @override
  String build() => ref.watch(servicesProvider).paths.animeRoot;

  /// Uses [folder] from now on: downloads that finish after go there, no
  /// restart needed. Files already saved stay where they are (see
  /// [moveEpisodes]).
  Future<void> set(String folder) async {
    await ref.read(repoProvider).setPref(EpisodesFolder.prefKey, folder);
    ref.read(servicesProvider).paths.animeRoot = folder;
    ref.read(animeTorrentsProvider)?.downloads.root = folder;
    ref.read(episodeCopierProvider)?.root = folder;
    state = folder;
  }
}

/// Every device's files for one show.
final showEpisodesProvider =
    StreamProvider.family<List<AnimeEpisode>, int>((ref, mediaId) =>
        ref.watch(episodeRepoProvider).watchEpisodes(mediaId));

/// Where you stopped in each episode of one show.
final showPositionsProvider =
    StreamProvider.family<List<AnimeWatchData>, int>((ref, mediaId) =>
        ref.watch(episodeRepoProvider).watchPositions(mediaId));

/// Every live episode file (for the Watching chips).
final allPositionsProvider = StreamProvider<List<AnimeWatchData>>(
    (ref) => ref.watch(episodeRepoProvider).watchAllPositions());

final allEpisodesProvider = StreamProvider<List<AnimeEpisode>>(
    (ref) => ref.watch(episodeRepoProvider).watchAllEpisodes());

/// This device's episode files, all shows (the Downloaded page).
final filesHereProvider = StreamProvider<List<AnimeEpisode>>(
    (ref) => ref.watch(episodeRepoProvider).watchFilesHere());

/// Every show SnyBy knows, by id (titles on the Downloaded page).
final allShowsProvider = StreamProvider<Map<int, AnimeShow>>((ref) => ref
    .watch(animeRepoProvider)
    .watchAllShows()
    .map((l) => {for (final s in l) s.mediaId: s}));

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

/// What AniList finds for some words, any anime.
final animeSearchProvider = FutureProvider.autoDispose
    .family<List<AniListEntry>, String>(
        (ref, words) => ref.watch(aniListClientProvider).search(words),
        retry: (_, _) => null);

/// The AniList username, null when none is set.
final aniListUserProvider = StreamProvider<String?>(
    (ref) => ref.watch(animeRepoProvider).watchUserName());

/// The download queue (0.7.1) and what runs it: aria2 on the PC, the
/// built-in engine on the iPhone (0.7.10); main.dart provides them.
final animeTorrentsProvider = Provider<AnimeTorrents?>((ref) => null);

/// iPhone: whether the episodes asked for here download here.
final onPhoneProvider = FutureProvider<bool>((ref) async {
  final t = ref.watch(animeTorrentsProvider);
  return t != null &&
      t.daemon == null &&
      await PhoneDownloadPrefs.onPhone(ref.watch(repoProvider).pref);
});

/// Who runs a download asked for now: this iPhone when it downloads its
/// own; otherwise null, for whichever PC takes it.
Future<String?> newRequestRunBy(WidgetRef ref) async =>
    await ref.read(onPhoneProvider.future)
        ? ref.read(episodeRepoProvider).deviceId
        : null;

/// Speeds, peers and seeding of what runs here, by request id.
final liveDownloadsProvider =
    StreamProvider<Map<String, LiveDownload>>((ref) async* {
  final d = ref.watch(animeTorrentsProvider)?.downloads;
  if (d == null) return;
  yield d.liveNow;
  yield* d.live;
});

/// Release feeds you added (0.7.1), checked on the PC; main.dart provides
/// it.
final feedServiceProvider = Provider<FeedService?>((ref) => null);

/// What your feeds offer, per show, best first.
final feedOffersProvider =
    StreamProvider<Map<int, List<FeedOffer>>>((ref) async* {
  final f = ref.watch(feedServiceProvider);
  if (f == null) return;
  yield f.offersNow;
  yield* f.offers;
});

/// What a show's card says about its next episode. The card is drawn
/// again only when that changes, not at every step of any download.
final nextEpisodeProvider = Provider.autoDispose
    .family<NextEpisode?, AnimeShow>((ref, show) => nextEpisode(
          show: show,
          deviceId: ref.watch(repoProvider).deviceId,
          files: ref.watch(allEpisodesProvider).value ?? const [],
          positions: ref.watch(allPositionsProvider).value ?? const [],
          requests: ref.watch(animeRequestsProvider).value ?? const [],
          offers:
              ref.watch(feedOffersProvider).value?[show.mediaId] ?? const [],
        ));

/// The shows' covers, kept on disk once seen.
final animeCoversProvider = Provider<KeptPictures>((ref) => KeptPictures(
    dir: Directory(
        p.join(ref.watch(servicesProvider).paths.appSupport, 'anime_covers'))));

/// The Watching list, most recently updated first.
final watchingProvider = StreamProvider.autoDispose<List<AnimeShow>>(
    (ref) => ref.watch(animeRepoProvider).watchWatching());

final animeShowProvider = StreamProvider.autoDispose.family<AnimeShow?, int>(
    (ref, id) => ref.watch(animeRepoProvider).watchShow(id));

/// Folders you already have (0.7.1), this device's own.
final animeFoldersProvider = Provider<AnimeFolders>((ref) =>
    AnimeFolders(ref.watch(episodeRepoProvider)));

class FolderScanState {
  const FolderScanState({this.folders = const [], this.scan, this.scanning = false});
  final List<String> folders;
  final FolderScan? scan;
  final bool scanning;
}

/// The folders and the last scan; [FolderScanner.rescan] runs one.
final folderScanProvider =
    NotifierProvider<FolderScanner, FolderScanState>(FolderScanner.new);

class FolderScanner extends Notifier<FolderScanState> {
  @override
  FolderScanState build() {
    unawaited(Future(() async {
      final f = await ref.read(animeFoldersProvider).folders();
      if (ref.mounted) state = FolderScanState(folders: f, scan: state.scan);
    }));
    return const FolderScanState();
  }

  AnimeFolders get _folders => ref.read(animeFoldersProvider);

  Future<void> add(String folder) async {
    await _folders.addFolder(folder);
    await rescan();
  }

  Future<void> remove(String folder) async {
    await _folders.removeFolder(folder);
    await rescan();
  }

  Future<void> matchByHand(String path, int mediaId, int episode) async {
    await _folders.matchByHand(path, mediaId, episode);
    await rescan();
  }

  /// Reads the folders again against the shows on your list.
  Future<void> rescan() async {
    if (state.scanning) return;
    final folders = await _folders.folders();
    state = FolderScanState(folders: folders, scan: state.scan, scanning: true);
    try {
      final shows = await ref.read(animeRepoProvider).watchWatching().first;
      final scan = await _folders.rescan(shows);
      if (ref.mounted) state = FolderScanState(folders: folders, scan: scan);
    } on Object {
      if (ref.mounted) state = FolderScanState(folders: folders, scan: state.scan);
      rethrow;
    }
  }
}

final animeThemesReaderProvider =
    Provider<AnimeThemesReader>((ref) => AnimeThemesReader());

/// A show's openings and endings, read once while SnyBy runs (its Music
/// page's Retry reads them again).
final animeThemesProvider = FutureProvider.family<List<AnimeTheme>, int>(
    (ref, mediaId) async {
  final reader = ref.watch(animeThemesReaderProvider);
  final show = await ref.watch(animeRepoProvider).watchShow(mediaId).first;
  return reader.themes(mediaId,
      titles: show == null ? const [] : showTitles(show),
      year: show?.seasonYear);
}, retry: (_, _) => null);

/// Adds openings and endings to Music. Null without downloads.
final animeMusicProvider = Provider<AnimeMusic?>((ref) {
  final d = ref.watch(downloadsProvider);
  if (d == null) return null;
  return AnimeMusic(
      repo: ref.watch(repoProvider),
      catalog: d.catalog,
      add: d.add,
      sourceKeysIn: d.imports.sourceKeysIn);
});

/// The songs already found for a show's themes, by theme id.
final themeSongsProvider =
    FutureProvider.autoDispose.family<Map<int, String>, int>((ref, id) async {
  final music = ref.watch(animeMusicProvider);
  if (music == null) return const {};
  return music.known(await ref.watch(animeThemesProvider(id).future));
}, retry: (_, _) => null);

/// A show's soundtrack albums on YouTube Music.
final animeSoundtrackProvider =
    FutureProvider.family<List<CatalogAlbum>, int>((ref, mediaId) async {
  final d = ref.watch(downloadsProvider);
  if (d == null) return const [];
  final show =
      await ref.watch(animeRepoProvider).watchShow(mediaId).first;
  return show == null ? const [] : findSoundtracks(d.catalog, show);
}, retry: (_, _) => null);
