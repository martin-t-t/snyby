import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../data/db/database.dart';
import '../data/repo/anime_video_store.dart';
import '../data/repo/episode_repository.dart';
import '../video/video_folder_move.dart';

export '../video/video_folder_move.dart' show checkEpisodesFolder;

final _log = Logger('anime.folder');

/// Where downloaded episodes go on this PC: a folder the user
/// picks, kept in a device pref (each PC its own).
///
/// Before, episodes went to `<library folder>\Anime`; since the music
/// folder became the whole library (0.7.9) that put them inside the
/// user's music. A PC that already downloaded episodes there keeps that
/// folder; a new one starts with `%USERPROFILE%\Videos\Anime`.
abstract final class EpisodesFolder {
  static const prefKey = 'anime_episodes_folder';

  /// The folder used before the choice existed.
  static String legacy(String libraryRoot) => p.join(libraryRoot, 'Anime');

  /// The default for a PC that never downloaded an episode.
  static String? videos(String userProfile) =>
      userProfile.isEmpty ? null : p.join(userProfile, 'Videos', 'Anime');

  /// The folder to use: the one chosen ([saved]), else the old one when
  /// episodes were already downloaded into it ([downloaded]: paths of this
  /// PC's downloaded episodes), else `Videos\Anime`.
  static String pick({
    required String? saved,
    required String libraryRoot,
    required String userProfile,
    required Iterable<String> downloaded,
  }) {
    if (saved != null && saved.trim().isNotEmpty) return saved;
    final old = legacy(libraryRoot);
    if (downloaded.any((f) => p.isWithin(old, f))) return old;
    return videos(userProfile) ?? old;
  }

  /// Reads the folder for this PC, deciding it (and saving the decision)
  /// on the first start of a version that has the setting, so it no
  /// longer depends on the library folder.
  static Future<String> resolve(EpisodeRepository episodes,
      {required String libraryRoot, required String userProfile}) async {
    final repo = episodes.repo;
    final saved = await repo.pref(prefKey);
    if (saved != null && saved.trim().isNotEmpty) return saved;
    final files = await episodes.filesHere();
    final folder = pick(
      saved: null,
      libraryRoot: libraryRoot,
      userProfile: userProfile,
      downloaded: [
        for (final f in files)
          if (f.source != EpisodeSource.folder.name) f.path
      ],
    );
    await repo.setPref(prefKey, folder);
    _log.info('episodes folder: $folder');
    return folder;
  }
}

/// The episode files [moveEpisodes] would move from [from] (see
/// [videosIn]).
List<AnimeEpisode> episodesIn(String from, Iterable<AnimeEpisode> files) => [
      for (final f in videosIn(from, [for (final f in files) AnimeFile(f)]))
        f.row
    ];

typedef EpisodeMove = VideoMove;

/// Moves the episodes SnyBy saved in [from] to the same place under [to],
/// then [record]s each new path (see [moveVideos]).
Future<EpisodeMove> moveEpisodes({
  required String from,
  required String to,
  required List<AnimeEpisode> files,
  required Future<void> Function(AnimeEpisode row, String path) record,
  void Function(int done, int total)? onProgress,
}) =>
    moveVideos(
      from: from,
      to: to,
      files: [for (final f in files) AnimeFile(f)],
      record: (f, path) => record(f.row, path),
      onProgress: onProgress,
    );
