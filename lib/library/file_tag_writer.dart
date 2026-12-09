import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import '../download/process_runner.dart';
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
      {required this.done, required this.total, required this.written, required this.failed});
  final int done;
  final int total;
  final int written;
  final int failed;
}

/// Writes the library's tags into the music files on the PC (M4 Task 5, A1,
/// D4, D6), with FFmpeg and stream copy only.
///
/// Rewriting a file changes its hash: a store file goes through
/// [Importer.replaceFile], which keeps the track's id, playlists and counts
/// (`originalHash`). A file in the user's folders is replaced in place
/// (`.part` + rename) and its `local_files` row updated at once, so a
/// rescan doesn't import it as a new song.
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

  /// Formats that take a cover as an attached picture (D7). Ogg and Opus
  /// keep theirs in a tag too long for a command line: not yet.
  static const coverFormats = {'mp3', 'm4a', 'mp4', 'aac', 'flac'};

  /// Writes [trackId]'s library tags into its file, when they differ, and
  /// [cover] (JPEG or PNG) when given.
  Future<FileTagResult> writeTrack(String trackId, {File? cover}) async {
    final t = await repo.trackById(trackId);
    if (t == null || t.deleted) return const FileTagResult(FileTagOutcome.noFile);
    final files = await (db.select(db.localFiles)
          ..where((f) =>
              f.contentHash.equals(t.contentHash) &
              f.missing.equals(false) &
              f.excluded.equals(false)))
        .get();
    final stored = files.where((f) => f.source == 'store').firstOrNull;
    final folder = files.where((f) => f.source == 'external').firstOrNull;
    final file = stored ?? folder;
    if (file == null) return const FileTagResult(FileTagOutcome.noFile);
    if (stored == null && !await writeFolderFiles()) {
      return const FileTagResult(FileTagOutcome.skippedFolder);
    }
    final path = stored != null ? store.resolveRelative(stored.path) : file.path;
    if (!File(path).existsSync()) return const FileTagResult(FileTagOutcome.noFile);
    if (cover != null && !coverFormats.contains(t.fileExt.toLowerCase())) {
      return FileTagResult(FileTagOutcome.failed,
          'covers cannot be written into .${t.fileExt} files yet');
    }

    if (cover == null) {
      try {
        if (sameTags(await importer.tags.read(path), t)) {
          return const FileTagResult(FileTagOutcome.same);
        }
      } on Object catch (e) {
        _log.info('could not read tags of $path: $e');
      }
    }

    final job = Directory(p.join(jobsRoot.path, 'tags-${newId()}'));
    await job.create(recursive: true);
    try {
      final out = File(p.join(job.path, 'tagged.${t.fileExt}'));
      final r = await runner.run(
          await ffmpeg(), arguments(path, out.path, t, cover: cover?.path),
          timeout: timeout);
      if (!r.ok || !out.existsSync() || out.lengthSync() == 0) {
        final why = r.timedOut
            ? 'FFmpeg took too long'
            : r.stderr.trim().split('\n').last.trim();
        return FileTagResult(
            FileTagOutcome.failed, why.isEmpty ? 'FFmpeg failed' : why);
      }
      if (stored != null) {
        await importer.replaceFile(t.id, out.path);
      } else {
        await _replaceInFolder(t, file, out);
      }
      return const FileTagResult(FileTagOutcome.written);
    } on Object catch (e, st) {
      _log.warning('writing tags of ${t.id} failed', e, st);
      return FileTagResult(FileTagOutcome.failed, '$e');
    } finally {
      try {
        await job.delete(recursive: true);
      } on FileSystemException catch (_) {}
    }
  }

  /// "Write library tags into files" (D6): every song whose file differs.
  /// Running it again picks up where it stopped (written files are "same").
  Stream<FileTagProgress> writeAll() async* {
    final ids = await (db.selectOnly(db.tracks)
          ..addColumns([db.tracks.id])
          ..where(db.tracks.deleted.equals(false)))
        .map((r) => r.read(db.tracks.id)!)
        .get();
    var done = 0, written = 0, failed = 0;
    yield FileTagProgress(done: 0, total: ids.length, written: 0, failed: 0);
    for (final id in ids) {
      final r = await writeTrack(id);
      done++;
      if (r.outcome == FileTagOutcome.written) written++;
      if (r.outcome == FileTagOutcome.failed) failed++;
      yield FileTagProgress(
          done: done, total: ids.length, written: written, failed: failed);
    }
  }

  Future<void> _replaceInFolder(Track t, LocalFile row, File tagged) async {
    final hash = await importer.hasher(tagged.path);
    if (await repo.findLiveTrackByHash(hash) != null) {
      throw StateError('this file is already in the library');
    }
    final part = File('${row.path}.part');
    await tagged.copy(part.path);
    await part.rename(row.path);
    final stat = await File(row.path).stat();
    await db.transaction(() async {
      await (db.update(db.localFiles)..where((f) => f.path.equals(row.path)))
          .write(LocalFilesCompanion(
        contentHash: Value(hash),
        size: Value(stat.size),
        mtime: Value(stat.modified.millisecondsSinceEpoch),
      ));
      await repo.replaceTrackFile(t.id,
          contentHash: hash, fileExt: t.fileExt, fileSize: stat.size);
    });
  }

  static const _vorbisLike = {'opus', 'ogg', 'oga', 'flac'};

  /// The exact FFmpeg argv (tested). Everything in the file is kept (other
  /// tags, cover, streams); the library's fields are set, and an empty one
  /// removes the tag. Values go as argv entries, never through a shell.
  ///
  /// With [cover], the file's pictures are replaced by it, as a JPEG at
  /// most 1200 px on its longer side (D7).
  static List<String> arguments(String input, String output, Track t,
      {String? cover}) {
    final ext = p.extension(output).replaceFirst('.', '').toLowerCase();
    final vorbis = _vorbisLike.contains(ext);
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
      '-i', input,
      if (cover != null) ...[
        '-i', cover,
        '-map', '0:a',
        '-map', '1:v:0',
        '-disposition:v:0', 'attached_pic',
        '-metadata:s:v:0', 'comment=Cover (front)',
      ] else ...['-map', '0'],
      '-map_metadata', '0',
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
        '-vf',
        "scale='min(1200,iw)':'min(1200,ih)':force_original_aspect_ratio=decrease",
      ],
      output,
    ];
  }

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
