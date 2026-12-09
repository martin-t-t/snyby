import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pool/pool.dart';

import '../core/hashing.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import 'content_store.dart';
import 'scanner.dart';
import 'store_names.dart';
import 'tag_reader.dart';

final _log = Logger('importer');

enum ImportMode { copy, reference }

/// Why an import happens. Only a deliberate user import may revive a track the
/// user deleted; rescans never do (otherwise a deletion would be undone by the
/// next scan and, in M2, propagate as a revival to every device).
enum ImportOrigin { userImport, rescan }

enum ImportStatus { imported, duplicate, revived, skipped, failed }

class ImportResult {
  const ImportResult(this.status, this.path, {this.trackId, this.reason});
  final ImportStatus status;
  final String path;
  final String? trackId;
  final String? reason;
}

class ImportProgress {
  const ImportProgress(this.processed, this.total, this.last);
  final int processed;
  final int total;
  final ImportResult? last;
}

typedef Hasher = Future<String> Function(String path);

Future<String> isolateHasher(String path) => Isolate.run(() => sha256File(path));

class Importer {
  Importer({
    required this.db,
    required this.repo,
    required this.store,
    required this.tags,
    Hasher? hasher,
    this.maxConcurrentHashes = 4,
  }) : hasher = hasher ?? isolateHasher;

  final AppDatabase db;
  final LibraryRepository repo;
  final ContentStore store;
  final TagReader tags;
  final Hasher hasher;
  final int maxConcurrentHashes;

  // ------------------------------------------------------------ single file

  Future<ImportResult> importFile(String path,
      {ImportMode mode = ImportMode.copy,
      ImportOrigin origin = ImportOrigin.userImport,
      bool moveIntoStore = false}) async {
    final String hash;
    final int size;
    final int mtime;
    final String ext = p.extension(path).replaceFirst('.', '').toLowerCase();
    try {
      if (!ContentStore.isAudioExtension(ext)) {
        return ImportResult(ImportStatus.failed, path, reason: 'not an audio file');
      }
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) {
        return ImportResult(ImportStatus.failed, path, reason: 'file not found');
      }
      if (stat.size == 0) {
        return ImportResult(ImportStatus.failed, path, reason: 'empty file');
      }
      size = stat.size;
      mtime = stat.modified.millisecondsSinceEpoch;
      hash = await hasher(path);
    } on FileSystemException catch (e) {
      return ImportResult(ImportStatus.failed, path, reason: e.message);
    }

    // One index row per file: SnyBy's own file in the music folder is not
    // indexed again as one of the user's.
    if (mode == ImportMode.reference && await _isStoreFile(path, hash)) {
      return ImportResult(ImportStatus.skipped, path, reason: 'SnyBy file');
    }

    // A live track may hold this content under another id (its file was
    // upgraded): that is the duplicate to report.
    final existing = await repo.findLiveTrackByHash(hash) ??
        await repo.trackById(_trackIdFor(hash));
    final tombstoned = existing != null && existing.deleted;

    if (tombstoned && origin == ImportOrigin.rescan) {
      // Remember the path so later scans skip it without hashing.
      if (mode == ImportMode.reference) {
        await _upsertLocal(path, hash, 'external', size, mtime, excluded: true);
      }
      return ImportResult(ImportStatus.skipped, path, trackId: existing.id);
    }

    // Tags first: moving the file into the store (Inbox, downloads) takes it
    // away from [path].
    final needsTags = existing == null || existing.deleted;
    final TrackTags? t;
    try {
      t = needsTags ? await tags.read(path) : null;
    } on Object catch (e, st) {
      _log.warning('tag read failed for $path', e, st);
      return ImportResult(ImportStatus.failed, path, reason: '$e');
    }

    // Place the file.
    String localPath;
    String source;
    var copiedNew = false;
    if (mode == ImportMode.reference) {
      localPath = path;
      source = 'external';
    } else {
      source = 'store';
      try {
        final have = await _storedCopy(hash);
        if (have != null) {
          // The store has this content already: keep that file.
          if (moveIntoStore) await File(path).delete();
          localPath = have;
        } else {
          final placed = await store.put(path, hash, ext,
              name: t != null ? StoreName.fromTags(t) : StoreName.fromTrack(existing!),
              move: moveIntoStore);
          localPath = placed.path;
          copiedNew = placed.created;
        }
      } on FileSystemException catch (e) {
        return ImportResult(ImportStatus.failed, path, reason: e.message);
      }
    }

    // Live duplicate: just index this path.
    if (existing != null && !existing.deleted) {
      await _upsertLocal(localPath, hash, source, size, mtime);
      return ImportResult(ImportStatus.duplicate, path, trackId: existing.id);
    }

    try {
      final track = await repo.createTrack(NewTrack(
        contentHash: hash,
        title: t!.title,
        artist: t.artist,
        album: t.album,
        albumArtist: t.albumArtist,
        trackNo: t.trackNo,
        discNo: t.discNo,
        year: t.year,
        genre: t.genre,
        durationMs: t.durationMs,
        fileExt: ext,
        fileSize: size,
      ));
      await _upsertLocal(localPath, hash, source, size, mtime);
      if (tombstoned) {
        // Revived by the user: make every indexed copy playable again.
        await (db.update(db.localFiles)..where((f) => f.contentHash.equals(hash)))
            .write(const LocalFilesCompanion(excluded: Value(false)));
      }
      return ImportResult(
          tombstoned ? ImportStatus.revived : ImportStatus.imported, path,
          trackId: track.id);
    } catch (e, st) {
      _log.warning('import failed for $path', e, st);
      // A copy can go; a moved file is the only one left, so it stays in
      // the store (a later scan or import finds it).
      if (copiedNew && !moveIntoStore) {
        try {
          await store.removeRelative(localPath);
        } on FileSystemException catch (_) {}
      }
      return ImportResult(ImportStatus.failed, path, reason: '$e');
    }
  }

  /// Replaces [trackId]'s file with [path] (moved into the store) and keeps
  /// the track's id, tags, playlists and counts (M3 quality upgrade). The
  /// old store copy goes once no live track uses it. Returns the track.
  ///
  /// [hash] is [path]'s, when the caller has it already. A file with the
  /// track's own content changes nothing (the track is returned as is).
  ///
  /// The new file is in place and the library points at it before the old
  /// copy is deleted. If that delete fails (Windows: the file is open), the
  /// replacement still stands: the copy keeps its index row and
  /// `FileSync.removeDeleted` deletes it later.
  Future<Track> replaceFile(String trackId, String path, {String? hash}) async {
    final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
    if (!ContentStore.isAudioExtension(ext)) {
      throw ArgumentError.value(path, 'path', 'not an audio file');
    }
    final old = await repo.trackById(trackId);
    if (old == null || old.deleted) throw StateError('no live track $trackId');
    final stat = await File(path).stat();
    final newHash = hash ?? await hasher(path);
    if (newHash == old.contentHash) return old;
    final duration = (await tags.read(path)).durationMs;
    if (await repo.findLiveTrackByHash(newHash) != null) {
      throw StateError('this file is already in the library');
    }
    // Named after the track as it is now (its tags may just have changed).
    final name = StoreName.fromTrack(old);
    final have = await _storedCopy(newHash); // e.g. back to an older file
    if (have != null) await File(path).delete();
    final placed = have != null
        ? (path: have, created: false)
        : await store.put(path, newHash, ext, name: name, move: true);
    // One transaction: no moment where the store has an index row that no
    // track uses (FileSync.removeDeleted would take it for an old copy).
    final track = await db.transaction(() async {
      await _upsertLocal(placed.path, newHash, 'store', stat.size,
          stat.modified.millisecondsSinceEpoch);
      return repo.replaceTrackFile(trackId,
          contentHash: newHash,
          fileExt: ext,
          fileSize: stat.size,
          durationMs: duration > 0 ? duration : null);
    });
    if (await repo.findLiveTrackByHash(old.contentHash) == null) {
      final stored = await (db.select(db.localFiles)
            ..where((f) =>
                f.contentHash.equals(old.contentHash) & f.source.equals('store')))
          .get();
      for (final f in stored) {
        try {
          await store.removeRelative(f.path);
        } on FileSystemException catch (e) {
          _log.warning('old copy of $trackId not removed yet: $e');
          continue;
        }
        await (db.delete(db.localFiles)..where((l) => l.path.equals(f.path)))
            .go();
      }
    }
    // The new file took "(2)" while the old one was there: give it the
    // plain name now that it is free.
    final better = await store.settle(placed.path, name, ext);
    if (better != null) await _renameLocal(placed.path, better);
    return track;
  }

  /// The store's file for [hash], relative to the store root, when it is
  /// on disk.
  Future<String?> _storedCopy(String hash) async {
    final rows = await (db.select(db.localFiles)
          ..where((f) => f.contentHash.equals(hash) & f.source.equals('store')))
        .get();
    for (final r in rows) {
      try {
        if (await File(store.resolveRelative(r.path)).exists()) return r.path;
      } on ArgumentError catch (_) {}
    }
    return null;
  }

  /// Whether [path] is one of the store's own files (indexed as such).
  Future<bool> _isStoreFile(String path, String hash) async {
    final rows = await (db.select(db.localFiles)
          ..where((f) => f.contentHash.equals(hash) & f.source.equals('store')))
        .get();
    final canon = p.canonicalize(path);
    for (final r in rows) {
      try {
        if (p.canonicalize(store.resolveRelative(r.path)) == canon) return true;
      } on ArgumentError catch (_) {}
    }
    return false;
  }

  /// Points the index row at [from] to [to] (same file, renamed).
  Future<void> _renameLocal(String from, String to) => db.transaction(() async {
        final row = await (db.select(db.localFiles)
              ..where((f) => f.path.equals(from)))
            .getSingleOrNull();
        if (row == null) return;
        await (db.delete(db.localFiles)..where((f) => f.path.equals(from))).go();
        await db.into(db.localFiles).insertOnConflictUpdate(
            row.toCompanion(false).copyWith(path: Value(to)));
      });

  /// Canonical paths of the store's files under [root] (the music folder
  /// holds both the user's files and SnyBy's).
  Future<Set<String>> _storeFilesUnder(String root) async {
    final rows = await (db.select(db.localFiles)
          ..where((f) => f.source.equals('store')))
        .get();
    final out = <String>{};
    for (final r in rows) {
      try {
        final abs = store.resolveRelative(r.path);
        if (p.isWithin(root, abs)) out.add(p.canonicalize(abs));
      } on ArgumentError catch (_) {}
    }
    return out;
  }

  String _trackIdFor(String hash) => trackIdForHash(hash);

  Future<void> _upsertLocal(
      String path, String hash, String source, int size, int mtime,
      {bool excluded = false}) {
    return db.into(db.localFiles).insertOnConflictUpdate(LocalFilesCompanion.insert(
          path: path,
          contentHash: hash,
          source: source,
          size: size,
          mtime: mtime,
          missing: const Value(false),
          excluded: Value(excluded),
        ));
  }

  // ----------------------------------------------------------------- folders

  /// Imports every new/changed audio file under [root]. Paths already indexed
  /// with the same size+mtime are not re-hashed. Indexed paths under [root]
  /// that are gone are marked `missing` (an unplugged drive is not a deletion).
  Stream<ImportProgress> importFolder(String root,
      {ImportMode mode = ImportMode.reference,
      ImportOrigin origin = ImportOrigin.rescan}) async* {
    final indexed = await (db.select(db.localFiles)
          ..where((f) => f.source.equals('external')))
        .get();
    final under = indexed.where((f) => p.isWithin(root, f.path)).toList();
    final known = {
      for (final f in under)
        // A user re-import must reach excluded files so it can revive them.
        if (!(origin == ImportOrigin.userImport && f.excluded))
          f.path: (f.size, f.mtime),
    };

    final candidates = await const Scanner()
        .scan(root, known: known, skip: await _storeFilesUnder(root))
        .toList();
    await _markMissing(root, under);

    final pool = Pool(maxConcurrentHashes);
    final total = candidates.length;
    var processed = 0;
    final controller = StreamController<ImportProgress>();
    final futures = candidates.map((c) => pool.withResource(() async {
          final r = await importFile(c.path, mode: mode, origin: origin);
          processed++;
          controller.add(ImportProgress(processed, total, r));
        }));
    unawaited(Future.wait(futures).whenComplete(() async {
      await pool.close();
      await controller.close();
    }));
    yield ImportProgress(0, total, null);
    yield* controller.stream;
  }

  Future<void> _markMissing(String root, List<LocalFile> under) async {
    final rootGone = !await Directory(root).exists();
    for (final f in under) {
      final gone = rootGone || !await File(f.path).exists();
      if (gone != f.missing) {
        await (db.update(db.localFiles)..where((x) => x.path.equals(f.path)))
            .write(LocalFilesCompanion(missing: Value(gone)));
      }
    }
  }

  /// iOS: imports files dropped in `<root>/Inbox` (moved into the store).
  /// A deliberate user action, so it may revive deleted tracks.
  Future<List<ImportResult>> scanInbox(String inboxDir) async {
    final files = await const Scanner().scan(inboxDir).toList();
    final results = <ImportResult>[];
    for (final f in files) {
      results.add(await importFile(f.path,
          mode: ImportMode.copy,
          origin: ImportOrigin.userImport,
          moveIntoStore: true));
    }
    return results;
  }
}

/// Library-level operations that touch both the DB and files.
class LibraryService {
  LibraryService({required this.db, required this.repo, required this.store});

  final AppDatabase db;
  final LibraryRepository repo;
  final ContentStore store;

  /// Tombstones the track, deletes its store files (and the folders this
  /// empties) and their index rows, and keeps external rows as `excluded`
  /// (the user's own files are never deleted).
  Future<void> deleteTrack(String trackId) async {
    final track = await repo.trackById(trackId);
    if (track == null) return;
    await repo.deleteTrack(trackId);
    final rows = await (db.select(db.localFiles)
          ..where((f) => f.contentHash.equals(track.contentHash)))
        .get();
    for (final r in rows) {
      if (r.source == 'store') {
        try {
          await store.removeRelative(r.path);
        } on Object catch (e) {
          // Open elsewhere: the row stays, FileSync.removeDeleted retries.
          _log.warning('store file of $trackId not removed yet: $e');
          continue;
        }
        await (db.delete(db.localFiles)..where((f) => f.path.equals(r.path))).go();
      } else {
        await (db.update(db.localFiles)..where((f) => f.path.equals(r.path)))
            .write(const LocalFilesCompanion(excluded: Value(true)));
      }
    }
  }

  /// Absolute playable path for a track's content, or null if no usable copy.
  Future<String?> resolvePath(String contentHash) async {
    final rows = await (db.select(db.localFiles)
          ..where((f) =>
              f.contentHash.equals(contentHash) &
              f.excluded.equals(false) &
              f.missing.equals(false)))
        .get();
    // Prefer store copies, then external.
    rows.sort((a, b) => a.source.compareTo(b.source) * -1);
    for (final r in rows) {
      final abs = r.source == 'store' ? store.resolveRelative(r.path) : r.path;
      if (await File(abs).exists()) return abs;
    }
    return null;
  }
}
