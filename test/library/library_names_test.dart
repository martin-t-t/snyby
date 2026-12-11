import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/library/library_names.dart';

void main() {
  group('safeName', () {
    test('takes out the characters Windows forbids', () {
      expect(safeName('AC/DC'), 'AC DC');
      expect(safeName(r'What?: A "Song" <live> | *edit* \ x'),
          'What A Song live edit x');
      expect(safeName('tab\there\nnew'), 'tab here new');
    });

    test('no trailing dot or space, no leading space', () {
      expect(safeName('  Hello...  '), 'Hello');
      expect(safeName('Mr. E.'), 'Mr. E');
    });

    test('device names get another name', () {
      expect(safeName('CON'), 'CON_');
      expect(safeName('nul.txt'), 'nul.txt_');
      expect(safeName('com1'), 'com1_');
      expect(safeName('Console'), 'Console');
    });

    test('empty or only forbidden characters: the fallback', () {
      expect(safeName(''), 'Unknown');
      expect(safeName('???', fallback: 'Untitled'), 'Untitled');
      expect(safeName(' . '), 'Unknown');
    });

    test('long names are cut, without a trailing space', () {
      final long = '${'a' * 59} bcd';
      expect(safeName(long), 'a' * 59);
      expect(safeName('é' * 100).runes.length, kMaxNameLength);
    });
  });

  group('readableRelativePath', () {
    test('Artist/Album/01 Title.ext', () {
      expect(
          readableRelativePath(
              const LibraryName(
                  title: 'Yokoku', artist: 'Ado', album: 'Kyougen', trackNo: 1),
              'MP3'),
          'Ado/Kyougen/01 Yokoku.mp3');
    });

    test('the album artist names the folder', () {
      expect(
          readableRelativePath(
              const LibraryName(
                  title: 'Song',
                  artist: 'Guest feat. Someone',
                  albumArtist: 'Various Artists',
                  album: 'Hits',
                  trackNo: 12),
              'flac'),
          'Various Artists/Hits/12 Song.flac');
    });

    test('a second disc prefixes the number', () {
      expect(
          readableRelativePath(
              const LibraryName(
                  title: 'X', artist: 'A', album: 'B', trackNo: 3, discNo: 2),
              'opus'),
          'A/B/2-03 X.opus');
    });

    test('no album: in the artist folder; neither: at the top', () {
      expect(
          readableRelativePath(
              const LibraryName(title: 'Single', artist: 'Ado'), 'm4a'),
          'Ado/Single.m4a');
      expect(
          readableRelativePath(
              const LibraryName(title: 'Single', trackNo: 1), 'm4a'),
          '01 Single.m4a');
    });

    test('names are made safe', () {
      expect(
          readableRelativePath(
              const LibraryName(
                  title: 'Why?', artist: 'AC/DC', album: 'Live: 1991'),
              'mp3'),
          'AC DC/Live 1991/Why.mp3');
      expect(
          readableRelativePath(
              const LibraryName(title: '', artist: 'A', album: 'B'), 'mp3'),
          'A/B/Untitled.mp3');
    });

    test('an artist named like a SnyBy folder gets its own', () {
      expect(
          readableRelativePath(
              const LibraryName(title: 'T', artist: 'Objects'), 'mp3'),
          'Objects _/T.mp3');
    });
  });

  test('numberedVariant', () {
    expect(numberedVariant('A/B/01 T.mp3', 2), 'A/B/01 T (2).mp3');
    expect(numberedVariant('T.flac', 3), 'T (3).flac');
  });
}
