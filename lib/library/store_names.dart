import '../data/db/database.dart';
import 'tag_reader.dart';

/// What a file SnyBy writes into the music folder is named after:
/// `<Album artist or Artist>\<Album>\<NN Title>.<ext>`.
class StoreName {
  const StoreName({
    required this.title,
    this.artist = '',
    this.albumArtist = '',
    this.album = '',
    this.trackNo,
    this.discNo,
  });

  factory StoreName.fromTrack(Track t) => StoreName(
      title: t.title,
      artist: t.artist,
      albumArtist: t.albumArtist,
      album: t.album,
      trackNo: t.trackNo,
      discNo: t.discNo);

  factory StoreName.fromTags(TrackTags t) => StoreName(
      title: t.title,
      artist: t.artist,
      albumArtist: t.albumArtist,
      album: t.album,
      trackNo: t.trackNo,
      discNo: t.discNo);

  final String title;
  final String artist;
  final String albumArtist;
  final String album;
  final int? trackNo;
  final int? discNo;

  /// Whole paths are kept under this many characters (Windows' classic
  /// limit is 260; the rest is room for " (2)" and temporary names).
  static const maxPath = 240;

  static const _maxArtist = 60;
  static const _maxAlbum = 60;
  static const _maxFile = 90;

  /// The three path segments (folder, folder, file name with [ext]) for a
  /// file under [root], each safe on Windows. [copy] > 1 adds " (copy)" to
  /// the file name.
  List<String> segments(String root, String ext, {int copy = 1}) {
    final who = albumArtist.trim().isNotEmpty ? albumArtist : artist;
    var a = sanitizeSegment(who, fallback: 'Unknown artist');
    var b = sanitizeSegment(album, fallback: 'Unknown album');
    var stem = sanitizeSegment(_stem(), fallback: 'Untitled');
    a = truncateSegment(a, _maxArtist);
    b = truncateSegment(b, _maxAlbum);
    stem = truncateSegment(stem, _maxFile);
    // root + \a\b\stem (99).ext
    final fixed = root.length + 3 + ' (99)'.length + 1 + ext.length;
    var budget = maxPath - 1 - fixed;
    if (budget < 3) budget = 3;
    while (a.length + b.length + stem.length > budget) {
      // Shorten the longest part first, never below a few characters.
      if (stem.length >= a.length && stem.length >= b.length && stem.length > 1) {
        stem = truncateSegment(stem, stem.length - 1);
      } else if (a.length >= b.length && a.length > 1) {
        a = truncateSegment(a, a.length - 1);
      } else if (b.length > 1) {
        b = truncateSegment(b, b.length - 1);
      } else {
        break;
      }
    }
    final name = copy > 1 ? '$stem ($copy)' : stem;
    return [a, b, '$name.${ext.toLowerCase()}'];
  }

  String _stem() {
    final t = title.trim();
    final n = trackNo;
    if (n == null || n <= 0) return t;
    final nn = n.toString().padLeft(2, '0');
    final d = discNo;
    return d != null && d > 1 ? '$d-$nn $t' : '$nn $t';
  }
}

const _reservedChars = r'<>:"/\|?*';

const _reservedNames = {
  'CON', 'PRN', 'AUX', 'NUL', //
  'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
};

/// [s] as one file or folder name that Windows accepts: reserved and
/// control characters become "_", leading/trailing spaces and trailing dots
/// go, device names (CON, NUL, COM1…) get a "_" in front. Empty (or only
/// dots): [fallback].
String sanitizeSegment(String s, {required String fallback}) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r < 0x20 || r == 0x7f || _reservedChars.contains(String.fromCharCode(r))) {
      b.write('_');
    } else {
      b.writeCharCode(r);
    }
  }
  var out = _trimEnd(b.toString().trim());
  if (out.isEmpty) return fallback;
  final base = out.split('.').first.trimRight().toUpperCase();
  if (_reservedNames.contains(base)) out = '_$out';
  return out;
}

/// [s] cut to at most [max] UTF-16 units, without splitting a surrogate
/// pair, then trimmed again (a cut may leave a trailing dot or space).
String truncateSegment(String s, int max) {
  if (s.length <= max) return s;
  var end = max;
  if (end > 0) {
    final last = s.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--; // high surrogate
  }
  final out = _trimEnd(s.substring(0, end));
  return out.isEmpty ? '_' : out;
}

String _trimEnd(String s) {
  var end = s.length;
  while (end > 0 && (s[end - 1] == ' ' || s[end - 1] == '.')) {
    end--;
  }
  return s.substring(0, end);
}
