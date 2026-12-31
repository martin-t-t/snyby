import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/hashing.dart';
import 'video_store.dart';

final _log = Logger('video.folder');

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

/// The files [moveVideos] would move from [from]: the ones SnyBy saved
/// there (downloads and copies). Files from your own folders stay where
/// they are.
List<F> videosIn<F extends VideoFile>(String from, Iterable<F> files) => [
      for (final f in files)
        if (!f.inOwnFolder && p.isWithin(from, f.path)) f
    ];

class VideoMove {
  const VideoMove({this.moved = 0, this.missing = 0, this.failed = 0});

  /// Moved, their new place recorded.
  final int moved;

  /// Not on disk any more; left as they were.
  final int missing;

  /// Could not be moved (in use, no space…): still where they were, and
  /// still playable there.
  final int failed;
}

/// Moves the videos SnyBy saved in [from] to the same place under [to]
/// (`<Show>\<Show> - 06.mkv`), then [record]s each new path. One whose
/// place is taken by another file goes to `… (2).mkv`. Nothing is ever
/// deleted but a moved file's original (after a copy is checked) and the
/// folders it leaves empty. Safe to run again after an interruption.
Future<VideoMove> moveVideos<F extends VideoFile>({
  required String from,
  required String to,
  required List<F> files,
  required Future<void> Function(F file, String path) record,
  void Function(int done, int total)? onProgress,
}) async {
  final todo = videosIn(from, files);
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
  return VideoMove(moved: moved, missing: missing, failed: failed);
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
