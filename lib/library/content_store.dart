import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../core/hashing.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import 'library_names.dart';

/// Every store file's `local_files` path (relative to the library folder).
Future<List<String>> storeFilePaths(AppDatabase db) async => [
      for (final f in await (db.select(db.localFiles)
            ..where((f) => f.source.equals('store')))
          .get())
        f.path,
    ];

/// Every store file's content hash, by `local_files` path.
Future<Map<String, String>> storeFileHashes(AppDatabase db) async => {
      for (final f in await (db.select(db.localFiles)
            ..where((f) => f.source.equals('store')))
          .get())
        f.path: f.contentHash,
    };

/// Points the store rows of [renamed] (old → new path) at their new path.
Future<void> renameStoreFiles(
    AppDatabase db, Map<String, String> renamed) async {
  if (renamed.isEmpty) return;
  await db.transaction(() async {
    for (final MapEntry(key: from, value: to) in renamed.entries) {
      await (db.update(db.localFiles)
            ..where((f) => f.path.equals(from) & f.source.equals('store')))
          .write(LocalFilesCompanion(path: Value(to)));
    }
  });
}

/// The files SnyBy owns in the library folder.
///
/// With [readableNames] (Windows, since 0.7.8) a song is saved as
/// `Artist/Album/01 Title.ext` ([readableRelativePath]); before that, and on
/// the iPhone, by content hash: `<root>/objects/ab/<hash>.<ext>`. Both kinds
/// are found through their `local_files` row (`source = 'store'`, the path
/// relative to [root]), so old hash-named files keep working.
class ContentStore {
  ContentStore(this.root, {this.readableNames = false, this.db});

  final String root;

  /// The index: a place a store row names is taken even while its file is
  /// not there (case aside, as on Windows), so two songs never share one.
  final AppDatabase? db;

  /// New files get readable names instead of their hash.
  final bool readableNames;

  /// Places being written right now (lower case): two songs that want the
  /// same name at once get different ones.
  final _claimed = <String>{};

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

  /// Puts [src] in the store and returns its path relative to [root] (`/`
  /// separators, as stored in `local_files`): readable when [readableNames]
  /// and a [name] is given, else by [hash]. [move] takes [src] away (a
  /// download, a synced file); otherwise it is copied. A readable place
  /// already taken gets ` (2)`, ` (3)`… before the extension. The file
  /// appears complete or not at all (temp file + rename).
  Future<String> place(String src,
      {required String hash,
      required String ext,
      LibraryName? name,
      bool move = false}) async {
    final e = ext.toLowerCase();
    if (!isAudioExtension(e)) throw ArgumentError.value(ext, 'ext');
    if (!readableNames || name == null) {
      move ? await addMove(src, hash, e) : await addCopy(src, hash, e);
      return relativeObjectPath(hash, e);
    }
    final (rel, key) = await _claimFree(readableRelativePath(name, e));
    try {
      final dest = resolveRelative(rel);
      await Directory(p.dirname(dest)).create(recursive: true);
      if (move) {
        try {
          await File(src).rename(dest);
          return rel;
        } on FileSystemException {
          // Another drive: copy below, then delete the source.
        }
      }
      await _copyAtomic(src, dest);
      if (move) await File(src).delete();
      return rel;
    } finally {
      _claimed.remove(key);
    }
  }

  /// Renames the store file at [relative] to the readable place for
  /// [name], when that differs and is free. Returns its path now (the same
  /// when nothing changed). Without [readableNames], nothing changes.
  Future<String> rename(String relative, LibraryName name) async {
    if (!readableNames) return relative;
    final ext = p.posix.extension(relative).replaceFirst('.', '');
    final base = readableRelativePath(name, ext);
    final current = relative.toLowerCase();
    for (var n = 1;; n++) {
      final rel = n == 1 ? base : numberedVariant(base, n);
      // Already in the best place it can have.
      if (rel.toLowerCase() == current) return relative;
      final key = rel.toLowerCase();
      if (_claimed.contains(key) || await _taken(rel)) continue;
      _claimed.add(key);
      try {
        final dest = resolveRelative(rel);
        await Directory(p.dirname(dest)).create(recursive: true);
        await File(resolveRelative(relative)).rename(dest);
        await _pruneEmptyDirs(p.dirname(resolveRelative(relative)));
        return rel;
      } finally {
        _claimed.remove(key);
      }
    }
  }

  /// Deletes the store file at [relative] (a `local_files` path) if present,
  /// and the folders it leaves empty, up to [root].
  Future<void> removeRelative(String relative) async {
    final abs = resolveRelative(relative);
    final f = File(abs);
    if (await f.exists()) await f.delete();
    await _pruneEmptyDirs(p.dirname(abs));
  }

  Future<(String, String)> _claimFree(String base) async {
    for (var n = 1;; n++) {
      final rel = n == 1 ? base : numberedVariant(base, n);
      final key = rel.toLowerCase();
      if (_claimed.contains(key)) continue;
      _claimed.add(key);
      if (await _taken(rel)) {
        _claimed.remove(key);
        continue;
      }
      return (rel, key);
    }
  }

  Future<bool> _taken(String rel) async {
    final abs = resolveRelative(rel);
    if (await FileSystemEntity.type(abs, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return true;
    }
    return _recorded(rel);
  }

  /// A store row names [rel], in any case.
  Future<bool> _recorded(String rel) async {
    final d = db;
    if (d == null) return false;
    final key = rel.toLowerCase();
    final rows = await (d.select(d.localFiles)
          ..where((f) =>
              f.source.equals('store') & f.path.length.equals(rel.length)))
        .get();
    return rows.any((r) => r.path.toLowerCase() == key);
  }

  Future<void> _copyAtomic(String src, String dest) async {
    final tmp = '$dest.${newId()}.tmp';
    try {
      await File(src).copy(tmp);
      await File(tmp).rename(dest);
    } catch (_) {
      final t = File(tmp);
      if (await t.exists()) await t.delete();
      rethrow;
    }
  }

  /// Removes [dir] and its parents while they are empty, never [root].
  Future<void> _pruneEmptyDirs(String dir) async {
    var d = p.normalize(dir);
    while (p.isWithin(root, d)) {
      final entry = Directory(d);
      try {
        if (!await entry.exists() || !await entry.list().isEmpty) return;
        await entry.delete();
      } on FileSystemException {
        return;
      }
      d = p.dirname(d);
    }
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
