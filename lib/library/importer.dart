import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pool/pool.dart';

import '../core/hashing.dart';
import '../core/ids.dart';
import '../core/path_keys.dart';
import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import 'content_store.dart';
import 'library_names.dart';
import 'scanner.dart';
import 'tag_reader.dart';
import 'unreadable_songs.dart';

final _log = Logger('importer');

enum ImportMode { copy, reference }

/// Why an import happens. Only a deliberate user import may revive a track the
/// user deleted; rescans never do (otherwise a deletion would be undone by the
/// next scan and, in M2, propagate as a revival to every device).
enum ImportOrigin { userImport, rescan }

enum ImportStatus { imported, duplicate, revived, skipped, failed }

class ImportResult {
  const ImportResult(this.status, this.path,
      {this.trackId, this.reason, this.unreadable = false});
  final ImportStatus status;
  final String path;
  final String? trackId;
  final String? reason;

  /// The file is there but cannot be read ([UnreadableSongs]).
  final bool unreadable;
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
    bool? caseInsensitivePaths,
  })  : hasher = hasher ?? isolateHasher,
        caseInsensitivePaths = caseInsensitivePaths ?? Platform.isWindows {
    unreadable =
        UnreadableSongs(repo, caseInsensitivePaths: this.caseInsensitivePaths);
  }

  /// The files of the user's folders that could not be read.
  late final UnreadableSongs unreadable;

  final AppDatabase db;
  final LibraryRepository repo;
  final ContentStore store;
  final TagReader tags;
  final Hasher hasher;
  final int maxConcurrentHashes;

  /// Paths name the same file whatever their case (Windows): one index row
  /// per file, found under any spelling.
  final bool caseInsensitivePaths;

  String _key(String path) =>
      pathKey(path, caseInsensitive: caseInsensitivePaths);

  // ------------------------------------------------------------ single file

  Future<ImportResult> importFile(String path,
      {ImportMode mode = ImportMode.copy,
      ImportOrigin origin = ImportOrigin.userImport,
      bool moveIntoStore = false}) async {
    // A file already in the library folder is indexed where it is: a copy
    // would only sit next to it as "Title (2)".
    if (mode == ImportMode.copy &&
        !moveIntoStore &&
        store.readableNames &&
        p.isWithin(store.root, path)) {
      mode = ImportMode.reference;
    }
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
        return ImportResult(ImportStatus.failed, path, reason: 'empty file', unreadable: true);
      }
      size = stat.size;
      mtime = stat.modified.millisecondsSinceEpoch;
    } on FileSystemException catch (e) {
      return ImportResult(ImportStatus.failed, path, reason: e.message);
    }
    try {
      hash = await hasher(path);
    } on Object catch (e) {
      // Any error: on a damaged disk the hasher's isolate can end without
      // an answer, which is no FileSystemException.
      _log.warning('could not read $path: $e');
      return ImportResult(ImportStatus.failed, path,
          reason: e is FileSystemException ? e.message : 'can’t be read',
          unreadable: true);
    }

    // A live track may hold this content under another id (its file was
    // upgraded): that is the duplicate to report.
    final existing = await repo.findLiveTrackByHash(hash) ??
        await repo.trackById(_trackIdFor(hash));
    final tombstoned = existing != null && existing.deleted;
    // Indexed already under another spelling (`ABBA\x.mp3` for
    // `abba\x.mp3`): that row is the file's.
    if (mode == ImportMode.reference) path = await _indexedSpelling(path);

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
      return ImportResult(ImportStatus.failed, path,
          reason: '$e', unreadable: true);
    }

    // Place the file.
    String localPath;
    String source;
    var copiedNew = false;
    if (mode == ImportMode.reference) {
      localPath = path;
      source = 'external';
    } else {
      // Named after its tags, or the song's when it is in the library.
      final LibraryName? name = t != null
          ? LibraryName.fromTags(t)
          : existing != null
              ? LibraryName.fromTrack(existing)
              : null;
      try {
        (localPath, copiedNew) = await _locked(hash, () async {
          // The library has this content already: no second copy.
          final owned = await _ownedCopy(hash);
          if (owned != null) {
            if (moveIntoStore) await File(path).delete();
            return (owned, false);
          }
          final rel = await store.place(path,
              hash: hash, ext: ext, name: name, move: moveIntoStore);
          return (rel, true);
        });
      } on FileSystemException catch (e) {
        return ImportResult(ImportStatus.failed, path, reason: e.message);
      }
      source = 'store';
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
      if (copiedNew && !moveIntoStore) await store.removeRelative(localPath);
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
    final placed = await store.place(path,
        hash: newHash,
        ext: ext,
        name: LibraryName.fromTrack(old),
        move: true);
    // One transaction: no moment where the store has an index row that no
    // track uses (FileSync.removeDeleted would take it for an old copy).
    final track = await db.transaction(() async {
      await _upsertLocal(placed, newHash, 'store', stat.size,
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
    // The old file is gone: the new one takes its name (it got "(2)" while
    // both were there), or a new one when the tags changed.
    await renameOwned(placed, LibraryName.fromTrack(track));
    return track;
  }

  /// Renames the store file at [relative] to the readable place for [name]
  /// and moves its `local_files` row along. Returns its path now. A file
  /// that cannot be renamed (open in another app) keeps its name.
  Future<String> renameOwned(String relative, LibraryName name) =>
      renameStoreFile(db, store, relative, name);

  /// Renames [trackId]'s store files after its tags in the library (they
  /// changed after the file was saved).
  Future<void> renameForTrack(String trackId) async {
    if (!store.readableNames) return;
    final t = await repo.trackById(trackId);
    if (t == null || t.deleted) return;
    final rows = await (db.select(db.localFiles)
          ..where((f) =>
              f.contentHash.equals(t.contentHash) & f.source.equals('store')))
        .get();
    for (final r in rows) {
      await renameOwned(r.path, LibraryName.fromTrack(t));
    }
  }

  /// Store files still named by their hash (`objects/…`, saved before
  /// 0.7.8).
  Future<List<LocalFile>> hashNamedFiles() => (db.select(db.localFiles)
        ..where((f) => f.source.equals('store') & f.path.like('objects/%')))
      .get();

  /// Gives every [hashNamedFiles] file its readable name
  /// (`Artist/Album/01 Title.ext`), after the song's tags in the library.
  /// Files of no track, missing, or that cannot be renamed now (open in
  /// another app) stay as they are. Safe to run again. Reports
  /// `(done, total)`.
  Stream<(int, int)> renameHashNamedFiles() async* {
    if (!store.readableNames) return;
    final files = await hashNamedFiles();
    var done = 0;
    yield (0, files.length);
    for (final f in files) {
      final t = await repo.findLiveTrackByHash(f.contentHash) ??
          await repo.trackById(_trackIdFor(f.contentHash));
      if (t != null && await File(store.resolveRelative(f.path)).exists()) {
        await renameOwned(f.path, LibraryName.fromTrack(t));
      }
      yield (++done, files.length);
    }
  }

  /// A store file of [hash] that is on disk now, as its `local_files` path.
  Future<String?> _ownedCopy(String hash) async {
    final rows = await (db.select(db.localFiles)
          ..where((f) => f.contentHash.equals(hash) & f.source.equals('store')))
        .get();
    for (final r in rows) {
      if (await File(store.resolveRelative(r.path)).exists()) return r.path;
    }
    return null;
  }

  final _hashLocks = <String, Completer<void>>{};

  /// Runs [f] alone for [hash]: two imports of the same content at once
  /// make one copy.
  Future<T> _locked<T>(String hash, Future<T> Function() f) async {
    for (var pending = _hashLocks[hash];
        pending != null;
        pending = _hashLocks[hash]) {
      await pending.future;
    }
    final done = Completer<void>();
    _hashLocks[hash] = done;
    try {
      return await f();
    } finally {
      _hashLocks.remove(hash);
      done.complete();
    }
  }

  String _trackIdFor(String hash) => trackIdForHash(hash);

  /// [path] as an external `local_files` row spells it, when the file
  /// system takes both for one file; else [path]. Stored paths are never
  /// rewritten.
  Future<String> _indexedSpelling(String path) async {
    if (!caseInsensitivePaths) return path;
    final rows = await (db.select(db.localFiles)
          ..where((f) =>
              f.source.equals('external') & f.path.length.equals(path.length)))
        .get();
    if (rows.any((r) => r.path == path)) return path;
    final key = _key(path);
    for (final r in rows) {
      if (_key(r.path) == key) return r.path;
    }
    return path;
  }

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
      ImportOrigin origin = ImportOrigin.rescan,
      bool skipUnreadable = false}) async* {
    await unreadable.forgetGone(root);
    final indexed = await (db.select(db.localFiles)
          ..where((f) => f.source.equals('external')))
        .get();
    final under = indexed.where((f) => p.isWithin(root, f.path)).toList();
    final known = {
      for (final f in under)
        // A user re-import must reach excluded files so it can revive them.
        if (!(origin == ImportOrigin.userImport && f.excluded))
          f.path: (f.size, f.mtime),
      if (skipUnreadable) ...await unreadable.leftAlone(),
    };

    // Files SnyBy saved in the library folder are indexed already, as
    // store files: a scan of that folder leaves them alone.
    final owned = <String>{
      for (final f in await (db.select(db.localFiles)
            ..where((f) => f.source.equals('store')))
          .get())
        _key(store.resolveRelative(f.path)),
    };
    final candidates = await Scanner(caseInsensitive: caseInsensitivePaths)
        .scan(root, known: known)
        .where((c) => !owned.contains(_key(c.path)))
        .toList();
    await _markMissing(root, under);

    final pool = Pool(maxConcurrentHashes);
    final total = candidates.length;
    var processed = 0;
    final controller = StreamController<ImportProgress>();
    final futures = candidates.map((c) => pool.withResource(() async {
          ImportResult r;
          try {
            r = await importFile(c.path, mode: mode, origin: origin);
            if (mode == ImportMode.reference) {
              await _noteReadable(r, c.size, c.mtime);
            }
          } on Object catch (e, st) {
            // One file never stops the others.
            _log.warning('import failed for ${c.path}', e, st);
            r = ImportResult(ImportStatus.failed, c.path, reason: '$e');
          }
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

  Future<void> _noteReadable(ImportResult r, int size, int mtime) async {
    if (r.unreadable) {
      await unreadable.failed(r.path, size, mtime);
    } else if (r.status != ImportStatus.failed) {
      await unreadable.forget(r.path);
    }
  }

  /// Tries the [unreadable] files again, one at a time.
  Future<void> retryUnreadable() async {
    await unreadable.load();
    for (final s in unreadable.songs.value) {
      final stat = await File(s.path).stat();
      if (stat.type == FileSystemEntityType.notFound) {
        // Deleted; with its whole folder gone (a disk unplugged), kept.
        await unreadable.forgetGone(p.dirname(s.path));
        continue;
      }
      final r = await importFile(s.path,
          mode: ImportMode.reference, origin: ImportOrigin.rescan);
      await _noteReadable(
          r, stat.size, stat.modified.millisecondsSinceEpoch);
    }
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

  /// Tombstones the track, deletes its store object and store index rows,
  /// and keeps external rows as `excluded` (files on disk are never deleted).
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
        } on FileSystemException catch (e) {
          // Open in another app: FileSync.removeDeleted tries again later.
          _log.info('could not delete ${r.path} yet: $e');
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

  /// [resolvePath] for many contents at once ("Play all" on a big
  /// library): one query per few hundred hashes. Only the hashes in
  /// [verify] get their file looked for on disk, as [resolvePath] does;
  /// the others take their best indexed copy as it is (it is looked up
  /// again before it plays). Hashes with no usable copy are left out.
  Future<Map<String, String>> resolvePaths(Iterable<String> contentHashes,
      {Set<String> verify = const {}}) async {
    final all = contentHashes.toSet().toList();
    final out = <String, String>{};
    const chunk = 500;
    for (var i = 0; i < all.length; i += chunk) {
      final part =
          all.sublist(i, i + chunk > all.length ? all.length : i + chunk);
      final rows = await (db.select(db.localFiles)
            ..where((f) =>
                f.contentHash.isIn(part) &
                f.excluded.equals(false) &
                f.missing.equals(false)))
          .get();
      final byHash = <String, List<LocalFile>>{};
      for (final r in rows) {
        (byHash[r.contentHash] ??= []).add(r);
      }
      for (final MapEntry(key: hash, value: copies) in byHash.entries) {
        // Prefer store copies, then external.
        copies.sort((a, b) => a.source.compareTo(b.source) * -1);
        for (final r in copies) {
          final abs =
              r.source == 'store' ? store.resolveRelative(r.path) : r.path;
          if (verify.contains(hash) && !await File(abs).exists()) continue;
          out[hash] = abs;
          break;
        }
      }
    }
    return out;
  }
}
