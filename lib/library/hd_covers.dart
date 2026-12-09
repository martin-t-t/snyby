import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/cover_url.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/db/tables.dart';
import '../download/fetcher.dart';
import '../download/process_runner.dart';
import '../download/tagger.dart';
import 'cover_cache.dart';
import 'file_tag_writer.dart';

final _log = Logger('hd_covers');

class HdCoverProgress {
  const HdCoverProgress(
      {required this.done,
      required this.total,
      required this.updated,
      required this.failed,
      this.finished = false,
      this.cancelled = false});
  final int done;
  final int total;
  final int updated;
  final int failed;
  final bool finished;
  final bool cancelled;

  HdCoverProgress _next({bool updated = false, bool failed = false}) =>
      HdCoverProgress(
          done: done + 1,
          total: total,
          updated: this.updated + (updated ? 1 : 0),
          failed: this.failed + (failed ? 1 : 0));

  HdCoverProgress _finish({bool cancelled = false}) => HdCoverProgress(
      done: done,
      total: total,
      updated: updated,
      failed: failed,
      finished: true,
      cancelled: cancelled);
}

/// What happened to one song.
enum HdCoverOutcome { updated, alreadyHd, noBetter, failed }

/// "Get HD covers for downloaded songs" (PC): songs downloaded from YouTube
/// Music got the small thumbnail search returned. Their catalog cover link
/// is kept with the wanted song: this fetches it again in HD (see
/// [hdCoverCandidates]) and writes it into the file with [FileTagWriter],
/// for songs whose cover is under [minSide] px.
class HdCoverService {
  HdCoverService({
    required this.db,
    required this.fetcher,
    required this.writer,
    required this.runner,
    required this.ffmpeg,
    required this.jobsRoot,
    required this.currentCover,
    this.minSide = 500,
  });

  final AppDatabase db;
  final Fetcher fetcher;
  final FileTagWriter writer;
  final ProcessRunner runner;
  final Future<String> Function() ffmpeg;
  final Directory jobsRoot;

  /// The cover a song's file has now (content hash), or null.
  final Future<Uint8List?> Function(String contentHash) currentCover;

  /// Covers at least this large on their shorter side are left alone.
  final int minSide;

  final _progress = ValueNotifier<HdCoverProgress?>(null);
  Future<HdCoverProgress>? _running;
  bool _cancel = false;

  ValueListenable<HdCoverProgress?> get progress => _progress;
  Future<HdCoverProgress>? get running => _running;

  /// Starts the batch, or returns the running one. It belongs to this
  /// service: leaving the page does not stop it.
  Future<HdCoverProgress> start() => _running ??= _run();

  /// Stops after the current song.
  void cancel() => _cancel = true;

  /// Downloaded songs with a catalog cover link: (track id, cover URL).
  Future<List<(String, String)>> candidates() async {
    final rows = await (db.select(db.wantedSongs)
          ..where((w) =>
              w.deleted.equals(false) &
              w.state.equals(WantedState.resolved) &
              w.resolvedTrackId.isNotNull() &
              w.coverUrl.isNotNull()))
        .get();
    final seen = <String>{};
    return [
      for (final w in rows)
        if (seen.add(w.resolvedTrackId!)) (w.resolvedTrackId!, w.coverUrl!),
    ];
  }

  Future<HdCoverProgress> _run() async {
    _cancel = false;
    var prog = const HdCoverProgress(done: 0, total: 0, updated: 0, failed: 0);
    try {
      final list = await candidates();
      prog = HdCoverProgress(done: 0, total: list.length, updated: 0, failed: 0);
      _progress.value = prog;
      for (final (trackId, url) in list) {
        if (_cancel) {
          prog = prog._finish(cancelled: true);
          break;
        }
        final r = await updateTrack(trackId, url);
        prog = prog._next(
            updated: r == HdCoverOutcome.updated,
            failed: r == HdCoverOutcome.failed);
        _progress.value = prog;
      }
    } on Object catch (e, st) {
      _log.warning('HD covers stopped', e, st);
    } finally {
      _running = null;
    }
    if (!prog.finished) prog = prog._finish();
    _progress.value = prog;
    return prog;
  }

  /// Fetches [coverUrl] in HD and writes it into [trackId]'s file when it
  /// is larger than the file's cover and that one is under [minSide] px.
  Future<HdCoverOutcome> updateTrack(String trackId, String coverUrl) async {
    final t = await (db.select(db.tracks)..where((t) => t.id.equals(trackId)))
        .getSingleOrNull();
    if (t == null || t.deleted) return HdCoverOutcome.noBetter;
    final now = await currentCover(t.contentHash);
    final nowSize = now == null ? null : imageDimensions(now);
    if (nowSize != null && _side(nowSize) >= minSide) {
      return HdCoverOutcome.alreadyHd;
    }
    final job = Directory(p.join(jobsRoot.path, 'hdcover-${newId()}'));
    try {
      await job.create(recursive: true);
      final fetched = await fetchHdCover(fetcher, coverUrl, job);
      if (fetched == null) return HdCoverOutcome.noBetter;
      var cover = fetched.file;
      if (videoThumbnailId(fetched.url) != null) {
        cover = await cropToSquare(runner, await ffmpeg(), cover, job) ?? cover;
      }
      final newSize = imageDimensions(await cover.readAsBytes());
      if (now != null &&
          (newSize == null ||
              (nowSize != null && _side(newSize) <= _side(nowSize)))) {
        return HdCoverOutcome.noBetter;
      }
      final r = await writer.writeTrack(trackId, cover: cover);
      return switch (r.outcome) {
        FileTagOutcome.written => HdCoverOutcome.updated,
        FileTagOutcome.failed => HdCoverOutcome.failed,
        _ => HdCoverOutcome.noBetter,
      };
    } on Object catch (e) {
      _log.info('HD cover for $trackId failed: $e');
      return HdCoverOutcome.failed;
    } finally {
      try {
        if (await job.exists()) await job.delete(recursive: true);
      } on FileSystemException catch (_) {}
    }
  }

  static int _side((int, int) size) =>
      size.$1 < size.$2 ? size.$1 : size.$2;
}
