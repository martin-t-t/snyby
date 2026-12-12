import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/cover_url.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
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
    this.minScore = 70,
  });

  final AppDatabase db;
  final CoverCache cache;

  /// For YouTube Music covers.
  final Fetcher fetcher;
  final Directory jobsRoot;

  /// Null: no MusicBrainz lookup.
  final MusicBrainz? musicBrainz;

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

  /// Gives the songs of one album without a cover one. Returns how many
  /// got one.
  Future<int> fillGroup(List<Track> group) async {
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
    final picture = withCover != null
        ? await cache.full(withCover)
        : await _online(group);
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

  Future<Uint8List?> _online(List<Track> group) async {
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
      final b = await _job((dir) async =>
          (await fetchHdCover(fetcher, w.coverUrl!, dir))?.file);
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
      final b = await _job((dir) async {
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
      if (b != null) return b;
    }
    return null;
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
