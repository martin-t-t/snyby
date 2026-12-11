import 'dart:io';

import 'package:logging/logging.dart';

import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/episode_repository.dart';
import 'episode_copy.dart';
import 'release_name.dart';

final _log = Logger('anime.files');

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

/// Deletes [files] from this device's disk and forgets them. A file that
/// is already gone is only forgotten; one that can't be deleted (in use,
/// say) stays recorded and is returned.
Future<List<AnimeEpisode>> deleteEpisodeFiles(
  EpisodeRepository eps,
  String animeRoot,
  Iterable<AnimeEpisode> files,
) async {
  final failed = <AnimeEpisode>[];
  for (final f in files) {
    if (f.deviceId != eps.deviceId) continue;
    // On the iPhone the recorded path may be stale: look again.
    final path = episodeFileHere(animeRoot, f);
    if (path != null && !isVideoPath(path)) {
      // Never a file other than a video, whatever the row says.
      _log.warning('not deleting $path: not a video');
      failed.add(f);
      continue;
    }
    if (path != null) {
      try {
        await File(path).delete();
      } on FileSystemException catch (e) {
        _log.warning('could not delete $path', e);
        failed.add(f);
        continue;
      }
    }
    await eps.removeEpisodeFile(f.mediaId, f.episode);
  }
  return failed;
}
