import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/catalog/video_titles.dart';
import 'package:snyby/catalog/ytmusic.dart';

void main() {
  group('one video title', () {
    void expectClean(String title, String clean,
        {String? artist, String? album}) {
      final c = cleanVideoTitle(title);
      expect(c.title, clean, reason: title);
      expect(c.artist, artist, reason: title);
      expect(c.album, album, reason: title);
    }

    test('"X OST: Title" gives the album', () {
      expectClean('SubaHibi OST: Yoru no Himawari', 'Yoru no Himawari',
          album: 'SubaHibi OST');
      expectClean('Persona 5 OST - Last Surprise', 'Last Surprise',
          album: 'Persona 5 OST');
      expectClean(
          'Persona 5 Original Soundtrack: Wake Up, Get Up, Get Out There',
          'Wake Up, Get Up, Get Out There',
          album: 'Persona 5 Original Soundtrack');
    });

    test('a track number and a "[Group]" tag are taken off', () {
      expectClean('Subarashiki Hibi OST - 40 - beautiful everyday',
          'beautiful everyday',
          album: 'Subarashiki Hibi OST');
      expectClean('[Visual Novel OSTs] Subarashiki Hibi OST - Yoru no Himawari',
          'Yoru no Himawari',
          album: 'Subarashiki Hibi OST');
      expectClean('Persona 5 O.S.T. - 12 - Beneath the Mask', 'Beneath the Mask',
          album: 'Persona 5 O.S.T.');
    });

    test('"X - Title" gives the artist', () {
      expectClean('Subarashiki Hibi - Tractatus Logico-philosophicus',
          'Tractatus Logico-philosophicus',
          artist: 'Subarashiki Hibi');
      expectClean('Daft Punk - Get Lucky', 'Get Lucky', artist: 'Daft Punk');
    });

    test('unclear titles are kept whole', () {
      for (final t in [
        'Subarashiki Hibi - Full OST',
        'Get Lucky',
        'OST - Title',
        'A - B - C',
        'Yoru No Himawari   Subarashiki Hibi  By: Szak',
        '[KeroQ] Subarashiki Hibi OST',
        'Tractatus Logico-philosophicus',
      ]) {
        expectClean(t, t);
      }
    });

    test('album names', () {
      expect(albumFromPrefix('SubaHibi OST: '), 'SubaHibi OST');
      expect(albumFromPrefix('[KeroQ] Subarashiki Hibi OST -'),
          'Subarashiki Hibi OST');
      expect(albumFromPrefix('Game OST OST'), 'Game OST');
      expect(albumFromPrefix('[Only a tag]'), '[Only a tag]');
    });
  });

  group('a prefix most titles share', () {
    test('"SubaHibi OST: " on most, without the colon on some', () {
      final p = commonTitlePrefix([
        'SubaHibi OST: Yoru no Himawari',
        'SubaHibi OST: Oto ni Dekiru Koto',
        'SubaHibi OST Minareta Fuukei',
        'SubaHibi OST: Kaikoku',
        '[English Subbed] Subarashiki Hibi ED - Cursed Life/Blessed Life',
      ])!;
      expect(p.name, 'SubaHibi OST');
      expect(p.isAlbum, isTrue);
      expect(p.titles, [
        'Yoru no Himawari',
        'Oto ni Dekiru Koto',
        'Minareta Fuukei',
        'Kaikoku',
        null,
      ]);
    });

    test('"Game OST - 12 - " with numbers that differ', () {
      final p = commonTitlePrefix([
        'Subarashiki Hibi OST - 1 - Yoru no Himawari',
        'Subarashiki Hibi OST - 2 - Oto ni Dekiru Koto',
        'Subarashiki Hibi OST - 12 - updowncity',
        'Subarashiki Hibi - Full OST',
      ])!;
      expect(p.name, 'Subarashiki Hibi OST');
      expect(p.titles,
          ['Yoru no Himawari', 'Oto ni Dekiru Koto', 'updowncity', null]);
    });

    test('"[Group] Name OST - " names the album without the group', () {
      final p = commonTitlePrefix([
        '[KeroQ] Subarashiki Hibi OST - Yoru no Himawari',
        '[KeroQ] Subarashiki Hibi OST - Kaikoku',
      ])!;
      expect(p.name, 'Subarashiki Hibi OST');
      expect(p.titles, ['Yoru no Himawari', 'Kaikoku']);
    });

    test('"Artist - " is an artist, not an album', () {
      final p = commonTitlePrefix([
        'Daft Punk - One More Time',
        'Daft Punk - Aerodynamic',
        'Justice - Genesis',
      ])!;
      expect(p.name, 'Daft Punk');
      expect(p.isAlbum, isFalse);
      expect(p.titles, ['One More Time', 'Aerodynamic', null]);
    });

    test('none: too few share it, or no separator says where it ends', () {
      expect(commonTitlePrefix(['SubaHibi OST: Kaikoku']), isNull);
      expect(commonTitlePrefix(['Get Lucky', 'Instant Crush']), isNull);
      expect(
          commonTitlePrefix([
            'Persona 5 Last Surprise',
            'Persona 5 Beneath the Mask',
            'Persona 5 Life Will Change',
          ]),
          isNull);
      expect(
          commonTitlePrefix([
            'Game OST: A',
            'Other Game OST: B',
            'Third OST: C',
          ]),
          isNull);
    });
  });

  group('songs from videos', () {
    CatalogSong video(String title,
            {String channel = 'Some Channel', AlbumRef? album}) =>
        CatalogSong(
            videoId: 'aaaaaaaaaaa',
            title: title,
            artists: [ArtistRef(channel)],
            album: album,
            durationMs: 1000);

    test('one video: cleaned title, album; the channel stays the artist', () {
      final s = cleanVideoSong(video('SubaHibi OST: Kaikoku'));
      expect(s.title, 'Kaikoku');
      expect(s.album?.title, 'SubaHibi OST');
      expect(s.artist, 'Some Channel');
      expect(s.videoId, 'aaaaaaaaaaa');
      expect(s.durationMs, 1000);
    });

    test('a catalog song (with an album) is kept as it is', () {
      final s = cleanVideoSong(
          video('Daft Punk - Get Lucky', album: const AlbumRef('RAM', 'MPREb_x')));
      expect(s.title, 'Daft Punk - Get Lucky');
      expect(s.artist, 'Some Channel');
    });

    test('a playlist: the shared prefix becomes the album', () {
      final songs = cleanVideoSongs([
        video('SubaHibi OST: Yoru no Himawari'),
        video('SubaHibi OST: Kaikoku'),
        video('Get Lucky', album: const AlbumRef('RAM', 'MPREb_x')),
        video('Other - Cursed Life'),
      ]);
      expect(songs.map((s) => s.title),
          ['Yoru no Himawari', 'Kaikoku', 'Get Lucky', 'Cursed Life']);
      expect(songs.map((s) => s.album?.title),
          ['SubaHibi OST', 'SubaHibi OST', 'RAM', null]);
      expect(songs.map((s) => s.artist),
          ['Some Channel', 'Some Channel', 'Some Channel', 'Other']);
    });
  });
}
