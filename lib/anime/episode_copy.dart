import 'dart:io';

import '../data/db/database.dart';
import '../data/repo/anime_video_store.dart';
import '../data/repo/episode_repository.dart';
import '../video/video_copy.dart';
import '../video/video_files.dart';

/// Copies [deviceId]'s file of an episode into a file (resuming).
typedef EpisodeFetch = Future<void> Function(
    String deviceId, int mediaId, int episode, File dest,
    {void Function(int received, int? total)? onProgress});

/// The folder of a show's copied episodes on this device.
String showFolder(String animeRoot, int mediaId) =>
    copiesFolder(animeRoot, '$mediaId');

/// The file name of [path], written on Windows or here.
String episodeFileName(String path) => videoFileName(path);

/// Where this device's episode file is now (see [videoFileHere]).
String? episodeFileHere(String animeRoot, AnimeEpisode row) =>
    fileOnDisk(animeRoot, AnimeFile(row));

/// Copies episodes from the PC to this device (see [VideoCopier]).
class EpisodeCopier extends VideoCopier {
  EpisodeCopier({
    required EpisodeRepository eps,
    required EpisodeFetch fetch,
    required String animeRoot,
  }) : super(
          store: AnimeVideoStore(eps),
          root: animeRoot,
          fetchVideo: (device, ref, dest, {onProgress}) => fetch(
              device, int.parse(ref.showId), ref.number, dest,
              onProgress: onProgress),
        );

  VideoCopy? copyOf(int mediaId, int episode) =>
      copyFor(animeRef(mediaId, episode));

  Future<void> copy(AnimeEpisode from) => copyVideo(AnimeFile(from));

  void dismiss(int mediaId, int episode) =>
      dismissCopy(animeRef(mediaId, episode));

  Future<void> remove(AnimeEpisode here) => removeVideo(AnimeFile(here));
}
