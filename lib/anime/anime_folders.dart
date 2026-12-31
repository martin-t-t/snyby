import 'package:path/path.dart' as p;

import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/anime_video_store.dart';
import '../data/repo/episode_repository.dart';
import '../video/video_folders.dart';
import 'release_name.dart';

export '../video/video_folders.dart'
    show FoundFile, ListVideos, listVideosOnDisk;

/// A file matched to a show's episode.
class FolderMatch {
  const FolderMatch(this.file, this.mediaId, this.episode, {this.byHand = false});
  final FoundFile file;
  final int mediaId;
  final int episode;

  /// You matched it yourself.
  final bool byHand;
}

class FolderScan {
  const FolderScan({required this.matched, required this.unmatched});
  final List<FolderMatch> matched;
  final List<FoundFile> unmatched;
}

/// Anime's folders: files matched to the shows on your list.
class AnimeFolders extends VideoFolders {
  AnimeFolders(EpisodeRepository episodes, {super.list})
      : super(AnimeVideoStore(episodes),
            foldersPref: foldersKey, matchesPref: matchesKey);

  static const foldersKey = 'anime_folders';

  /// Files you matched by hand: path → "mediaId|episode".
  static const matchesKey = 'anime_folder_matches';

  /// Matches a file yourself; it is kept for the next scans.
  Future<void> matchByHand(String path, int mediaId, int episode) =>
      rememberMatch(path, animeRef(mediaId, episode));

  /// Reads the folders and matches each video file to a show on your list.
  /// A file whose name has no show in it is tried with its folder's name.
  Future<FolderScan> scan(List<AnimeShow> shows) async =>
      _view(await _scan(shows));

  /// Scans, records what matched, and forgets folder files that are gone
  /// or no longer in a folder. Returns the scan.
  Future<FolderScan> rescan(List<AnimeShow> shows) async {
    final scan = await _scan(shows);
    await record(scan);
    return _view(scan);
  }

  Future<VideoScan> _scan(List<AnimeShow> shows) {
    final titles = [
      for (final s in shows)
        ShowTitles(s.mediaId, [
          s.titleRomaji,
          if (s.titleEnglish != null) s.titleEnglish!,
          if (s.titleNative != null) s.titleNative!,
          ...s.synonymList,
        ])
    ];
    return scanWith((path) {
      final m = _match(path, titles);
      return m == null ? null : animeRef(m.$1, m.$2);
    });
  }

  static FolderScan _view(VideoScan s) => FolderScan(
        matched: [
          for (final m in s.matched)
            FolderMatch(m.file, int.parse(m.ref.showId), m.ref.number,
                byHand: m.byHand)
        ],
        unmatched: s.unmatched,
      );

  /// A folder named for a season: "Season 2", "S02".
  static final _seasonDir =
      RegExp(r'^(?:season\s*(\d{1,2})|s(\d{1,2}))$', caseSensitive: false);

  static (int, int)? _match(String path, List<ShowTitles> titles) {
    final r = ReleaseName.parse(p.basename(path));
    final ep = r.episode;
    if (ep == null || r.batch) return null;
    var id = matchShow(r, titles);
    if (id == null) {
      // "Show Title/05.mkv" or "Show Title/Season 2/05.mkv".
      final names = [
        for (final d in [p.dirname(path), p.dirname(p.dirname(path))])
          p.basename(d)
      ];
      final dirs = [for (final n in names) ReleaseName.parse(n)];
      int? seasonOf(String n) {
        final m = _seasonDir.firstMatch(n.trim());
        return m == null ? null : int.parse(m.group(1) ?? m.group(2)!);
      }

      final season = r.season ??
          names.map(seasonOf).whereType<int>().firstOrNull ??
          dirs.map((d) => d.season).whereType<int>().firstOrNull;
      for (final d in dirs) {
        id = matchShow(
            ReleaseName(raw: d.raw, title: d.title, season: season), titles);
        if (id != null) break;
      }
    }
    return id == null ? null : (id, ep);
  }
}
