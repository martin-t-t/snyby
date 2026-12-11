import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/hashing.dart';
import '../data/db/database.dart';
import '../data/repo/episode_repository.dart';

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

/// Why [to] cannot hold the downloaded episodes (null: it can). [from] is
/// the current folder; [appSupport] is SnyBy's own data folder (its
/// incoming downloads are deleted from there) and [libraryRoot] the music
/// folder (its `objects` store is SnyBy's, named by content).
///
/// The music folder itself is allowed: the music scan reads only audio
/// files, and a move of the music folder moves only songs.
Future<String?> checkEpisodesFolder(String to,
    {required String from,
    required String appSupport,
    required String libraryRoot}) async {
  final target = p.normalize(p.absolute(to));
  if (p.equals(target, p.normalize(p.absolute(from)))) {
    return 'This is already the episodes folder.';
  }
  if (p.split(target).length < 2) {
    return 'Choose a folder, not a whole drive.';
  }
  final support = p.normalize(p.absolute(appSupport));
  if (p.equals(target, support) || p.isWithin(support, target)) {
    return 'This is SnyBy\'s own data folder. Choose another one.';
  }
  final store = p.join(p.normalize(p.absolute(libraryRoot)), 'objects');
  if (p.equals(target, store) || p.isWithin(store, target)) {
    return 'This folder holds SnyBy\'s saved songs. Choose another one.';
  }
  try {
    await Directory(target).create(recursive: true);
    final probe = File(p.join(target, '.snyby-write-test'));
    await probe.writeAsString('ok');
    await probe.delete();
    return null;
  } on FileSystemException catch (e) {
    return 'SnyBy cannot write to this folder '
        '(${e.osError?.message ?? e.message}).';
  }
}

/// The episode files [moveEpisodes] would move from [from]: the ones SnyBy
/// saved there (downloads and copies). Files from your own folders
/// ("Anime folders") stay where they are.
List<AnimeEpisode> episodesIn(String from, Iterable<AnimeEpisode> files) => [
      for (final f in files)
        if (f.source != EpisodeSource.folder.name && p.isWithin(from, f.path))
          f
    ];

class EpisodeMove {
  const EpisodeMove({this.moved = 0, this.missing = 0, this.failed = 0});

  /// Moved, their new place recorded.
  final int moved;

  /// Not on disk any more; left as they were.
  final int missing;

  /// Could not be moved (in use, no space…): still where they were, and
  /// still playable there.
  final int failed;
}

/// Moves the episodes SnyBy saved in [from] to the same place under [to]
/// (`<Show>\<Show> - 06.mkv`), then [record]s each new path. One whose
/// place is taken by another file goes to `… (2).mkv`. Nothing is ever
/// deleted but a moved file's original (after a copy is checked) and the
/// folders it leaves empty. Safe to run again after an interruption.
Future<EpisodeMove> moveEpisodes({
  required String from,
  required String to,
  required List<AnimeEpisode> files,
  required Future<void> Function(AnimeEpisode row, String path) record,
  void Function(int done, int total)? onProgress,
}) async {
  final todo = episodesIn(from, files);
  var moved = 0, missing = 0, failed = 0, done = 0;
  onProgress?.call(0, todo.length);
  for (final row in todo) {
    final rel = p.relative(row.path, from: from);
    final src = File(row.path);
    try {
      if (!await src.exists()) {
        // Moved before an interruption, its new place not yet recorded.
        final there = File(p.join(to, rel));
        if (await there.exists() && await there.length() == row.size) {
          await record(row, there.path);
          moved++;
        } else {
          missing++;
        }
      } else {
        final dest = await _freePlace(src, p.join(to, rel));
        await _move(src, dest);
        await record(row, dest.path);
        await _removeEmptyParents(src.parent, from);
        moved++;
      }
    } on Object catch (e) {
      _log.warning('could not move ${row.path}', e);
      failed++;
    }
    done++;
    onProgress?.call(done, todo.length);
  }
  return EpisodeMove(moved: moved, missing: missing, failed: failed);
}

/// [want], or `… (2).ext` when another file is there. The same file
/// (copied before an interruption) counts as free.
Future<File> _freePlace(File src, String want) async {
  final ext = p.extension(want);
  final stem = want.substring(0, want.length - ext.length);
  final size = await src.length();
  var path = want;
  for (var n = 2;; n++) {
    final f = File(path);
    if (!await f.exists()) return f;
    if (await f.length() == size &&
        await sha256File(f.path) == await sha256File(src.path)) {
      return f;
    }
    path = '$stem ($n)$ext';
  }
}

/// Moves [src] to [dest]: a rename on the same drive, else a copy that is
/// checked before the original goes. A [dest] that exists is [src]'s own
/// copy (see [_freePlace]).
Future<void> _move(File src, File dest) async {
  await dest.parent.create(recursive: true);
  if (await dest.exists()) {
    await src.delete();
    return;
  }
  try {
    await src.rename(dest.path);
  } on FileSystemException {
    final size = await src.length();
    final part = File('${dest.path}.part');
    await src.copy(part.path);
    if (await part.length() != size) {
      await part.delete();
      throw FileSystemException('copy is incomplete', src.path);
    }
    await part.rename(dest.path);
    await src.delete();
  }
}

/// Removes [d] and its parents while they are empty, up to [root] (kept).
Future<void> _removeEmptyParents(Directory d, String root) async {
  var dir = d;
  while (p.isWithin(root, dir.path)) {
    try {
      if (!await dir.exists() || !await dir.list().isEmpty) return;
      await dir.delete();
    } on FileSystemException {
      return;
    }
    dir = dir.parent;
  }
}
