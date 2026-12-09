import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import '../download/process_runner.dart';
import '../download/tagger.dart' show ffmetadata, flacPictureBlock;
import 'content_store.dart';
import 'importer.dart';
import 'tag_reader.dart';

final _log = Logger('file_tags');

/// What happened to one song's file.
enum FileTagOutcome {
  /// The file now has the library's tags.
  written,

  /// The file already had them.
  same,

  /// The file is in one of the user's folders and the switch is off (D4).
  skippedFolder,

  /// No file on this device (another device has it).
  noFile,

  /// Left alone: its format cannot hold the library's tags (raw AAC, WAV,
  /// AIFF…), or, when writing every file, its tags cannot be read to tell
  /// whether they differ.
  unsupported,

  /// FFmpeg could not write it; the library edit stays.
  failed,
}

class FileTagResult {
  const FileTagResult(this.outcome, [this.reason]);
  final FileTagOutcome outcome;
  final String? reason;
}

class FileTagProgress {
  const FileTagProgress(
      {required this.done,
      required this.total,
      required this.written,
      required this.failed,
      this.finished = false});
  final int done;
  final int total;
  final int written;
  final int failed;

  /// The batch is over.
  final bool finished;

  FileTagProgress _finish() => FileTagProgress(
      done: done, total: total, written: written, failed: failed, finished: true);
}

/// Replacing a file in the user's folders failed: on Windows, the file is
/// open (playing, or in another app).
class _FileBusy implements Exception {
  _FileBusy(this.cause);
  final FileSystemException cause;
}

/// Where one song's file is, or why it cannot be written.
class _Target {
  const _Target(this.path, this.file, {required this.inStore}) : stop = null;
  const _Target.stop(this.stop)
      : path = '',
        file = null,
        inStore = false;
  final String path;
  final LocalFile? file;
  final bool inStore;
  final FileTagResult? stop;
}

/// Writes the library's tags into the music files on the PC (M4 Task 5, A1,
/// D4, D6), with FFmpeg and stream copy only.
///
/// Rewriting a file changes its hash: a store file goes through
/// [Importer.replaceFile], which keeps the track's id, playlists and counts
/// (`originalHash`). A file in the user's folders is replaced in place
/// (`.part` + rename) and its `local_files` row updated in the same
/// transaction, so a rescan doesn't import it as a new song.
class FileTagWriter {
  FileTagWriter({
    required this.db,
    required this.repo,
    required this.store,
    required this.importer,
    required this.runner,
    required this.ffmpeg,
    required this.jobsRoot,
    this.timeout = const Duration(minutes: 2),
  });

  final AppDatabase db;
  final LibraryRepository repo;
  final ContentStore store;
  final Importer importer;
  final ProcessRunner runner;
  final Future<String> Function() ffmpeg;
  final Directory jobsRoot;
  final Duration timeout;

  static const folderFilesKey = 'write_tags_into_folder_files';

  /// "Also write tags into files in my folders" (D4), off by default.
  Future<bool> writeFolderFiles() async =>
      await repo.pref(folderFilesKey) == '1';

  Future<void> setWriteFolderFiles(bool on) =>
      repo.setPref(folderFilesKey, on ? '1' : '0');

  /// Formats whose files take the library's tags and a cover (D7). Raw AAC
  /// (ADTS), WAV, AIFF and WMA cannot hold them all: they are left alone.
  static const writableFormats = {
    'mp3', 'm4a', 'mp4', 'flac', 'ogg', 'oga', 'opus',
  };

  /// Ogg cannot hold a picture stream: the cover goes in a
  /// `METADATA_BLOCK_PICTURE` comment instead.
  static const _oggLike = {'opus', 'ogg', 'oga'};

  /// Message for a file that cannot be replaced because it is open.
  static const busyMessage = "SnyBy can't change this song's file while it "
      'is playing or open in another app. Try again when it has stopped.';

  /// Why [trackId]'s file cannot be written on this device, or null when it
  /// can (the tag editor says so next to the cover).
  Future<String?> whyNotWritable(String trackId) async {
    final t = await repo.trackById(trackId);
    if (t == null || t.deleted) return 'the song is not in the library';
    return (await _target(t)).stop?.reason;
  }

  Future<_Target> _target(Track t) async {
    final files = await (db.select(db.localFiles)
          ..where((f) =>
              f.contentHash.equals(t.contentHash) &
              f.missing.equals(false) &
              f.excluded.equals(false)))
        .get();
    final stored = files.where((f) => f.source == 'store').firstOrNull;
    final folder = files.where((f) => f.source == 'external').firstOrNull;
    final file = stored ?? folder;
    if (file == null) {
      return const _Target.stop(FileTagResult(
          FileTagOutcome.noFile, 'the music file is on another device'));
    }
    if (stored == null && !await writeFolderFiles()) {
      return const _Target.stop(FileTagResult(
          FileTagOutcome.skippedFolder,
          'the music file is in one of your folders, and “Also write tags '
          'into files in my folders” is off in Settings'));
    }
    final path = stored != null ? store.resolveRelative(stored.path) : file.path;
    if (!File(path).existsSync()) {
      return const _Target.stop(FileTagResult(
          FileTagOutcome.noFile, 'the music file is not on this PC'));
    }
    final ext = t.fileExt.toLowerCase();
    if (!writableFormats.contains(ext)) {
      return _Target.stop(FileTagResult(FileTagOutcome.unsupported,
          '.$ext files cannot hold these tags'));
    }
    return _Target(path, file, inStore: stored != null);
  }

  /// Writes [trackId]'s library tags into its file, when they differ, and
  /// [cover] (JPEG or PNG) when given.
  ///
  /// In a [batch] (every song), a file whose tags cannot be read is left
  /// alone: there is no telling whether it differs, and it would be
  /// rewritten on every run.
  Future<FileTagResult> writeTrack(String trackId,
      {File? cover, bool batch = false}) async {
    final t = await repo.trackById(trackId);
    if (t == null || t.deleted) {
      return const FileTagResult(
          FileTagOutcome.noFile, 'the song is not in the library');
    }
    final target = await _target(t);
    if (target.stop case final stop?) return stop;
    final path = target.path;
    final ext = t.fileExt.toLowerCase();

    if (cover == null) {
      TrackTags? tags;
      try {
        tags = await importer.tags.read(path);
      } on Object catch (e) {
        _log.info('could not read tags of $path: $e');
      }
      if (tags != null && tags.readable && sameTags(tags, t)) {
        return const FileTagResult(FileTagOutcome.same);
      }
      if (batch && (tags == null || !tags.readable)) {
        return const FileTagResult(FileTagOutcome.unsupported,
            "SnyBy can't read this file's tags");
      }
    }

    Directory? job;
    try {
      job = Directory(p.join(jobsRoot.path, 'tags-${newId()}'));
      await job.create(recursive: true);
      final out = File(p.join(job.path, 'tagged.$ext'));
      String? pictureMeta;
      if (_oggLike.contains(ext)) {
        final picture = cover != null
            ? await _coverJpeg(cover, job)
            : await _currentPicture(path, job);
        if (cover != null && picture == null) {
          return const FileTagResult(
              FileTagOutcome.failed, 'the picture could not be read');
        }
        if (picture != null) {
          final meta = File(p.join(job.path, 'picture.ffmeta'));
          await meta.writeAsString(ffmetadata({
            'METADATA_BLOCK_PICTURE':
                base64.encode(flacPictureBlock(await picture.readAsBytes())),
          }));
          pictureMeta = meta.path;
        }
      }
      final r = await runner.run(
          await ffmpeg(),
          arguments(path, out.path, t,
              cover: pictureMeta == null ? cover?.path : null,
              pictureMeta: pictureMeta),
          timeout: timeout);
      if (!r.ok || !out.existsSync() || out.lengthSync() == 0) {
        final why = r.timedOut
            ? 'FFmpeg took too long'
            : r.stderr.trim().split('\n').last.trim();
        return FileTagResult(
            FileTagOutcome.failed, why.isEmpty ? 'FFmpeg failed' : why);
      }
      final hash = await importer.hasher(out.path);
      // FFmpeg wrote the very same bytes: nothing to replace.
      if (hash == t.contentHash) return const FileTagResult(FileTagOutcome.same);
      if (target.inStore) {
        await importer.replaceFile(t.id, out.path, hash: hash);
      } else {
        await _replaceInFolder(t, target.file!, out, hash);
      }
      return const FileTagResult(FileTagOutcome.written);
    } on _FileBusy catch (e) {
      _log.warning('file of ${t.id} is busy: ${e.cause}');
      return const FileTagResult(FileTagOutcome.failed, busyMessage);
    } on Object catch (e, st) {
      _log.warning('writing tags of ${t.id} failed', e, st);
      return FileTagResult(FileTagOutcome.failed, '$e');
    } finally {
      try {
        if (job != null && job.existsSync()) await job.delete(recursive: true);
      } on FileSystemException catch (_) {}
    }
  }

  /// The picked cover as a JPEG of at most 1200 px (D7), or null.
  Future<File?> _coverJpeg(File cover, Directory job) async {
    final out = File(p.join(job.path, 'cover.jpg'));
    final r = await runner.run(
        await ffmpeg(), coverArguments(cover.path, out.path),
        timeout: timeout);
    if (!r.ok || !out.existsSync() || out.lengthSync() == 0) {
      _log.info('cover conversion failed: ${r.stderr.trim()}');
      return null;
    }
    return out;
  }

  /// The picture an Ogg/Opus file has now, or null. FFmpeg reads it as a
  /// picture stream that the Ogg muxer cannot write back: it is put back as
  /// a comment.
  Future<File?> _currentPicture(String path, Directory job) async {
    final out = File(p.join(job.path, 'current.picture'));
    final r = await runner.run(
        await ffmpeg(), pictureArguments(path, out.path),
        timeout: timeout);
    if (!r.ok || !out.existsSync() || out.lengthSync() == 0) return null;
    return out;
  }

  /// "Write library tags into files" (D6): every song whose file differs.
  /// Running it again picks up where it stopped (written files are "same").
  /// Files that cannot hold tags are not even looked at.
  Stream<FileTagProgress> writeAll() async* {
    final ids = await (db.selectOnly(db.tracks)
          ..addColumns([db.tracks.id])
          ..where(db.tracks.deleted.equals(false) &
              db.tracks.fileExt.lower().isIn(writableFormats)))
        .map((r) => r.read(db.tracks.id)!)
        .get();
    var done = 0, written = 0, failed = 0;
    yield FileTagProgress(done: 0, total: ids.length, written: 0, failed: 0);
    for (final id in ids) {
      final r = await writeTrack(id, batch: true);
      done++;
      if (r.outcome == FileTagOutcome.written) written++;
      if (r.outcome == FileTagOutcome.failed) failed++;
      yield FileTagProgress(
          done: done, total: ids.length, written: written, failed: failed);
    }
  }

  final _batch = ValueNotifier<FileTagProgress?>(null);
  Future<FileTagProgress>? _running;

  /// Progress of the last or current [startWriteAll], for the settings page.
  ValueListenable<FileTagProgress?> get batchProgress => _batch;

  /// The running [startWriteAll], or null.
  Future<FileTagProgress>? get batchRunning => _running;

  /// Runs [writeAll] as a job of this service, so it carries on when the
  /// page that started it closes. While one runs, returns it.
  Future<FileTagProgress> startWriteAll() => _running ??= _runAll();

  Future<FileTagProgress> _runAll() async {
    var last = const FileTagProgress(done: 0, total: 0, written: 0, failed: 0);
    try {
      await for (final p in writeAll()) {
        last = p;
        _batch.value = p;
      }
    } on Object catch (e, st) {
      _log.warning('writing tags into files stopped', e, st);
    } finally {
      _running = null;
    }
    _batch.value = last._finish();
    return _batch.value!;
  }

  Future<void> _replaceInFolder(
      Track t, LocalFile row, File tagged, String hash) async {
    if (await repo.findLiveTrackByHash(hash) != null) {
      throw StateError('this file is already in the library');
    }
    final part = File('${row.path}.part');
    try {
      await tagged.copy(part.path);
      final stat = await part.stat();
      await db.transaction(() async {
        await (db.update(db.localFiles)..where((f) => f.path.equals(row.path)))
            .write(LocalFilesCompanion(
          contentHash: Value(hash),
          size: Value(stat.size),
          mtime: Value(stat.modified.millisecondsSinceEpoch),
        ));
        await repo.replaceTrackFile(t.id,
            contentHash: hash, fileExt: t.fileExt, fileSize: stat.size);
        // Last: if the file cannot be replaced, the index and the library
        // roll back with it, and the two never disagree.
        try {
          await part.rename(row.path);
        } on FileSystemException catch (e) {
          throw _FileBusy(e);
        }
      });
    } finally {
      try {
        if (await part.exists()) await part.delete();
      } on FileSystemException catch (e) {
        _log.warning('could not remove ${part.path}: $e');
      }
    }
  }

  static const _vorbisLike = {'opus', 'ogg', 'oga', 'flac'};

  /// Inputs read local files only: no network or other protocols, whatever
  /// a file name or a playlist-like file may point to.
  static const _localOnly = ['-protocol_whitelist', 'file,pipe'];

  static const _scale =
      "scale='min(1200,iw)':'min(1200,ih)':force_original_aspect_ratio=decrease";

  /// The exact FFmpeg argv (tested). Everything in the file is kept (other
  /// tags, cover, streams); the library's fields are set, and an empty one
  /// removes the tag. Values go as argv entries, never through a shell.
  ///
  /// With [cover], the file's pictures are replaced by it, as a JPEG at
  /// most 1200 px on its longer side (D7). Ogg/Opus files keep only their
  /// audio (Ogg cannot hold a picture stream) and get their picture from
  /// [pictureMeta], an FFmetadata file with a `METADATA_BLOCK_PICTURE`.
  static List<String> arguments(String input, String output, Track t,
      {String? cover, String? pictureMeta}) {
    final ext = p.extension(output).replaceFirst('.', '').toLowerCase();
    final vorbis = _vorbisLike.contains(ext);
    final ogg = _oggLike.contains(ext);
    if (ogg && cover != null) {
      throw ArgumentError.value(cover, 'cover', 'Ogg takes pictureMeta');
    }
    final tags = <(String, String), String>{
      ('title', 'TITLE'): t.title,
      ('artist', 'ARTIST'): t.artist,
      ('album', 'ALBUM'): t.album,
      ('album_artist', 'ALBUMARTIST'): t.albumArtist,
      ('track', 'TRACKNUMBER'): t.trackNo?.toString() ?? '',
      ('disc', 'DISCNUMBER'): t.discNo?.toString() ?? '',
      ('date', 'DATE'): t.year?.toString() ?? '',
      ('genre', 'GENRE'): t.genre,
    };
    return [
      '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
      ..._localOnly, '-i', input,
      if (pictureMeta != null) ...[
        '-f', 'ffmetadata', ..._localOnly, '-i', pictureMeta,
      ],
      if (cover != null) ...[
        ..._localOnly, '-i', cover,
        '-map', '0:a',
        '-map', '1:v:0',
        '-disposition:v:0', 'attached_pic',
        '-metadata:s:v:0', 'comment=Cover (front)',
      ] else if (ogg) ...['-map', '0:a'] else ...['-map', '0'],
      '-map_metadata', '0',
      // The audio stream's own tags, plus the picture comment.
      if (pictureMeta != null) ...[
        '-map_metadata:s:a:0', '0:s:a:0',
        '-map_metadata:s:a:0', '1:g',
      ],
      for (final MapEntry(key: (generic, upper), :value) in tags.entries) ...[
        '-metadata', '${vorbis ? upper : generic}=$value',
        // Ogg keeps tags on the audio stream.
        if (vorbis) ...['-metadata:s:a:0', '$upper=$value'],
      ],
      if (ext == 'mp3') ...['-id3v2_version', '3'],
      '-c', 'copy',
      if (cover != null) ...[
        '-c:v', 'mjpeg',
        '-q:v', '3',
        '-vf', _scale,
      ],
      output,
    ];
  }

  /// FFmpeg argv turning a picked picture into a JPEG of at most 1200 px.
  static List<String> coverArguments(String input, String output) => [
        '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
        ..._localOnly, '-i', input,
        '-frames:v', '1',
        '-vf', _scale,
        '-c:v', 'mjpeg', '-q:v', '3',
        '-update', '1', '-f', 'image2',
        output,
      ];

  /// FFmpeg argv copying a file's first picture out as is (fails when it
  /// has none).
  static List<String> pictureArguments(String input, String output) => [
        '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
        ..._localOnly, '-i', input,
        '-map', '0:v:0',
        '-c', 'copy', '-frames:v', '1',
        '-update', '1', '-f', 'image2',
        output,
      ];

  /// Whether a file's tags already match the library.
  static bool sameTags(TrackTags file, Track t) =>
      file.title.trim() == t.title &&
      file.artist.trim() == t.artist &&
      file.album.trim() == t.album &&
      file.albumArtist.trim() == t.albumArtist &&
      file.genre.trim() == t.genre &&
      file.trackNo == t.trackNo &&
      file.discNo == t.discNo &&
      file.year == t.year;
}
