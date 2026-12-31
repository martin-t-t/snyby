import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/anime_video_store.dart';
import '../data/repo/episode_repository.dart';
import '../video/video_files.dart';

/// One show's episode files on this device (the Downloaded page).
class ShowFiles {
  const ShowFiles(
      {required this.mediaId, required this.title, required this.files});

  final int mediaId;

  /// The show's title, or "Show 123" (its id) when SnyBy doesn't know it.
  final String title;

  /// By episode.
  final List<AnimeEpisode> files;

  int get bytes => files.fold<int>(0, (a, f) => a + f.size);
}

/// This device's [files] grouped by show, shows by title (case ignored),
/// each show's files by episode. Files of other devices are left out.
List<ShowFiles> groupFilesByShow(
  List<AnimeEpisode> files, {
  required String deviceId,
  Map<int, AnimeShow> shows = const {},
}) {
  final by = <int, List<AnimeEpisode>>{};
  for (final f in files) {
    if (f.deleted || f.deviceId != deviceId) continue;
    (by[f.mediaId] ??= []).add(f);
  }
  final out = [
    for (final e in by.entries)
      ShowFiles(
        mediaId: e.key,
        title: shows[e.key]?.title ?? 'Show ${e.key}',
        files: e.value..sort((a, b) => a.episode.compareTo(b.episode)),
      ),
  ];
  out.sort((a, b) {
    final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return t != 0 ? t : a.mediaId.compareTo(b.mediaId);
  });
  return out;
}

/// The space all [shows] use.
int totalBytes(Iterable<ShowFiles> shows) =>
    shows.fold<int>(0, (a, s) => a + s.bytes);

/// Deletes [files] from this device's disk and forgets them (see
/// [deleteVideoFiles]); the ones that stay are returned.
Future<List<AnimeEpisode>> deleteEpisodeFiles(
  EpisodeRepository eps,
  String animeRoot,
  Iterable<AnimeEpisode> files,
) async =>
    [
      for (final f in await deleteVideoFiles(AnimeVideoStore(eps), animeRoot,
          [for (final f in files) AnimeFile(f)]))
        f.row
    ];
