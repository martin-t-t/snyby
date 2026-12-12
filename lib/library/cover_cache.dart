import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:audio_metadata_reader/audio_metadata_reader.dart' as amr;
import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pool/pool.dart';

import '../data/db/database.dart';
import 'content_store.dart';

final _log = Logger('covers');

/// Where a track's file is on this device.
class CoverSource {
  const CoverSource(this.path, {required this.inUserFolder});
  final String path;

  /// In one of the user's folders (not the content store): a cover image
  /// next to it counts as the song's cover.
  final bool inUserFolder;
}

/// The file of [contentHash] on this device, store copies first, or null.
Future<CoverSource?> locateCoverSource(
    AppDatabase db, ContentStore store, String contentHash) async {
  final rows = await (db.select(db.localFiles)
        ..where((f) =>
            f.contentHash.equals(contentHash) &
            f.excluded.equals(false) &
            f.missing.equals(false)))
      .get();
  rows.sort((a, b) => (a.source == 'store' ? 0 : 1) - (b.source == 'store' ? 0 : 1));
  for (final r in rows) {
    final inStore = r.source == 'store';
    final path = inStore ? store.resolveRelative(r.path) : r.path;
    if (await File(path).exists()) {
      return CoverSource(path, inUserFolder: !inStore);
    }
  }
  return null;
}

/// An album's first songs (content hash, [CoverCache.albumKey]), in album
/// order, for its cover.
Future<List<(String, String?)>> albumCoverCandidates(
    AppDatabase db, String album, String albumArtist,
    {int limit = 8}) async {
  final tracks = await (db.select(db.tracks)
        ..where((t) =>
            t.deleted.equals(false) &
            t.album.equals(album) &
            t.albumArtist.equals(albumArtist))
        ..orderBy([
          (t) => OrderingTerm.asc(t.discNo),
          (t) => OrderingTerm.asc(t.trackNo),
        ])
        ..limit(limit))
      .get();
  return [
    for (final t in tracks)
      (t.contentHash, CoverCache.albumKey(t.album, t.albumArtist, t.artist)),
  ];
}

/// Largest picture read from a file or a folder (covers are rarely over
/// a few MiB; a bigger file is not a cover).
const _maxPictureBytes = 20 * 1024 * 1024;

/// The embedded picture of the audio file at [path], or null. Synchronous:
/// run it off the UI isolate.
Uint8List? readEmbeddedCover(String path) {
  try {
    final m = amr.readMetadata(File(path), getImage: true);
    if (m.pictures.isEmpty) return null;
    final bytes = m.pictures.first.bytes;
    return bytes.isEmpty ? null : bytes;
  } on Object catch (_) {
    return null;
  }
}

/// The cover image among a folder's file [names], best first: cover,
/// folder, front, album, then Windows Media Player's `AlbumArt…` files
/// (the large one first). JPEG or PNG, any case. Null when there is none.
String? pickFolderImage(Iterable<String> names) {
  const exts = {'.jpg', '.jpeg', '.png'};
  int? rank(String name) {
    final lower = name.toLowerCase();
    if (!exts.contains(p.extension(lower))) return null;
    final base = p.basenameWithoutExtension(lower);
    return switch (base) {
      'cover' => 0,
      'folder' => 1,
      'front' => 2,
      'album' => 3,
      _ when base.startsWith('albumart') && base.endsWith('large') => 4,
      _ when base.startsWith('albumart') => 5,
      _ => null,
    };
  }

  String? best;
  int? bestRank;
  for (final n in names) {
    final r = rank(n);
    if (r != null && (bestRank == null || r < bestRank)) {
      best = n;
      bestRank = r;
    }
  }
  return best;
}

/// The cover image next to the audio file at [audioPath] (see
/// [pickFolderImage]), or null. Synchronous: run it off the UI isolate.
Uint8List? readFolderCover(String audioPath) {
  try {
    final dir = Directory(p.dirname(audioPath));
    final names = [
      for (final e in dir.listSync(followLinks: false))
        if (e is File) p.basename(e.path),
    ];
    final name = pickFolderImage(names);
    if (name == null) return null;
    final f = File(p.join(dir.path, name));
    if (f.lengthSync() > _maxPictureBytes) return null;
    return f.readAsBytesSync();
  } on Object catch (_) {
    return null;
  }
}

/// A track's cover from its file: the embedded picture, else, for a file
/// in the user's folders, an image next to it. Synchronous.
Uint8List? readCoverOf(CoverSource source) {
  final embedded = readEmbeddedCover(source.path);
  if (embedded != null && embedded.length <= _maxPictureBytes) return embedded;
  return source.inUserFolder ? readFolderCover(source.path) : null;
}

/// Width and height of a JPEG or PNG image, read from its header, or null.
(int, int)? imageDimensions(List<int> b) {
  // PNG: signature, then the IHDR chunk.
  if (b.length >= 24 &&
      b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
    int u32(int i) => (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
    return (u32(16), u32(20));
  }
  // JPEG: walk the segments up to a start-of-frame marker.
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var i = 2;
  while (i + 9 < b.length) {
    if (b[i] != 0xFF) return null;
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    final len = (b[i + 2] << 8) | b[i + 3];
    final sof = marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (sof) {
      final h = (b[i + 5] << 8) | b[i + 6];
      final w = (b[i + 7] << 8) | b[i + 8];
      return (w, h);
    }
    if (len < 2) return null;
    i += 2 + len;
  }
  return null;
}

/// Turns a picture into a thumbnail of at most [size] px on its longer
/// side, or null when it cannot be decoded.
typedef CoverResizer = Future<Uint8List?> Function(Uint8List bytes, int size);

/// [bytes] itself when it is a JPEG or PNG already at most [size] px,
/// else a PNG of at most [size] px decoded by the engine (off the UI
/// thread; no upscaling).
Future<Uint8List?> resizeCover(Uint8List bytes, int size) async {
  final dims = imageDimensions(bytes);
  if (dims != null && dims.$1 <= size && dims.$2 <= size) return bytes;
  try {
    final wide = dims == null || dims.$1 >= dims.$2;
    final codec = await ui.instantiateImageCodec(bytes,
        targetWidth: wide ? size : null, targetHeight: wide ? null : size);
    final frame = await codec.getNextFrame();
    codec.dispose();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    return data?.buffer.asUint8List();
  } on Object catch (e) {
    _log.fine('cover could not be decoded: $e');
    return null;
  }
}

/// Where a song's cover comes from when its file has none or is not on
/// this device (the iPhone's Music library): a picture of at most
/// `maxSize` px on its longer side, or null.
typedef CoverFallback = Future<Uint8List?> Function(
    String contentHash, int maxSize);

/// Size asked of a [CoverFallback] for the player.
const kFullCoverSize = 1024;

/// Cover art for the library's lists, read once per song and kept small.
///
/// A song's cover is read from its file the first time a list shows it
/// (embedded picture, else `cover.jpg` & co. next to a file in the user's
/// folders), else asked of [fallback] (the iPhone's Music library, once per
/// run for a song it has nothing for), shrunk to a [thumbSize] px thumbnail
/// and kept on disk under its content hash, with a marker for songs that
/// have none. Covers found elsewhere ("Find missing covers") are kept with
/// [put], never over one the song has; a cover the user picks ("Find
/// another cover") is kept with [choose] and comes before the file's own,
/// until [unchoose]. All of it stays on this device (not synced). A
/// rewritten file has a new hash, so a new entry. Songs of the same album share the first cover found, so a
/// long list opens one file per album, not per song. File reads run on
/// another isolate, at most [concurrency] at once.
class CoverCache {
  CoverCache({
    required this.dir,
    required this.locate,
    this.fallback,
    Future<Uint8List?> Function(CoverSource source)? read,
    CoverResizer? resize,
    this.thumbSize = 256,
    int concurrency = 3,
  })  : _read = read ?? _readOnIsolate,
        _resize = resize ?? resizeCover,
        _pool = Pool(concurrency);

  final Directory dir;
  final Future<CoverSource?> Function(String contentHash) locate;
  final CoverFallback? fallback;
  final Future<Uint8List?> Function(CoverSource source) _read;
  final CoverResizer _resize;
  final int thumbSize;
  final Pool _pool;

  final _thumbs = <String, Future<File?>>{};
  final _known = <String, File?>{};
  final _albums = <String, File>{};
  final _albumPending = <String, Future<File?>>{};

  /// Songs [fallback] had nothing for, this run.
  final _noFallback = <String>{};

  /// Songs whose thumbnail came from [fallback], this run.
  final _fromFallback = <String>{};

  /// Key under which songs share a cover: album and album artist (else
  /// artist), any case. Null for songs with no album.
  static String? albumKey(String album, String albumArtist, String artist) {
    final a = album.trim().toLowerCase();
    if (a.isEmpty) return null;
    final by = (albumArtist.trim().isNotEmpty ? albumArtist : artist)
        .trim()
        .toLowerCase();
    return '$by\u0001$a';
  }

  static Future<Uint8List?> _readOnIsolate(CoverSource source) =>
      Isolate.run(() => readCoverOf(source));

  File _thumbFile(String hash) => File(p.join(dir.path, '$hash.img'));
  File _noneFile(String hash) => File(p.join(dir.path, '$hash.none'));

  /// A cover found elsewhere ([put]), full size, for the player.
  File _fullFile(String hash) => File(p.join(dir.path, '$hash.full'));

  /// A cover the user picked ([choose]): full size, and its thumbnail.
  File _chosenFile(String hash) => File(p.join(dir.path, '$hash.chosen'));
  File _chosenThumbFile(String hash) =>
      File(p.join(dir.path, '$hash.chosen.img'));

  /// The thumbnail already known for this song, without waiting: lists
  /// draw it at once when it comes back into view. `(false, null)` when it
  /// is not known yet.
  (bool, File?) peek(String contentHash, {String? albumKey}) {
    if (albumKey != null) {
      final a = _albums[albumKey];
      if (a != null) return (true, a);
    }
    if (_known.containsKey(contentHash)) return (true, _known[contentHash]);
    return (false, null);
  }

  /// The thumbnail of a song (or of its album, see [albumKey]), or null
  /// when it has no cover on this device.
  Future<File?> thumb(String contentHash, {String? albumKey}) async {
    if (albumKey == null) return _own(contentHash);
    final known = _albums[albumKey];
    if (known != null) return known;
    final pending = _albumPending[albumKey];
    if (pending != null) {
      final f = await pending;
      if (f != null) return f;
      return _own(contentHash);
    }
    final mine = _own(contentHash);
    _albumPending[albumKey] = mine;
    try {
      final f = await mine;
      if (f != null) _albums[albumKey] ??= f;
      return f;
    } finally {
      if (identical(_albumPending[albumKey], mine)) {
        unawaited(_albumPending.remove(albumKey));
      }
    }
  }

  /// The thumbnail of the first of [tracks] (content hash, album key) with
  /// a cover, for an album tile.
  Future<File?> albumThumb(List<(String, String?)> tracks) async {
    for (final (hash, key) in tracks) {
      final f = await thumb(hash, albumKey: key);
      if (f != null) return f;
    }
    return null;
  }

  Future<File?> _own(String hash) => _thumbs[hash] ??= _load(hash).then((f) {
        // Not dropped by _load (file not on this device): a final answer.
        if (_thumbs.containsKey(hash)) _known[hash] = f;
        return f;
      });

  bool _mayAsk(String hash) =>
      fallback != null && !_noFallback.contains(hash);

  /// [fallback]'s picture for [hash], or null (remembered for this run).
  Future<Uint8List?> _ask(String hash, int size) async {
    final f = fallback;
    if (f == null) return null;
    Uint8List? b;
    try {
      b = await f(hash, size);
    } on Object catch (e) {
      _log.fine('no fallback cover for $hash: $e');
    }
    if (b == null || b.isEmpty) {
      _noFallback.add(hash);
      return null;
    }
    return b;
  }

  Future<File?> _load(String hash) async {
    final chosen = _chosenThumbFile(hash);
    if (await chosen.exists()) return chosen;
    final thumb = _thumbFile(hash);
    if (await thumb.exists()) return thumb;
    // Its file was read before and has no cover.
    final none = await _noneFile(hash).exists();
    if (none && !_mayAsk(hash)) return null;
    return _pool.withResource(() async {
      var onDevice = none;
      Uint8List? picture;
      if (!none) {
        final source = await locate(hash);
        if (source != null) {
          onDevice = true;
          picture = await _read(source);
        }
      }
      var asked = false;
      if (picture == null && _mayAsk(hash)) {
        picture = await _ask(hash, thumbSize);
        asked = picture != null;
      }
      final small = picture == null ? null : await _resize(picture, thumbSize);
      if ((small == null || small.isEmpty) && !onDevice) {
        // Not on this device (yet): ask again next time.
        unawaited(_thumbs.remove(hash));
        return null;
      }
      try {
        await dir.create(recursive: true);
        if (small == null || small.isEmpty) {
          if (!none) await _noneFile(hash).writeAsBytes(const []);
          return null;
        }
        await _writeThumb(hash, small);
        if (asked) _fromFallback.add(hash);
        return thumb;
      } on FileSystemException catch (e) {
        _log.info('cover cache write failed: $e');
        return null;
      }
    });
  }

  Future<void> _writeThumb(String hash, Uint8List small) async {
    final thumb = _thumbFile(hash);
    final part = File('${thumb.path}.part');
    await part.writeAsBytes(small, flush: true);
    await part.rename(thumb.path);
    final none = _noneFile(hash);
    if (await none.exists()) await none.delete();
  }

  /// The cover of a song's file (embedded picture, else the image next to
  /// a file in the user's folders), or null. Not cached on disk.
  Future<Uint8List?> fileCover(String contentHash) async {
    final source = await locate(contentHash);
    return source == null ? null : _read(source);
  }

  /// The full-size cover of a song, for the player: one the user picked
  /// ([choose]), else its file's ([fileCover]), else one kept by [put],
  /// else [fallback]'s, else its thumbnail.
  Future<Uint8List?> full(String contentHash) async {
    try {
      final picked = _chosenFile(contentHash);
      if (await picked.exists()) return await picked.readAsBytes();
      final thumb = _chosenThumbFile(contentHash);
      if (await thumb.exists()) return await thumb.readAsBytes();
    } on FileSystemException catch (e) {
      _log.info('cover cache read failed: $e');
    }
    final own = await fileCover(contentHash);
    if (own != null) return own;
    try {
      final kept = _fullFile(contentHash);
      if (await kept.exists()) return await kept.readAsBytes();
      if (_mayAsk(contentHash)) {
        final b = await _ask(contentHash, kFullCoverSize);
        if (b != null) return b;
      }
      final thumb = _thumbFile(contentHash);
      if (await thumb.exists()) return await thumb.readAsBytes();
    } on FileSystemException catch (e) {
      _log.info('cover cache read failed: $e');
    }
    return null;
  }

  /// Whether a thumbnail of [contentHash] is on disk already.
  Future<bool> stored(String contentHash) => _thumbFile(contentHash).exists();

  /// Whether [contentHash]'s thumbnail was just asked of [fallback].
  bool fromFallback(String contentHash) => _fromFallback.contains(contentHash);

  /// Whether [contentHash] has a cover on this device: its file's, or one
  /// asked of [fallback] or kept by [put]. Reads it the first time.
  Future<bool> hasCover(String contentHash) async =>
      await _own(contentHash) != null;

  /// Keeps [picture] as the cover of [contentHash] when it has none on this
  /// device ([hasCover]): never over its own. With [keepFull], the picture
  /// itself is kept for the player too. Returns whether it was kept.
  Future<bool> put(String contentHash, Uint8List picture,
      {bool keepFull = true}) async {
    if (await hasCover(contentHash)) return false;
    final small = await _resize(picture, thumbSize);
    if (small == null || small.isEmpty) return false;
    try {
      await dir.create(recursive: true);
      if (keepFull && picture.length <= _maxPictureBytes) {
        final full = _fullFile(contentHash);
        final part = File('${full.path}.part');
        await part.writeAsBytes(picture, flush: true);
        await part.rename(full.path);
      }
      await _writeThumb(contentHash, small);
    } on FileSystemException catch (e) {
      _log.info('cover cache write failed: $e');
      return false;
    }
    final f = _thumbFile(contentHash);
    _thumbs[contentHash] = Future.value(f);
    _known[contentHash] = f;
    return true;
  }

  /// Keeps [picture] as the cover of [contentHash], before any it has (its
  /// file's too): a cover the user picked. Files are not changed; [unchoose]
  /// gives the song its own cover back. Without [keepFull], the player
  /// shows the thumbnail. Returns whether it was kept.
  Future<bool> choose(String contentHash, Uint8List picture,
      {bool keepFull = true}) async {
    final small = await _resize(picture, thumbSize);
    if (small == null || small.isEmpty) return false;
    final thumb = _chosenThumbFile(contentHash);
    try {
      await dir.create(recursive: true);
      final full = _chosenFile(contentHash);
      if (keepFull && picture.length <= _maxPictureBytes) {
        final fullPart = File('${full.path}.part');
        await fullPart.writeAsBytes(picture, flush: true);
        await fullPart.rename(full.path);
      } else if (await full.exists()) {
        await full.delete();
      }
      final part = File('${thumb.path}.part');
      await part.writeAsBytes(small, flush: true);
      await part.rename(thumb.path);
    } on FileSystemException catch (e) {
      _log.info('cover cache write failed: $e');
      return false;
    }
    _forget(contentHash);
    _thumbs[contentHash] = Future.value(thumb);
    _known[contentHash] = thumb;
    return true;
  }

  /// Whether the user picked [contentHash]'s cover ([choose]).
  Future<bool> chosen(String contentHash) =>
      _chosenThumbFile(contentHash).exists();

  /// Forgets the cover the user picked for [contentHash]: it shows its own
  /// again (its file's, else one found).
  Future<void> unchoose(String contentHash) async {
    final files = [_chosenFile(contentHash), _chosenThumbFile(contentHash)];
    for (final f in files) {
      try {
        if (await f.exists()) await f.delete();
      } on FileSystemException catch (e) {
        _log.info('cover cache delete failed: $e');
      }
    }
    _forget(contentHash);
  }

  /// Forgets what is known in memory of [contentHash] and the album
  /// sharing its thumbnail.
  void _forget(String contentHash) {
    unawaited(_thumbs.remove(contentHash));
    final old = _known.remove(contentHash);
    if (old != null) _albums.removeWhere((_, f) => f.path == old.path);
  }

  /// Asks [fallback] again for those of [hashes] without a cover (songs
  /// just found in the Music library). Returns how many got one.
  Future<int> fill(Iterable<String> hashes) async {
    if (fallback == null) return 0;
    var found = 0;
    for (final h in {...hashes}) {
      if (await _thumbFile(h).exists() || await chosen(h)) continue;
      _noFallback.remove(h);
      unawaited(_thumbs.remove(h));
      _known.remove(h);
      if (await _own(h) != null) found++;
    }
    return found;
  }

  /// Forgets what is known in memory (album sharing, songs without a
  /// cover), after covers were written into files.
  void clearMemory() {
    _thumbs.clear();
    _known.clear();
    _albums.clear();
    _albumPending.clear();
    _noFallback.clear();
  }

  /// Forgets [contentHash]'s thumbnail, on disk too.
  Future<void> invalidate(String contentHash) async {
    unawaited(_thumbs.remove(contentHash));
    _noFallback.remove(contentHash);
    final old = _known.remove(contentHash);
    _albums.removeWhere((_, f) => old != null && f.path == old.path);
    for (final f in [
      _thumbFile(contentHash),
      _noneFile(contentHash),
      _fullFile(contentHash),
      _chosenFile(contentHash),
      _chosenThumbFile(contentHash),
    ]) {
      try {
        if (await f.exists()) await f.delete();
      } on FileSystemException catch (_) {}
    }
  }
}
