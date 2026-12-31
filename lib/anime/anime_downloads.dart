import '../data/repo/anime_video_store.dart';
import '../data/repo/episode_repository.dart';
import '../video/aria2.dart';
import '../video/video_downloads.dart';

export '../video/video_downloads.dart'
    show LiveDownload, PhoneDownloadPrefs, TorrentPrefs, freeEpisodePath;
export '../video/video_files.dart' show safeName;

/// Anime's downloads: [VideoDownloads] over the shows and episodes of
/// AniList, filed as `Anime/<Show>/<Show> - 06.mkv`.
class AnimeDownloads extends VideoDownloads {
  AnimeDownloads({
    required EpisodeRepository episodes,
    required super.aria2,
    required String animeRoot,
    required super.incomingRoot,
    required Future<String?> Function(int mediaId) showTitle,
    super.takeUnclaimed,
    super.maxActive,
    super.every,
    super.claimDelay,
    super.engineTimeout,
    super.nowMillis,
  }) : super(
            store: AnimeVideoStore(episodes, showTitle: showTitle),
            root: animeRoot);

  /// See [VideoDownloads.pickFiles].
  static List<Aria2File> pickFiles(List<Aria2File> files, List<int> wanted) =>
      VideoDownloads.pickFiles(files, [
        for (final e in wanted) (season: 0, number: e)
      ], AnimeVideoStore.episodeNo);
}

/// The download queue and what runs it: aria2 on the PC, the built-in
/// engine on the iPhone (no [daemon] there).
class AnimeTorrents {
  AnimeTorrents(this.daemon, this.downloads);
  final Aria2Daemon? daemon;
  final AnimeDownloads downloads;
}
