import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pool/pool.dart';

import '../core/hashing.dart';
import '../data/db/database.dart';
import '../library/content_store.dart';
import '../library/device_library.dart';
import '../library/library_names.dart';
import 'opt_out.dart';

final _log = Logger('sync.files');

/// A file this device should fetch from a peer.
class WantedFile {
  const WantedFile(this.hash, this.ext, [this.size]);
  final String hash;
  final String ext;

  /// The size the track row gives, if known: a download may not exceed it.
  final int? size;
}

/// Downloads the content [hash] into [dest], failing (and deleting [dest])
/// once it would exceed [maxBytes]. [PeerLink.downloadFile] fits.
typedef FileFetch = Future<void> Function(String hash, File dest,
    {int? maxBytes});

class FileSyncResult {
  int downloaded = 0;
  int failed = 0;

  /// Downloads whose content did not match the hash (file discarded).
  int corrupt = 0;

  @override
  String toString() =>
      'FileSyncResult(downloaded: $downloaded, failed: $failed, corrupt: $corrupt)';
}

/// Brings the content store in line with the merged metadata (spec §4.4):
/// downloads the files of live tracks this device has no copy of, and
/// removes store files of tracks deleted elsewhere.
class FileSync {
  FileSync({
    required this.db,
    required this.store,
    this.maxParallel = 3,
    this.hasher = sha256File,
    this.optOut,
    this.deviceLibrary,
  });

  final AppDatabase db;
  final ContentStore store;
  final int maxParallel;
  final Future<String> Function(String path) hasher;

  /// Playlist opt-out (D3); everything is wanted without it.
  final OptOut? optOut;

  /// iPhone: songs the iPhone's own Music library has play from there
  /// instead of being downloaded ([DeviceLibrary]); null elsewhere.
  final DeviceLibrary? deviceLibrary;

  /// Interrupted downloads, kept between syncs so they can resume.
  String get partialDir => p.join(store.root, 'partial');

  /// Live tracks with no local copy. A file on an unplugged drive still counts
  /// as a copy (`missing` rows are kept), so reconnecting a drive does not
  /// trigger a full download; a user-deleted (`excluded`) copy does not.
  /// Tracks this device opted out of ([OptOut]) are left out, and so are
  /// those that play from the iPhone's Music library ([deviceLibrary]).
  Future<List<WantedFile>> wanted() async {
    final unwanted = await optOut?.unwantedTrackIds() ?? const <String>{};
    final matched = deviceLibrary != null;
    final rows = await db.customSelect(
      'SELECT id, content_hash, file_ext, file_size FROM tracks t '
      'WHERE deleted = 0 AND NOT EXISTS (SELECT 1 FROM local_files f '
      'WHERE f.content_hash = t.content_hash AND f.excluded = 0)'
      '${matched ? _notMatched : ''}',
      readsFrom: {
        db.tracks,
        db.localFiles,
        if (matched) db.deviceLibraryMatches,
      },
    ).get();
    return [
      for (final r in rows)
        if (!unwanted.contains(r.read<String>('id')))
          WantedFile(r.read<String>('content_hash'), r.read<String>('file_ext'),
              r.read<int>('file_size')),
    ];
  }

  static const _notMatched = ' AND NOT EXISTS (SELECT 1 FROM '
      'device_library_matches m WHERE m.track_id = t.id '
      'AND m.content_hash = t.content_hash AND m.never_match = 0 '
      'AND m.persistent_id IS NOT NULL)';

  /// Downloads every [wanted] file with [fetch], at most [maxParallel] at a
  /// time. A file is moved into the store only after its hash checks out; a
  /// mismatch discards it and is not retried until the next sync. On the
  /// iPhone, the Music library is looked at first ([DeviceLibrary.reconcile]).
  Future<FileSyncResult> download(
      FileFetch fetch,
      {void Function(int done, int total)? onProgress}) async {
    final result = FileSyncResult();
    final lib = deviceLibrary;
    if (lib != null) {
      try {
        await lib.reconcile();
      } on Object catch (e, st) {
        // Downloaded as before.
        _log.warning('could not look at the Music library', e, st);
      }
    }
    final files = await wanted();
    if (files.isEmpty) return result;
    await Directory(partialDir).create(recursive: true);
    final pool = Pool(maxParallel);
    var done = 0;
    onProgress?.call(0, files.length);
    await Future.wait([
      for (final f in files)
        pool.withResource(() async {
          await _one(f, fetch, result);
          onProgress?.call(++done, files.length);
        }),
    ]);
    await pool.close();
    return result;
  }

  Future<void> _one(WantedFile f, FileFetch fetch,
      FileSyncResult result) async {
    if (!isHexSha256(f.hash) || !ContentStore.isAudioExtension(f.ext)) return;
    // Several peers sync at once: one download per file, or two of them
    // would append to the same partial file.
    if (!_inFlight.add(f.hash)) return;
    try {
      await _fetchOne(f, fetch, result);
    } finally {
      _inFlight.remove(f.hash);
    }
  }

  final _inFlight = <String>{};

  Future<void> _fetchOne(WantedFile f,
      FileFetch fetch, FileSyncResult result) async {
    final part = File(p.join(partialDir, '${f.hash}.part'));
    // The track row's size bounds the download (a peer may not fill the
    // disk); an unknown size falls back to the link's own limit.
    final maxBytes = (f.size ?? 0) > 0 ? f.size : null;
    try {
      await fetch(f.hash, part, maxBytes: maxBytes);
    } on Object catch (e) {
      // Keep the partial file: the next sync resumes it. Not one that is
      // already too long: it can never become the right file.
      _log.warning('download of ${f.hash} failed: $e');
      if (maxBytes != null &&
          await part.exists() &&
          await part.length() > maxBytes) {
        await part.delete();
      }
      result.failed++;
      return;
    }
    final actual = await hasher(part.path);
    if (actual != f.hash) {
      _log.severe('hash mismatch for ${f.hash}: got $actual; file discarded');
      await part.delete();
      result.corrupt++;
      return;
    }
    final size = await part.length();
    // Named after its song, like a download (readable names, Windows).
    final track = await (db.select(db.tracks)
          ..where((t) => t.contentHash.equals(f.hash))
          ..orderBy([(t) => OrderingTerm.asc(t.deleted)])
          ..limit(1))
        .getSingleOrNull();
    final rel = await store.place(part.path,
        hash: f.hash,
        ext: f.ext,
        name: track == null ? null : LibraryName.fromTrack(track),
        move: true);
    final dest = store.resolveRelative(rel);
    await db.into(db.localFiles).insertOnConflictUpdate(LocalFilesCompanion.insert(
          path: rel,
          contentHash: f.hash,
          source: 'store',
          size: size,
          mtime: (await File(dest).stat()).modified.millisecondsSinceEpoch,
          missing: const Value(false),
          excluded: const Value(false),
        ));
    result.downloaded++;
  }

  /// For tracks that are tombstoned and whose content no live track uses:
  /// deletes the store copy and its row, and marks external copies
  /// `excluded` (files outside the store are never deleted). Also deletes
  /// store copies no track uses any more: the old files of a song whose file
  /// was rewritten (tags written into it, a quality upgrade), here or on
  /// another device, however many times. Returns the number of store files
  /// removed. A file that cannot be deleted now (Windows: open in another
  /// app) keeps its row and is tried again next time.
  Future<int> removeDeleted() async {
    final rows = await db.customSelect(
      'SELECT f.path, f.source, t.content_hash, t.file_ext FROM local_files f '
      'JOIN tracks t ON t.content_hash = f.content_hash '
      'WHERE t.deleted = 1 AND f.excluded = 0 AND NOT EXISTS '
      '(SELECT 1 FROM tracks l WHERE l.content_hash = t.content_hash '
      'AND l.deleted = 0)',
      readsFrom: {db.tracks, db.localFiles},
    ).get();
    var removed = 0;
    // Places the removed store files leave free.
    final freed = <String>[];
    // Store copies whose content no track uses: store files are content-
    // addressed, so nothing plays them any more (a song's older files, or
    // the losing file when two PCs rewrote it at once). A song's first file
    // waits until its current one is here: if that download failed, the first
    // copy is all this device has of the song until a later sync brings it.
    final superseded = await db.customSelect(
      "SELECT f.path FROM local_files f WHERE f.source = 'store' "
      'AND NOT EXISTS (SELECT 1 FROM tracks t WHERE t.content_hash = f.content_hash) '
      'AND NOT EXISTS (SELECT 1 FROM tracks o WHERE o.original_hash = f.content_hash '
      'AND o.deleted = 0 AND NOT EXISTS (SELECT 1 FROM local_files n '
      'WHERE n.content_hash = o.content_hash AND n.excluded = 0 AND n.missing = 0))',
      readsFrom: {db.tracks, db.localFiles},
    ).get();
    for (final r in superseded) {
      final path = r.read<String>('path');
      try {
        await store.removeRelative(path);
      } on Object catch (e) {
        _log.warning('could not remove old store file $path: $e');
        continue;
      }
      await (db.delete(db.localFiles)..where((f) => f.path.equals(path))).go();
      freed.add(path);
      removed++;
    }
    for (final r in rows) {
      final path = r.read<String>('path');
      if (r.read<String>('source') == 'store') {
        try {
          await store.removeRelative(path);
        } on FileSystemException catch (e) {
          _log.warning('could not remove store file $path: $e');
          continue;
        }
        await (db.delete(db.localFiles)..where((f) => f.path.equals(path))).go();
        freed.add(path);
        removed++;
      } else {
        await (db.update(db.localFiles)..where((f) => f.path.equals(path)))
            .write(const LocalFilesCompanion(excluded: Value(true)));
      }
    }
    // A song whose file was rewritten while the old one was open (a tag
    // write while it played) got "Title (2)": the old file is gone now, so
    // it takes its name back.
    await reclaimFreedPlaces(db, store, freed);
    return removed;
  }
}
