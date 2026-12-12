import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/cover_url.dart';
import 'fetcher.dart';
import 'process_runner.dart';

final _log = Logger('tagger');

/// Tags from the catalog, written into a downloaded file before import so
/// the library shows exactly what search showed (plan Task 5).
class SongTags {
  const SongTags({
    required this.title,
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.trackNo,
    this.year,
    this.coverUrl,
    this.fallbackCoverUrl,
  });

  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final int? trackNo;
  final int? year;
  final String? coverUrl;

  /// Tried when [coverUrl] is missing or could not be fetched (the
  /// video's own thumbnail).
  final String? fallbackCoverUrl;
}

class TagException implements Exception {
  TagException(this.message);
  final String message;
  @override
  String toString() => 'TagException: $message';
}

/// Writes [SongTags] with FFmpeg, stream copy only (no re-encoding).
///
/// Tags go through an FFmetadata file, never the command line, so long
/// values (an Opus cover is a base64 picture block) and odd characters are
/// safe. MP4/MP3 get the cover as an attached picture; Ogg/Opus/FLAC get a
/// `METADATA_BLOCK_PICTURE` comment.
class CatalogTagger {
  CatalogTagger(this.runner, this.ffmpeg, this.fetcher,
      {this.timeout = const Duration(minutes: 2)});

  final ProcessRunner runner;
  final Future<String> Function() ffmpeg;
  final Fetcher fetcher;
  final Duration timeout;

  static const _vorbisLike = {'opus', 'ogg', 'oga', 'flac'};
  static const _attachedPic = {'m4a', 'mp4', 'aac', 'mp3'};

  /// Returns the tagged file (in [jobDir], same extension as [audio]).
  Future<File> tag(File audio, SongTags tags, Directory jobDir) async {
    final ext = p.extension(audio.path).replaceFirst('.', '').toLowerCase();
    final cover = await _cover(tags, jobDir);
    final meta = File(p.join(jobDir.path, 'tags.ffmeta'));
    // Ogg/Opus/FLAC: FFmpeg writes Vorbis comment names as given, and some
    // readers only know the usual upper-case ones (TITLE, not title).
    final vorbis = _vorbisLike.contains(ext);
    String k(String generic, String upper) => vorbis ? upper : generic;
    await meta.writeAsString(ffmetadata({
      k('title', 'TITLE'): tags.title,
      if (tags.artist.isNotEmpty) k('artist', 'ARTIST'): tags.artist,
      if (tags.album.isNotEmpty) k('album', 'ALBUM'): tags.album,
      if (tags.albumArtist.isNotEmpty)
        k('album_artist', 'ALBUMARTIST'): tags.albumArtist,
      if (tags.trackNo != null) k('track', 'TRACKNUMBER'): '${tags.trackNo}',
      if (tags.year != null) k('date', 'DATE'): '${tags.year}',
      if (cover != null && _vorbisLike.contains(ext))
        'METADATA_BLOCK_PICTURE':
            base64.encode(flacPictureBlock(await cover.readAsBytes())),
    }));
    final out = File(p.join(jobDir.path, 'tagged.$ext'));
    final args = arguments(audio, meta, out,
        cover: cover != null && _attachedPic.contains(ext) ? cover : null);
    final r = await runner.run(await ffmpeg(), args, timeout: timeout);
    if (!r.ok || !await out.exists() || await out.length() == 0) {
      final why = r.stderr.trim().split('\n').last;
      throw TagException(r.timedOut ? 'ffmpeg timed out' : 'ffmpeg failed: $why');
    }
    return out;
  }

  /// The exact FFmpeg argv (tested).
  static List<String> arguments(File audio, File meta, File out,
      {File? cover}) {
    final ext = p.extension(out.path).replaceFirst('.', '').toLowerCase();
    // Inputs read local files only, never the network or other protocols.
    const local = ['-protocol_whitelist', 'file,pipe'];
    return [
      '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
      ...local, '-i', audio.path,
      '-f', 'ffmetadata', ...local, '-i', meta.path,
      if (cover != null) ...[...local, '-i', cover.path],
      '-map', '0:a',
      if (cover != null) ...['-map', '2:v', '-disposition:v:0', 'attached_pic'],
      '-map_metadata', '1',
      // Ogg keeps tags on the stream, not the file.
      if (_vorbisLike.contains(ext)) ...['-map_metadata:s:a:0', '1:g'],
      if (ext == 'mp3') ...['-id3v2_version', '3'],
      '-c', 'copy',
      out.path,
    ];
  }

  /// The catalog cover, else the fallback one, in [jobDir], or null.
  Future<File?> _cover(SongTags tags, Directory jobDir) async {
    for (final url in {tags.coverUrl, tags.fallbackCoverUrl}.nonNulls) {
      final f = await fetchHdCover(fetcher, url, jobDir);
      if (f == null) continue;
      if (videoThumbnailId(f.url) == null) return f.file;
      // A video frame (16:9): its centred square, as album covers are.
      return await cropToSquare(runner, await ffmpeg(), f.file, jobDir,
              timeout: timeout) ??
          f.file;
    }
    return null;
  }
}

/// A fetched cover and the link it came from.
typedef FetchedCover = ({File file, String url});

/// Fetches the best version of the catalog cover [url] into
/// `cover.jpg` in [jobDir]: the HD links of [hdCoverCandidates] first, then
/// [url] itself. Only https links to the catalog's image hosts (the URL may
/// have come from another device), and at most [kMaxCoverBytes]. Null when
/// none could be fetched: a missing cover is not worth failing a song for.
Future<FetchedCover?> fetchHdCover(
    Fetcher fetcher, String url, Directory jobDir) async {
  final f = File(p.join(jobDir.path, 'cover.jpg'));
  for (final candidate in hdCoverCandidates(url)) {
    if (!isAllowedCoverUrl(candidate)) continue;
    try {
      await fetcher.download(Uri.parse(candidate), f, maxBytes: kMaxCoverBytes);
      if (await f.exists() && await f.length() > 0) {
        return (file: f, url: candidate);
      }
    } on FetchException catch (e) {
      _log.info('no cover at $candidate: ${e.message}');
    }
  }
  if (await f.exists()) await f.delete();
  return null;
}

/// FFmpeg argv cropping a 16:9 video frame (or one letterboxed to 4:3, as
/// `hqdefault.jpg` is) to its centred square, as a JPEG.
List<String> cropSquareArguments(String input, String output) => [
      '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
      '-protocol_whitelist', 'file,pipe', '-i', input,
      '-frames:v', '1',
      '-vf', r'crop=w=min(iw*9/16\,ih):h=min(iw*9/16\,ih)',
      '-c:v', 'mjpeg', '-q:v', '2',
      '-update', '1', '-f', 'image2',
      output,
    ];

/// [cover] cropped to its centred square (`cover-square.jpg` in
/// [jobDir]), or null when FFmpeg could not.
Future<File?> cropToSquare(
    ProcessRunner runner, String ffmpeg, File cover, Directory jobDir,
    {Duration timeout = const Duration(minutes: 1)}) async {
  final out = File(p.join(jobDir.path, 'cover-square.jpg'));
  final r = await runner.run(ffmpeg, cropSquareArguments(cover.path, out.path),
      timeout: timeout);
  if (!r.ok || !await out.exists() || await out.length() == 0) {
    _log.info('cover crop failed: ${r.stderr.trim()}');
    return null;
  }
  return out;
}

/// An FFmetadata file: `;FFMETADATA1`, then `key=value` lines with `=`, `;`,
/// `#`, `\` and newlines escaped by a backslash. A carriage return becomes
/// a newline (ffmpeg would cut the line there) and other control characters
/// are dropped.
String ffmetadata(Map<String, String> tags) {
  String esc(String s) => s
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(RegExp(r'[\x00-\x08\x0b-\x1f\x7f]'), '')
      .replaceAllMapped(RegExp(r'[=;#\\\n]'), (m) => '\\${m[0]}');
  final b = StringBuffer(';FFMETADATA1\n');
  for (final MapEntry(:key, :value) in tags.entries) {
    b.writeln('${esc(key)}=${esc(value)}');
  }
  return b.toString();
}

/// A FLAC PICTURE block (front cover), as Vorbis comments carry it.
Uint8List flacPictureBlock(List<int> image) {
  final mime = utf8.encode(_mime(image));
  final b = BytesBuilder();
  void u32(int v) => b.add([(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255]);
  u32(3); // front cover
  u32(mime.length);
  b.add(mime);
  u32(0); // no description
  u32(0); // width, height, depth, colours: unknown
  u32(0);
  u32(0);
  u32(0);
  u32(image.length);
  b.add(image);
  return b.toBytes();
}

String _mime(List<int> b) =>
    b.length > 3 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47
        ? 'image/png'
        : b.length > 3 && b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46
            ? 'image/webp'
            : 'image/jpeg';
