import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart' as amr;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('tags');

class TrackTags {
  const TrackTags({
    required this.title,
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.trackNo,
    this.discNo,
    this.year,
    this.genre = '',
    this.durationMs = 0,
    this.readable = true,
  });

  /// False for the file-name fallback of a file whose tags could not be
  /// read: its fields say nothing about the file's tags.
  final bool readable;

  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final String genre;
  final int durationMs;
}

abstract class TagReader {
  /// Never throws: unreadable files yield a filename-based fallback.
  Future<TrackTags> read(String path);

  /// Embedded cover art bytes, or null.
  Future<Uint8List?> readCover(String path);
}

class MetadataTagReader implements TagReader {
  @override
  Future<TrackTags> read(String path) async {
    final fallback =
        TrackTags(title: p.basenameWithoutExtension(path), readable: false);
    try {
      final m = amr.readMetadata(File(path));
      String s(String? v) => v?.trim() ?? '';
      final title = s(m.title);
      return TrackTags(
        title: title.isEmpty ? fallback.title : title,
        artist: s(m.artist),
        album: s(m.album),
        albumArtist: s(m.albumArtist),
        trackNo: m.trackNumber,
        discNo: m.discNumber,
        year: m.year?.year,
        genre: m.genres.isEmpty ? '' : m.genres.first.trim(),
        durationMs: m.duration?.inMilliseconds ?? 0,
      );
    } catch (e) {
      _log.fine('tag read failed for $path: $e');
      return fallback;
    }
  }

  @override
  Future<Uint8List?> readCover(String path) async {
    try {
      final m = amr.readMetadata(File(path), getImage: true);
      return m.pictures.isEmpty ? null : m.pictures.first.bytes;
    } catch (_) {
      return null;
    }
  }
}
