import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/library/song_matcher.dart';

const _track = SongFacts(
  title: 'Here Comes the Sun',
  artist: 'The Beatles',
  album: 'Abbey Road',
  albumArtist: 'The Beatles',
  trackNo: 7,
  durationMs: 185000,
);

DeviceSong _song(
  String id, {
  String title = 'Here Comes the Sun',
  String artist = 'The Beatles',
  String album = 'Abbey Road',
  String albumArtist = '',
  int? trackNo = 7,
  int durationMs = 185400,
}) =>
    DeviceSong(
      persistentId: id,
      title: title,
      artist: artist,
      album: album,
      albumArtist: albumArtist,
      trackNo: trackNo,
      durationMs: durationMs,
    );

void main() {
  group('normalizeSongText', () {
    test('case, accents, punctuation and spaces', () {
      expect(normalizeSongText('  Beyoncé '), 'beyonce');
      expect(normalizeSongText('SIGUR RÓS'), 'sigur ros');
      expect(normalizeSongText('Motörhead'), 'motorhead');
      expect(normalizeSongText("Don't Stop Me Now"), 'dont stop me now');
      expect(normalizeSongText('Don’t Stop Me Now'), 'dont stop me now');
      expect(normalizeSongText('AC/DC'), 'ac dc');
      expect(normalizeSongText('Hello,   World!'), 'hello world');
      expect(normalizeSongText('Simon & Garfunkel'), 'simon and garfunkel');
      expect(normalizeSongText('Œuvre straße'), 'oeuvre strasse');
      expect(normalizeSongText('坂本龍一'), '坂本龍一');
    });

    test('release qualifiers go away', () {
      for (final s in [
        'Here Comes the Sun (Remastered 2009)',
        'Here Comes the Sun - Remastered 2009',
        'Here Comes the Sun - 2009 Remaster',
        'Here Comes the Sun [2019 Remaster]',
        'Here Comes the Sun (Digitally Remastered)',
        'Here Comes the Sun (Remastered Version)',
        'Here Comes the Sun [Explicit]',
        'Here Comes the Sun (Clean)',
        'Here Comes the Sun (feat. Someone)',
        'Here Comes the Sun [ft. Someone Else]',
        'Here Comes the Sun feat. Someone',
        'Here Comes the Sun featuring Someone',
      ]) {
        expect(normalizeSongText(s), 'here comes the sun', reason: s);
      }
      expect(normalizeSongText('Drake feat. Rihanna'), 'drake');
    });

    test('another recording stays another song', () {
      expect(normalizeSongText('Here Comes the Sun (Live)'),
          'here comes the sun live');
      expect(normalizeSongText('Here Comes the Sun - Live at Wembley'),
          'here comes the sun live at wembley');
      expect(normalizeSongText('Here Comes the Sun (Acoustic Version)'),
          'here comes the sun acoustic version');
      expect(normalizeSongText('Here Comes the Sun (Remix)'),
          'here comes the sun remix');
      expect(normalizeSongText('Up - Down'), 'up down');
    });
  });

  group('sameSong', () {
    test('the same song with small differences', () {
      expect(sameSong(_track, _song('1')), isTrue);
      expect(
          sameSong(
              _track,
              _song('1',
                  title: 'HERE COMES THE SUN - 2019 Remaster',
                  album: 'Abbey Road (Remastered)')),
          isTrue);
      // The artist matches the album artist.
      expect(
          sameSong(
              _track,
              _song('1',
                  artist: 'George Harrison', albumArtist: 'The Beatles')),
          isTrue);
      // No track number on one side.
      expect(sameSong(_track, _song('1', trackNo: null)), isTrue);
      expect(sameSong(_track, _song('1', trackNo: 0)), isTrue);
      expect(sameSong(_track, _song('1', durationMs: 186000)), isTrue);
      expect(sameSong(_track, _song('1', durationMs: 184000)), isTrue);
    });

    test('near misses are other songs', () {
      expect(sameSong(_track, _song('1', title: 'Here Comes the Sun (Live)')),
          isFalse);
      expect(
          sameSong(_track,
              _song('1', title: 'Here Comes the Sun - Live at Wembley')),
          isFalse);
      expect(sameSong(_track, _song('1', album: 'Abbey Road (Live)')),
          isFalse);
      expect(sameSong(_track, _song('1', album: '1')), isFalse);
      expect(sameSong(_track, _song('1', artist: 'Nina Simone')), isFalse);
      expect(sameSong(_track, _song('1', durationMs: 186100)), isFalse);
      expect(sameSong(_track, _song('1', durationMs: 183900)), isFalse);
      expect(sameSong(_track, _song('1', trackNo: 8)), isFalse);
    });

    test('an unknown length or title never matches', () {
      expect(sameSong(_track, _song('1', durationMs: 0)), isFalse);
      const noLength = SongFacts(
          title: 'Here Comes the Sun',
          artist: 'The Beatles',
          album: 'Abbey Road');
      expect(sameSong(noLength, _song('1')), isFalse);
      const noTitle = SongFacts(
          title: ' ', artist: 'x', album: 'y', durationMs: 1000);
      expect(sameSong(noTitle, _song('1', title: ' ', durationMs: 1000)),
          isFalse);
    });

    test('no artist on either side never matches', () {
      final s = _song('1', artist: '', albumArtist: '');
      expect(sameSong(_track, s), isFalse);
      const anon = SongFacts(
          title: 'Here Comes the Sun',
          album: 'Abbey Road',
          trackNo: 7,
          durationMs: 185000);
      expect(sameSong(anon, s), isFalse);
    });
  });

  group('SongIndex', () {
    test('finds the one song', () {
      final index = SongIndex([
        _song('1'),
        _song('2', title: 'Something', durationMs: 182000, trackNo: 2),
        _song('3', title: 'Here Comes the Sun (Live)'),
      ]);
      expect(index.length, 3);
      expect(index.find(_track)?.persistentId, '1');
      expect(index.byId('2')?.title, 'Something');
      expect(index.byId('9'), isNull);
    });

    test('takes none when several match (ambiguous)', () {
      final index = SongIndex([_song('1'), _song('2', durationMs: 184800)]);
      expect(index.find(_track), isNull);
    });

    test('a near miss beside the song does not make it ambiguous', () {
      final index = SongIndex([
        _song('1'),
        _song('2', durationMs: 240000), // same title, another length
        _song('3', trackNo: 12),
      ]);
      expect(index.find(_track)?.persistentId, '1');
    });

    test('none when nothing matches', () {
      expect(SongIndex([_song('1', title: 'Something')]).find(_track),
          isNull);
      expect(SongIndex(const []).find(_track), isNull);
    });

    test('thousands of songs are indexed quickly', () {
      final songs = [
        for (var i = 0; i < 20000; i++)
          _song('$i',
              title: 'Song $i', album: 'Album ${i ~/ 10}', trackNo: i % 10 + 1),
      ];
      final sw = Stopwatch()..start();
      final index = SongIndex(songs);
      var found = 0;
      for (var i = 0; i < 20000; i += 7) {
        final s = songs[i];
        if (index.find(SongFacts(
                title: s.title,
                artist: s.artist,
                album: s.album,
                trackNo: s.trackNo,
                durationMs: s.durationMs)) !=
            null) {
          found++;
        }
      }
      expect(found, (20000 + 6) ~/ 7);
      expect(sw.elapsed, lessThan(const Duration(seconds: 10)));
    });
  });

  test('DeviceSong.fromMap reads the channel map', () {
    final s = DeviceSong.fromMap(<Object?, Object?>{
      'persistentID': '1234567890123',
      'title': 'T',
      'artist': 'A',
      'albumTitle': 'B',
      'albumArtist': 'C',
      'trackNumber': 3,
      'playbackDuration': 201234,
    })!;
    expect(s.persistentId, '1234567890123');
    expect((s.title, s.artist, s.album, s.albumArtist), ('T', 'A', 'B', 'C'));
    expect(s.trackNo, 3);
    expect(s.durationMs, 201234);
    expect(DeviceSong.fromMap({'title': 'no id'}), isNull);
    expect(DeviceSong.fromMap('nope'), isNull);
  });
}
