import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/hashing.dart';
import '../core/ids.dart';

/// Content-addressed file store: `<root>/objects/ab/<hash>.<ext>`.
class ContentStore {
  ContentStore(this.root);

  final String root;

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

  /// Deletes the object if present. Only ever touches paths built by [objectPath].
  Future<void> remove(String hash, String ext) async {
    final f = File(objectPath(hash, ext));
    if (await f.exists()) await f.delete();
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
