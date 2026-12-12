import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, listEquals;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../catalog/ytmusic.dart' show Catalog, CatalogSong;
import '../core/cover_url.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import '../download/fetcher.dart';
import '../download/tagger.dart' show fetchHdCover;
import 'cover_cache.dart';
import 'musicbrainz.dart';

final _log = Logger('missing_covers');

class MissingCoverProgress {
  const MissingCoverProgress(
      {required this.done,
      required this.total,
      required this.found,
      this.finished = false,
      this.cancelled = false});

  /// Songs checked, of [total].
  final int done;
  final int total;

  /// Songs that got a cover.
  final int found;
  final bool finished;
  final bool cancelled;

  MissingCoverProgress _with({int? done, int? found}) => MissingCoverProgress(
      done: done ?? this.done, total: total, found: found ?? this.found);

  MissingCoverProgress _finish({bool cancelled = false}) =>
      MissingCoverProgress(
          done: done,
          total: total,
          found: found,
          finished: true,
          cancelled: cancelled);
}

/// A cover offered by "Find another cover".
class CoverCandidate {
  const CoverCandidate(this.bytes, this.source);
  final Uint8List bytes;

  /// Where it comes from: "Music library", "YouTube Music" or
  /// "MusicBrainz".
  final String source;
}

/// "Find missing covers" (every device): for songs with no cover on this
/// device, the iPhone's Music library first (the [CoverCache]'s fallback),
/// then a song of the same album that has one, then online: the YouTube
/// Music cover of a downloaded song, else the Cover Art Archive cover of
/// the release MusicBrainz finds. Covers found are kept by the cover cache
/// ([CoverCache.put]); files are not changed, and a song's own cover is
/// never replaced.
class MissingCoverService {
  MissingCoverService({
    required this.db,
    required this.cache,
    required this.fetcher,
    required this.jobsRoot,
    this.musicBrainz,
    this.catalog,
    this.minScore = 70,
  });

  final AppDatabase db;
  final CoverCache cache;

  /// For YouTube Music covers.
  final Fetcher fetcher;
  final Directory jobsRoot;

  /// Null: no MusicBrainz lookup.
  final MusicBrainz? musicBrainz;

  /// For "Find another cover": YouTube Music search. Null: none.
  final Catalog? catalog;

  /// MusicBrainz matches scoring less are not trusted with a cover.
  final int minScore;

  /// MusicBrainz failures in a row before online lookups stop for the run
  /// (offline).
  static const maxFailures = 3;

  final _progress = ValueNotifier<MissingCoverProgress?>(null);
  Future<MissingCoverProgress>? _running;
  bool _cancel = false;
  int _failures = 0;

  ValueListenable<MissingCoverProgress?> get progress => _progress;
  Future<MissingCoverProgress>? get running => _running;

  /// Starts the run, or returns the running one. It belongs to this
  /// service: leaving the page does not stop it.
  Future<MissingCoverProgress> start() => _running ??= _run();

  /// Stops after the current album.
  void cancel() => _cancel = true;

  /// Live songs (one per content) by album, in album order; a song with no
  /// album alone.
  Future<List<List<Track>>> groups() async {
    final tracks = await (db.select(db.tracks)
          ..where((t) => t.deleted.equals(false))
          ..orderBy([
            (t) => OrderingTerm.asc(t.albumArtist),
            (t) => OrderingTerm.asc(t.album),
            (t) => OrderingTerm.asc(t.discNo),
            (t) => OrderingTerm.asc(t.trackNo),
          ]))
        .get();
    final seen = <String>{};
    final byKey = <String, List<Track>>{};
    for (final t in tracks) {
      if (!seen.add(t.contentHash)) continue;
      final key = CoverCache.albumKey(t.album, t.albumArtist, t.artist) ??
          '\u0000${t.contentHash}';
      (byKey[key] ??= []).add(t);
    }
    return byKey.values.toList();
  }

  Future<MissingCoverProgress> _run() async {
    _cancel = false;
    _failures = 0;
    var prog = const MissingCoverProgress(done: 0, total: 0, found: 0);
    try {
      final all = await groups();
      prog = MissingCoverProgress(
          done: 0,
          total: all.fold<int>(0, (n, g) => n + g.length),
          found: 0);
      _progress.value = prog;
      for (final g in all) {
        if (_cancel) {
          prog = prog._finish(cancelled: true);
          break;
        }
        final found = await fillGroup(g);
        prog = prog._with(done: prog.done + g.length, found: prog.found + found);
        _progress.value = prog;
      }
    } on Object catch (e, st) {
      _log.warning('finding covers stopped', e, st);
    } finally {
      _running = null;
    }
    if (!prog.finished) prog = prog._finish();
    _progress.value = prog;
    if (prog.found > 0) _log.info('${prog.found} covers found');
    return prog;
  }

  /// The live songs (one per content) sharing [t]'s cover: its album's
  /// ([CoverCache.albumKey]), in album order, with [t] always in it; [t]
  /// alone when it has no album.
  Future<List<Track>> groupOf(Track t) async {
    final key = CoverCache.albumKey(t.album, t.albumArtist, t.artist);
    if (key == null) return [t];
    final album = t.album.trim().toLowerCase();
    final tracks = await (db.select(db.tracks)
          ..where((x) =>
              x.deleted.equals(false) & x.album.trim().lower().equals(album))
          ..orderBy([
            (x) => OrderingTerm.asc(x.discNo),
            (x) => OrderingTerm.asc(x.trackNo),
          ]))
        .get();
    final seen = <String>{};
    final group = <Track>[];
    for (final x in tracks) {
      if (CoverCache.albumKey(x.album, x.albumArtist, x.artist) == key &&
          seen.add(x.contentHash)) {
        group.add(x);
      }
    }
    if (!seen.contains(t.contentHash)) group.insert(0, t);
    return group;
  }

  /// "Find cover" for one song: looks for a cover for [t] and the songs of
  /// its album without one, [coverUrl] (a catalog cover) first when given,
  /// then as [fillGroup] does. Returns whether [t] has a cover now.
  Future<bool> findFor(Track t, {String? coverUrl}) async {
    await fillGroup(await groupOf(t), coverUrl: coverUrl);
    return cache.hasCover(t.contentHash);
  }

  /// Gives the songs of one album without a cover one: [coverUrl] (a
  /// catalog cover) first when given, then a song of the album with one,
  /// then online. Returns how many got one.
  Future<int> fillGroup(List<Track> group, {String? coverUrl}) async {
    final missing = <Track>[];
    String? withCover;
    var found = 0;
    for (final t in group) {
      final before = await cache.stored(t.contentHash);
      if (await cache.hasCover(t.contentHash)) {
        withCover ??= t.contentHash;
        // Asked of the Music library just now.
        if (!before && cache.fromFallback(t.contentHash)) found++;
      } else {
        missing.add(t);
      }
    }
    if (missing.isEmpty) return found;
    var picture = coverUrl == null ? null : await _catalogCover(coverUrl);
    picture ??= withCover != null
        ? await cache.full(withCover)
        : await _online(group, tried: coverUrl);
    if (picture == null) return found;
    for (final t in missing) {
      if (await cache.put(t.contentHash, picture,
          keepFull: picture.length <= _maxKeptBytes)) {
        found++;
      }
    }
    return found;
  }

  /// A cover shared by songs of an album is kept full size up to this.
  static const _maxKeptBytes = 1024 * 1024;

  /// The catalog cover at [url] (its HD version first), or null.
  Future<Uint8List?> _catalogCover(String url) => _job(
      (dir) async => (await fetchHdCover(fetcher, url, dir))?.file);

  /// [tried]: a catalog cover already asked for.
  Future<Uint8List?> _online(List<Track> group, {String? tried}) async {
    // A song downloaded from YouTube Music: its catalog cover (the iPhone
    // cannot write it into the file).
    final ids = [for (final t in group) t.id];
    final wanted = await (db.select(db.wantedSongs)
          ..where((w) =>
              w.deleted.equals(false) &
              w.resolvedTrackId.isIn(ids) &
              w.coverUrl.isNotNull()))
        .get();
    for (final w in wanted) {
      if (w.coverUrl == tried) continue;
      final b = await _catalogCover(w.coverUrl!);
      if (b != null) return b;
    }
    final mb = musicBrainz;
    if (mb == null || _failures >= maxFailures) return null;
    final t = group.first;
    if (t.title.trim().isEmpty) return null;
    final List<MbMatch> matches;
    try {
      matches = await mb.search(
          title: t.title,
          artist: t.artist,
          durationMs: t.durationMs > 0 ? t.durationMs : null);
      _failures = 0;
    } on Object catch (e) {
      _failures++;
      _log.info('MusicBrainz search for ${t.id} failed: $e');
      return null;
    }
    for (final m in matches) {
      final url = m.coverUrl;
      if (url == null || m.score < minScore || !sameAlbum(t.album, m.album)) {
        continue;
      }
      final b = await _coverArt(mb, url);
      if (b != null) return b;
    }
    return null;
  }

  /// The Cover Art Archive picture at [url], or null.
  Future<Uint8List?> _coverArt(MusicBrainz mb, Uri url) => _job((dir) async {
        final f = File(p.join(dir.path, 'cover.jpg'));
        try {
          await mb.fetcher.download(url, f, maxBytes: kMaxCoverBytes);
          return f;
        } on FetchException catch (e) {
          // The release has no front cover (404).
          _log.fine('no cover at $url: ${e.message}');
          return null;
        }
      });

  /// "Find another cover": covers to pick from for [t], as they come: the
  /// Music library's artwork (iPhone), YouTube Music's (the song's
  /// download, then a search for its artist and title, else album), then
  /// the Cover Art Archive's for the releases MusicBrainz finds for its
  /// album, at most [perSource] each online. Pictures the same as its
  /// current cover, or as one already offered, are skipped. Searches carry
  /// only the artist, title and album.
  Stream<CoverCandidate> candidatesFor(Track t, {int perSource = 3}) async* {
    final seen = <Uint8List>[];
    final current = await cache.full(t.contentHash);
    if (current != null) seen.add(current);
    CoverCandidate? fresh(Uint8List? b, String source) {
      if (b == null || b.isEmpty) return null;
      if (seen.any((s) => listEquals(s, b))) return null;
      seen.add(b);
      return CoverCandidate(b, source);
    }

    final fallback = cache.fallback;
    if (fallback != null) {
      Uint8List? b;
      try {
        b = await fallback(t.contentHash, kFullCoverSize);
      } on Object catch (e) {
        _log.fine('no Music library cover for ${t.id}: $e');
      }
      if (fresh(b, 'Music library') case final c?) yield c;
    }
    for (final url in await _catalogUrls(t, perSource)) {
      if (fresh(await _catalogCover(url), 'YouTube Music') case final c?) {
        yield c;
      }
    }
    final mb = musicBrainz;
    if (mb == null || t.title.trim().isEmpty) return;
    var matches = const <MbMatch>[];
    try {
      matches = await mb.search(
          title: t.title,
          artist: t.artist,
          durationMs: t.durationMs > 0 ? t.durationMs : null);
    } on Object catch (e) {
      _log.info('MusicBrainz search for ${t.id} failed: $e');
    }
    final releases = <String>{};
    for (final m in matches) {
      final url = m.coverUrl;
      if (url == null ||
          m.score < minScore ||
          !sameAlbum(t.album, m.album) ||
          !releases.add(m.releaseId!)) {
        continue;
      }
      if (fresh(await _coverArt(mb, url), 'MusicBrainz') case final c?) {
        yield c;
      }
      if (releases.length >= perSource) break;
    }
  }

  /// Catalog covers for [t]: its download's, then those of the songs a
  /// search for its artist and title finds (its album first; else a
  /// search for its artist and album), at most [max] found by search.
  /// Not video frames (16:9).
  Future<List<String>> _catalogUrls(Track t, int max) async {
    final urls = <String>{};
    final wanted = await (db.select(db.wantedSongs)
          ..where((w) =>
              w.deleted.equals(false) &
              w.resolvedTrackId.equals(t.id) &
              w.coverUrl.isNotNull()))
        .get();
    urls.addAll([
      for (final w in wanted)
        if (videoThumbnailId(w.coverUrl!) == null) w.coverUrl!,
    ]);
    final c = catalog;
    if (c == null || t.title.trim().isEmpty) return urls.toList();
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
    final artist = norm(t.artist);
    bool byArtist(CatalogSong s) {
      if (artist.isEmpty) return true;
      final a = norm(s.artist);
      return a.isNotEmpty && (a.contains(artist) || artist.contains(a));
    }

    Future<List<String>> search(String query, {bool albumOnly = false}) async {
      final List<CatalogSong> songs;
      try {
        songs = await c.searchSongs(query.trim());
      } on Object catch (e) {
        _log.info('catalog search for ${t.id} failed: $e');
        return const [];
      }
      bool ofAlbum(CatalogSong s) =>
          t.album.trim().isNotEmpty && sameAlbum(t.album, s.album?.title ?? '');
      final mine = songs.where(byArtist);
      // Its album first.
      final fit = [
        ...mine.where(ofAlbum),
        if (!albumOnly) ...mine.where((s) => !ofAlbum(s)),
      ];
      return [
        for (final s in fit)
          if (s.cover(544) case final url?)
            if (videoThumbnailId(url) == null) url,
      ];
    }

    final found = <String>{
      ...await search('${t.artist} ${t.title}'),
    };
    if (found.isEmpty && t.album.trim().isNotEmpty) {
      found.addAll(await search('${t.artist} ${t.album}', albumOnly: true));
    }
    urls.addAll(found.where((u) => !urls.contains(u)).take(max));
    return urls.toList();
  }

  /// Makes [picture] the cover of [t] and of the songs of its album
  /// ([groupOf]), before their files' own, so the album looks the same
  /// everywhere ("Find another cover"). Kept on this device only; files are
  /// not changed. Returns whether [t] took it.
  Future<bool> choose(Track t, Uint8List picture) async {
    var kept = false;
    for (final x in await groupOf(t)) {
      final mine = x.contentHash == t.contentHash;
      final ok = await cache.choose(x.contentHash, picture,
          keepFull: mine || picture.length <= _maxKeptBytes);
      if (mine) kept = ok;
    }
    return kept;
  }

  /// Gives [t] and the songs of its album their own covers back (undoes
  /// [choose]).
  Future<void> useFileCover(Track t) async {
    for (final x in await groupOf(t)) {
      await cache.unchoose(x.contentHash);
    }
  }

  /// The bytes of the file [fetch] leaves in a job folder, or null.
  Future<Uint8List?> _job(Future<File?> Function(Directory dir) fetch) async {
    final dir = Directory(p.join(jobsRoot.path, 'cover-${newId()}'));
    try {
      await dir.create(recursive: true);
      final f = await fetch(dir);
      if (f == null || !await f.exists()) return null;
      final b = await f.readAsBytes();
      return b.isEmpty ? null : b;
    } on Object catch (e) {
      _log.info('cover not fetched: $e');
      return null;
    } finally {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } on FileSystemException catch (_) {}
    }
  }

  /// Whether MusicBrainz's [found] album is the song's [album]: any when
  /// the song has none; else the same letters and digits, or one within
  /// the other ("Discovery" and "Discovery (Deluxe)").
  static bool sameAlbum(String album, String found) {
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
    final a = norm(album);
    if (a.isEmpty) return true;
    final b = norm(found);
    if (b.isEmpty) return false;
    return a == b || a.contains(b) || b.contains(a);
  }
}

/// Covers for songs this device just downloaded, when their file came
/// without one (the iPhone has no FFmpeg to write it; on the PC, a cover
/// that could not be fetched): the catalog cover the download knew, else
/// [MissingCoverService.findFor]'s lookup for the song's album. Kept by the
/// cover cache: files are not changed and a song's own cover is never
/// replaced. One song at a time, never in the download queue's way;
/// failures are only logged.
class DownloadCovers {
  DownloadCovers({required this.repo, required this.covers});

  final LibraryRepository repo;
  final MissingCoverService covers;

  Future<void> _last = Future.value();

  CoverCache get _cache => covers.cache;

  /// Looks for [song]'s cover once the songs before it are done. Completes
  /// with whether a cover was found for it (false when its file has one).
  Future<bool> add(WantedSong song, String trackId) {
    final r = _last.then((_) => _find(song, trackId));
    _last = r.then((_) {});
    return r;
  }

  Future<bool> _find(WantedSong song, String trackId) async {
    try {
      final t = await repo.trackById(trackId);
      if (t == null || t.deleted) return false;
      if (await _cache.hasCover(t.contentHash)) return false;
      final found = await covers.findFor(t, coverUrl: song.coverUrl);
      _log.info('${song.id}: ${found ? 'cover found' : 'no cover found'}');
      return found;
    } on Object catch (e, st) {
      _log.warning('${song.id}: cover lookup failed', e, st);
      return false;
    }
  }
}
