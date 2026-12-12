import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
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

final _log = Logger('content_store');

/// Renames the store file at [relative] to the readable place for [name]
/// and moves its `local_files` row along. Returns its path now. A file
/// that cannot be renamed (open in another app) keeps its name.
Future<String> renameStoreFile(
    AppDatabase db, ContentStore store, String relative, LibraryName name) async {
  if (!store.readableNames) return relative;
  final row = await (db.select(db.localFiles)
        ..where((f) => f.path.equals(relative) & f.source.equals('store')))
      .getSingleOrNull();
  if (row == null) return relative;
  final String to;
  try {
    to = await store.rename(relative, name);
  } on FileSystemException catch (e) {
    _log.info('could not rename $relative: $e');
    return relative;
  }
  if (to == relative) return relative;
  try {
    await db.transaction(() async {
      await (db.delete(db.localFiles)..where((f) => f.path.equals(relative)))
          .go();
      await db
          .into(db.localFiles)
          .insertOnConflictUpdate(row.copyWith(path: to).toCompanion(false));
    });
  } on Object {
    // The row still names the old place: the file goes back there, unless
    // another app put a file there meanwhile (never replaced).
    try {
      await store.moveIfFree(to, relative);
    } on FileSystemException catch (e) {
      _log.warning('$relative could not take back its place: $e');
    }
    rethrow;
  }
  return to;
}

/// [relative] without the ` (n)` a song gets when its place was taken
/// (`A/B/01 T (2).mp3` → `A/B/01 T.mp3`); null when it has none.
String? unnumbered(String relative) {
  final m = _numbered.firstMatch(relative);
  return m == null ? null : '${m[1]}${m[2]}';
}

final _numbered = RegExp(r'^(.*) \(\d+\)(\.[^./]+)$');

/// After the store files at [freed] went away: a live song whose file got
/// a numbered name (` (2)`) because one of those places was taken (its old
/// file was open while it was replaced) takes its name back.
Future<void> reclaimFreedPlaces(
    AppDatabase db, ContentStore store, Iterable<String> freed) async {
  if (!store.readableNames) return;
  final places = {for (final f in freed) f.toLowerCase()};
  if (places.isEmpty) return;
  final rows = await (db.select(db.localFiles)
        ..where((f) => f.source.equals('store') & f.path.like('% (%)%')))
      .get();
  for (final r in rows) {
    final base = unnumbered(r.path);
    if (base == null || !places.contains(base.toLowerCase())) continue;
    final track = await (db.select(db.tracks)
          ..where((t) =>
              t.contentHash.equals(r.contentHash) & t.deleted.equals(false))
          ..limit(1))
        .getSingleOrNull();
    if (track == null) continue;
    try {
      await renameStoreFile(db, store, r.path, LibraryName.fromTrack(track));
    } on Object catch (e) {
      _log.warning('could not rename ${r.path} back: $e');
    }
  }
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
    // The place is reserved on disk (an empty file of its own): a file
    // another app writes there meanwhile is never replaced.
    final (rel, key) = await _claimFree(readableRelativePath(name, e));
    final dest = resolveRelative(rel);
    var placed = false;
    try {
      if (move) {
        try {
          await File(src).rename(dest);
          placed = true;
          return rel;
        } on FileSystemException {
          // Another drive: copy below, then delete the source.
        }
      }
      await _copyAtomic(src, dest);
      placed = true;
      if (move) await File(src).delete();
      return rel;
    } finally {
      if (!placed) await _release(dest);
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
        // Taken between the check and now (another app): the next name.
        if (!await _reserve(dest)) continue;
        try {
          await File(resolveRelative(relative)).rename(dest);
        } catch (_) {
          await _release(dest);
          rethrow;
        }
        await _pruneEmptyDirs(p.dirname(resolveRelative(relative)));
        return rel;
      } finally {
        _claimed.remove(key);
      }
    }
  }

  /// Moves the store file at [from] to [to] (both relative), only if [to]
  /// is free: a file there is never replaced (a
  /// [FileSystemException] then, and [from] stays).
  Future<void> moveIfFree(String from, String to) async {
    final dest = resolveRelative(to);
    if (!await _reserve(dest)) {
      throw FileSystemException('place taken', dest);
    }
    try {
      await File(resolveRelative(from)).rename(dest);
    } catch (_) {
      await _release(dest);
      rethrow;
    }
  }

  /// Takes the place [abs] with an empty file of its own, created only if
  /// nothing is there (an exclusive create: no race with another app).
  /// False when something is there. A rename onto it then replaces only
  /// that placeholder.
  Future<bool> _reserve(String abs) async {
    await Directory(p.dirname(abs)).create(recursive: true);
    try {
      await File(abs).create(exclusive: true);
      return true;
    } on FileSystemException {
      if (await FileSystemEntity.type(abs, followLinks: false) !=
          FileSystemEntityType.notFound) {
        return false;
      }
      rethrow;
    }
  }

  /// Gives back a place [_reserve] took, if it is still the empty
  /// placeholder.
  Future<void> _release(String abs) async {
    try {
      final f = File(abs);
      if (await f.exists() && await f.length() == 0) await f.delete();
    } on FileSystemException {
      // Left for the user: an empty file harms nothing.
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

  /// The first free readable place from [base] on, claimed and reserved
  /// on disk ([_reserve]).
  Future<(String, String)> _claimFree(String base) async {
    for (var n = 1;; n++) {
      final rel = n == 1 ? base : numberedVariant(base, n);
      final key = rel.toLowerCase();
      if (_claimed.contains(key)) continue;
      _claimed.add(key);
      try {
        if (!await _taken(rel) && await _reserve(resolveRelative(rel))) {
          return (rel, key);
        }
      } catch (_) {
        _claimed.remove(key);
        rethrow;
      }
      _claimed.remove(key);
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
