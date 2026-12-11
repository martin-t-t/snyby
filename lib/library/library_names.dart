import 'package:path/path.dart' as p;

import '../data/db/database.dart';
import 'tag_reader.dart';

/// What a song's file is named after in the library folder (Windows).
class LibraryName {
  const LibraryName({
    required this.title,
    this.artist = '',
    this.albumArtist = '',
    this.album = '',
    this.trackNo,
    this.discNo,
  });

  factory LibraryName.fromTrack(Track t) => LibraryName(
        title: t.title,
        artist: t.artist,
        albumArtist: t.albumArtist,
        album: t.album,
        trackNo: t.trackNo,
        discNo: t.discNo,
      );

  factory LibraryName.fromTags(TrackTags t) => LibraryName(
        title: t.title,
        artist: t.artist,
        albumArtist: t.albumArtist,
        album: t.album,
        trackNo: t.trackNo,
        discNo: t.discNo,
      );

  final String title;
  final String artist;
  final String albumArtist;
  final String album;
  final int? trackNo;
  final int? discNo;
}

/// Longest folder or file name SnyBy writes (before the extension), so
/// `Artist\Album\01 Title.ext` stays well under Windows' 260 characters.
const kMaxNameLength = 60;

const _reservedDevices = {
  'con', 'prn', 'aux', 'nul',
  'com1', 'com2', 'com3', 'com4', 'com5', 'com6', 'com7', 'com8', 'com9',
  'lpt1', 'lpt2', 'lpt3', 'lpt4', 'lpt5', 'lpt6', 'lpt7', 'lpt8', 'lpt9',
};

/// Folders of the library root that SnyBy uses itself: an artist with one of
/// these names gets another folder.
const _reservedTopLevel = {'objects', 'anime', 'inbox'};

final _forbidden = RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]');
final _spaces = RegExp(r'\s+');
final _trailing = RegExp(r'[ .]+$');

/// [s] as one Windows file or folder name: the characters Windows forbids
/// are taken out, spaces collapsed, no trailing dot or space, no device name
/// (CON, NUL, COM1…), at most [maxLength] characters. [fallback] when
/// nothing is left.
String safeName(String s,
    {String fallback = 'Unknown', int maxLength = kMaxNameLength}) {
  var out = s.replaceAll(_forbidden, ' ').replaceAll(_spaces, ' ').trim();
  out = out.replaceFirst(_trailing, '');
  final runes = out.runes.toList();
  if (runes.length > maxLength) {
    out = String.fromCharCodes(runes.take(maxLength))
        .trimRight()
        .replaceFirst(_trailing, '');
  }
  if (out.isEmpty) out = fallback;
  final stem = out.split('.').first.trim().toLowerCase();
  if (_reservedDevices.contains(stem)) out = '${out}_';
  return out;
}

/// The readable place of a song in the library folder, relative, with `/`:
/// `Artist/Album/01 Title.ext`, `Artist/Title.ext` without an album, or
/// `Title.ext` with neither artist nor album. A disc after the first
/// prefixes the number (`2-01 Title.ext`).
String readableRelativePath(LibraryName n, String ext) {
  final e = ext.toLowerCase();
  final who = n.albumArtist.trim().isNotEmpty ? n.albumArtist : n.artist;
  final hasArtist = who.trim().isNotEmpty;
  final hasAlbum = n.album.trim().isNotEmpty;
  final track = n.trackNo;
  final disc = n.discNo;
  final number = track == null || track <= 0
      ? ''
      : '${disc != null && disc > 1 ? '$disc-' : ''}'
          '${track.toString().padLeft(2, '0')} ';
  final file = '${safeName('$number${n.title}', fallback: 'Untitled')}.$e';
  if (!hasArtist && !hasAlbum) return file;
  var artistDir = safeName(who, fallback: 'Unknown artist');
  if (_reservedTopLevel.contains(artistDir.toLowerCase())) {
    artistDir = '$artistDir _';
  }
  return hasAlbum
      ? p.posix.join(artistDir, safeName(n.album), file)
      : p.posix.join(artistDir, file);
}

/// [relative] with ` (n)` before its extension: the name for the [n]th song
/// that wants the same place (n ≥ 2).
String numberedVariant(String relative, int n) {
  final ext = p.posix.extension(relative);
  final stem = relative.substring(0, relative.length - ext.length);
  return '$stem ($n)$ext';
}
