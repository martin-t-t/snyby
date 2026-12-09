import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/hashing.dart';
import '../core/ids.dart';
import 'store_names.dart';

/// The files SnyBy owns (imports that copy, downloads, files from other
/// devices, rewritten files). Two layouts:
///
/// * content-addressed, `<root>/objects/ab/<hash>.<ext>` (iPhone, and
///   Windows libraries chosen before the music folder existed);
/// * [readable] (Windows music folder): `<root>/<Artist>/<Album>/<NN
///   Title>.<ext>`, next to the user's own files, never over one.
///
/// Either way the index (`local_files`, source 'store') records each file's
/// path relative to [root]: callers look paths up there, never rebuild them
/// from a hash. Rows with `objects/...` paths keep working in both layouts.
class ContentStore {
  ContentStore(this.root, {this.readable = false});

  final String root;

  /// New files get readable names (see [StoreName]).
  final bool readable;

  /// SnyBy's own working files (partial downloads): hidden from the music
  /// folder's scan (dot folder) in the readable layout.
  String get workDir => readable ? p.join(root, '.snyby') : root;

  static const audioExtensions = {
    'mp3', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav', 'aiff', 'wma', 'alac',
  };

  static bool isAudioExtension(String ext) =>
      audioExtensions.contains(ext.toLowerCase());

  /// Absolute path of the object for [hash] with extension [ext].
  String objectPath(String hash, String ext) {
    if (!isHexSha256(hash)) throw ArgumentError.value(hash, 'hash');
    final e = ext.toLowerCase();
    if (!audioExtensions.contains(e)) throw ArgumentError.value(ext, 'ext');
    return p.join(root, 'objects', hash.substring(0, 2), '$hash.$e');
  }

  /// [objectPath] relative to [root], POSIX separators (as stored in the DB).
  String relativeObjectPath(String hash, String ext) =>
      p.posix.joinAll(p.split(p.relative(objectPath(hash, ext), from: root)));

  /// Copies [src] into the store atomically (temp file + rename). Idempotent.
  Future<String> addCopy(String src, String hash, String ext) async {
    final dest = objectPath(hash, ext);
    if (await File(dest).exists()) return dest;
    await Directory(p.dirname(dest)).create(recursive: true);
    final tmp = '$dest.${newId()}.tmp';
    try {
      await File(src).copy(tmp);
      await File(tmp).rename(dest);
    } catch (_) {
      final t = File(tmp);
      if (await t.exists()) await t.delete();
      rethrow;
    }
    return dest;
  }

  /// Moves [src] into the store (copy + delete when crossing volumes). Idempotent.
  Future<String> addMove(String src, String hash, String ext) async {
    final dest = objectPath(hash, ext);
    if (await File(dest).exists()) {
      await File(src).delete();
      return dest;
    }
    await Directory(p.dirname(dest)).create(recursive: true);
    try {
      await File(src).rename(dest);
    } on FileSystemException {
      await addCopy(src, hash, ext);
      await File(src).delete();
    }
    return dest;
  }

  /// Puts [src] in the store ([move]: moves it, else copies it) and returns
  /// where, relative to [root] (POSIX separators, as the index stores it).
  /// `created` is false when the content-addressed copy was there already.
  ///
  /// Readable layout with a [name]: the file goes to
  /// `<Artist>/<Album>/<NN Title>.<ext>`, or "... (2)", "... (3)" when that
  /// name is taken: the name is claimed by creating the file exclusively, so
  /// nothing already there (a user's file, another import) is overwritten.
  Future<({String path, bool created})> put(String src, String hash, String ext,
      {StoreName? name, bool move = false}) async {
    if (!readable || name == null) {
      final existed = await File(objectPath(hash, ext)).exists();
      move ? await addMove(src, hash, ext) : await addCopy(src, hash, ext);
      return (path: relativeObjectPath(hash, ext), created: !existed);
    }
    if (!isHexSha256(hash)) throw ArgumentError.value(hash, 'hash');
    final e = ext.toLowerCase();
    if (!audioExtensions.contains(e)) throw ArgumentError.value(ext, 'ext');
    final dest = await claim(name, e);
    try {
      await fillClaimed(src, dest, move: move);
    } catch (_) {
      await _deleteQuietly(File(dest));
      await pruneEmptyDirs(p.dirname(dest));
      rethrow;
    }
    return (path: relative(dest), created: true);
  }

  /// Claims a free readable name for [name] under [root] (an empty file is
  /// created exclusively there) and returns its absolute path. "(2)", "(3)"…
  /// when taken; the content-addressed name after that.
  Future<String> claim(StoreName name, String ext) async {
    for (var copy = 1; copy < 1000; copy++) {
      final path = p.joinAll([root, ...name.segments(root, ext, copy: copy)]);
      if (await _tryCreate(path)) return path;
    }
    final fallback = p.join(root, 'Unknown artist', 'Unknown album',
        '${newId()}.${ext.toLowerCase()}');
    if (await _tryCreate(fallback)) return fallback;
    throw FileSystemException('no free name', fallback);
  }

  static Future<bool> _tryCreate(String path) async {
    final f = File(path);
    if (await f.exists() || await Directory(path).exists()) return false;
    try {
      await f.parent.create(recursive: true);
      await f.create(exclusive: true);
      return true;
    } on FileSystemException {
      return false; // taken meanwhile (or a file where a folder should be)
    }
  }

  /// Fills [dest] (an empty file [claim] created) with [src]: a rename when
  /// [move] and on the same drive, else a copy checked for size (then the
  /// original goes when [move]).
  static Future<void> fillClaimed(String src, String dest, {required bool move}) async {
    if (move) {
      try {
        await File(src).rename(dest);
        return;
      } on FileSystemException {
        // Another drive: copy, then delete the original.
      }
    }
    final size = await File(src).length();
    final tmp = p.join(p.dirname(dest), '.snyby-${newId().substring(0, 8)}.tmp');
    try {
      await File(src).copy(tmp);
      if (await File(tmp).length() != size) {
        throw FileSystemException('copy is incomplete', src);
      }
      await File(tmp).rename(dest);
    } catch (_) {
      await _deleteQuietly(File(tmp));
      rethrow;
    }
    if (move) await File(src).delete();
  }

  /// Moves the store file at [relativePosix] to the readable name for
  /// [name] when that name is free (after the file it replaced went away).
  /// Returns the new relative path, or null when it stays where it is.
  Future<String?> settle(String relativePosix, StoreName name, String ext) async {
    if (!readable) return null;
    final from = resolveRelative(relativePosix);
    final want = p.joinAll([root, ...name.segments(root, ext)]);
    if (p.equals(from, want) || !await File(from).exists()) return null;
    if (!await _tryCreate(want)) return null;
    try {
      await File(from).rename(want);
    } on FileSystemException {
      await _deleteQuietly(File(want));
      await pruneEmptyDirs(p.dirname(want));
      return null;
    }
    await pruneEmptyDirs(p.dirname(from));
    return relative(want);
  }

  /// Deletes the store file at [relativePosix] (an index row's path) if it
  /// is there, then the folders this left empty, up to [root] (never root).
  /// Throws [FileSystemException] when the file cannot go (open elsewhere).
  Future<void> removeRelative(String relativePosix) async {
    final f = File(resolveRelative(relativePosix));
    if (await f.exists()) await f.delete();
    await pruneEmptyDirs(f.parent.path);
  }

  /// Deletes [dir] and its parents while they are empty, stopping at [root]
  /// (or [stopAt]), which is never deleted.
  Future<void> pruneEmptyDirs(String dir, {String? stopAt}) =>
      pruneEmptyDirsUpTo(dir, stopAt ?? root);

  /// [path] (inside [root]) relative to it, POSIX separators.
  String relative(String path) =>
      p.posix.joinAll(p.split(p.relative(path, from: root)));

  static Future<void> _deleteQuietly(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException catch (_) {}
  }

  /// Absolute path for a DB-stored relative path; rejects anything escaping root.
  String resolveRelative(String relativePosix) {
    final abs = p.normalize(p.joinAll([root, ...p.posix.split(relativePosix)]));
    if (!p.isWithin(root, abs)) {
      throw ArgumentError.value(relativePosix, 'relativePosix', 'escapes store root');
    }
    return abs;
  }
}

/// Deletes [dir] and its parents while they are empty, stopping before
/// [stop] (never deleted, nor anything outside it).
Future<void> pruneEmptyDirsUpTo(String dir, String stop) async {
  var d = p.normalize(dir);
  final top = p.normalize(stop);
  while (p.isWithin(top, d)) {
    final dirEntity = Directory(d);
    try {
      if (!await dirEntity.exists()) {
        d = p.dirname(d);
        continue;
      }
      if (!await dirEntity.list().isEmpty) return;
      await dirEntity.delete();
    } on FileSystemException {
      return;
    }
    d = p.dirname(d);
  }
}
