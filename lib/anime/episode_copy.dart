import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../data/db/database.dart';
import '../data/repo/episode_repository.dart';

final _log = Logger('anime.copy');

/// Copies [deviceId]'s file of an episode into a file (resuming).
typedef EpisodeFetch = Future<void> Function(
    String deviceId, int mediaId, int episode, File dest,
    {void Function(int received, int? total)? onProgress});

/// One copy in progress, or failed.
class EpisodeCopy {
  EpisodeCopy(this.mediaId, this.episode);
  final int mediaId;
  final int episode;
  int received = 0;
  int? total;
  String? error;

  double? get share =>
      total == null || total == 0 ? null : (received / total!).clamp(0.0, 1.0);
}

/// The folder of a show's copied episodes on this device.
String showFolder(String animeRoot, int mediaId) =>
    p.join(animeRoot, '$mediaId');

/// The file name of [path], written on Windows or here.
String episodeFileName(String path) =>
    path.contains(r'\') ? p.windows.basename(path) : p.basename(path);

/// Where this device's episode file is now. On the iPhone the app's folder
/// moves with each update, so a recorded path may be stale: the file is
/// looked for again by its name in [animeRoot] — in the show's folder of
/// copies (`<mediaId>`), in the folder the path named (downloads go to
/// `<Show>/<Show> - 06.mkv`), then in any folder right inside it.
String? episodeFileHere(String animeRoot, AnimeEpisode row) {
  if (File(row.path).existsSync()) return row.path;
  final name = episodeFileName(row.path);
  if (!_plainName(name)) return null;
  String? at(String dir) {
    final f = p.join(dir, name);
    return File(f).existsSync() ? f : null;
  }

  final byId = at(showFolder(animeRoot, row.mediaId));
  if (byId != null) return byId;
  final folder = episodeFileName(_parentOf(row.path));
  if (_plainName(folder)) {
    final byShow = at(p.join(animeRoot, folder));
    if (byShow != null) return byShow;
  }
  try {
    for (final d in Directory(animeRoot).listSync(followLinks: false)) {
      if (d is! Directory) continue;
      final f = at(d.path);
      if (f != null) return f;
    }
  } on FileSystemException {
    // No episodes folder here (yet).
  }
  return null;
}

/// A file or folder name that stays where it is joined.
bool _plainName(String s) =>
    s.isNotEmpty && s != '.' && s != '..' && !s.contains(RegExp(r'[/\\]'));

/// The folder of [path], written on Windows or here.
String _parentOf(String path) =>
    path.contains(r'\') ? p.windows.dirname(path) : p.dirname(path);

/// Copies episodes from the PC to this device (0.7.8: the iPhone plays
/// what it has), one at a time, and removes copies to free space.
class EpisodeCopier extends ChangeNotifier {
  EpisodeCopier(
      {required this.eps, required this.fetch, required this.animeRoot});

  final EpisodeRepository eps;
  final EpisodeFetch fetch;

  /// This device's episodes folder (changed by Settings on the PC).
  String animeRoot;

  final _copies = <String, EpisodeCopy>{};
  Future<void> _queue = Future.value();

  static String _key(int mediaId, int episode) => '$mediaId|$episode';

  /// The copy of an episode in progress (or failed), if any.
  EpisodeCopy? copyOf(int mediaId, int episode) =>
      _copies[_key(mediaId, episode)];

  /// Copies [from] (another device's file) here. Waits behind the copies
  /// already asked for.
  Future<void> copy(AnimeEpisode from) {
    final key = _key(from.mediaId, from.episode);
    final running = _copies[key];
    if (running != null && running.error == null) return _queue;
    final c = EpisodeCopy(from.mediaId, from.episode)..total = from.size;
    _copies[key] = c;
    notifyListeners();
    return _queue = _queue.then((_) => _run(from, c));
  }

  Future<void> _run(AnimeEpisode from, EpisodeCopy c) async {
    final dir = Directory(showFolder(animeRoot, from.mediaId));
    final name = episodeFileName(from.path);
    final dest = File(p.join(dir.path, name));
    final part = File('${dest.path}.part');
    try {
      await dir.create(recursive: true);
      var last = DateTime.now();
      await fetch(from.deviceId, from.mediaId, from.episode, part,
          onProgress: (got, total) {
        c
          ..received = got
          ..total = total ?? c.total;
        final now = DateTime.now();
        if (now.difference(last).inMilliseconds >= 250) {
          last = now;
          notifyListeners();
        }
      });
      final size = await part.length();
      if (from.size > 0 && size != from.size) {
        throw StateError('got $size of ${from.size} bytes');
      }
      if (dest.existsSync()) await dest.delete();
      await part.rename(dest.path);
      await eps.addEpisodeFile(
        mediaId: from.mediaId,
        episode: from.episode,
        path: dest.path,
        size: size,
        source: EpisodeSource.copy,
        durationMs: from.durationMs,
        releaseName: from.releaseName,
      );
      _copies.remove(_key(from.mediaId, from.episode));
      _log.info('copied ${from.mediaId} episode ${from.episode} ($size bytes)');
    } on Object catch (e) {
      _log.warning('copy of ${from.mediaId} episode ${from.episode} failed', e);
      c.error = e is SocketException || e is HandshakeException
          ? 'Your PC can’t be reached. Open SnyBy on it, on the same Wi-Fi.'
          : '$e';
    }
    notifyListeners();
  }

  /// Forgets a failed copy (its partial file is kept to resume).
  void dismiss(int mediaId, int episode) {
    if (_copies.remove(_key(mediaId, episode)) != null) notifyListeners();
  }

  /// Deletes this device's copy of an episode.
  Future<void> remove(AnimeEpisode here) async {
    final path = episodeFileHere(animeRoot, here);
    if (path != null) {
      try {
        await File(path).delete();
      } on FileSystemException catch (e) {
        _log.warning('could not delete $path', e);
      }
    }
    await eps.removeEpisodeFile(here.mediaId, here.episode);
    notifyListeners();
  }
}
