import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/import/sources.dart';

import '../download/fake_runner.dart';

String fixture(String name) =>
    File('test/fixtures/import/$name').readAsStringSync();

/// Serves fixtures by URL; anything else is a 404.
class FakeFetcher implements Fetcher {
  FakeFetcher(this.pages);
  final Map<String, String> pages;
  final asked = <String>[];

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async {
    asked.add('$uri');
    final page = pages['$uri'];
    if (page == null) throw FetchException('${uri.host} answered 404');
    return page;
  }

  @override
  Future<String> download(Uri uri, File into,
          {void Function(int received, int? total)? onProgress, int? maxBytes}) =>
      throw UnimplementedError();
}

void main() {
  group('links', () {
    test('every supported site', () {
      final links = parseImportLinks('''
https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc
https://open.spotify.com/intl-fr/album/4m2880jivSbbyEGAKfITCa
spotify:track:0DiWol3AO6WpXZgp0goxAV
https://www.deezer.com/fr/playlist/908622995
deezer.com/album/6575789
https://music.youtube.com/playlist?list=PLSdoVPM5WnneERBKycA1lhN_vPM6IGiAg
https://music.youtube.com/browse/MPREb_abcdefghijk
https://daftpunk.bandcamp.com/album/random-access-memories
https://soundcloud.com/someone/sets/my-mix
''');
      expect(links.map((l) => '${l.site.name}:${l.kind.name}:${l.id}'), [
        'spotify:playlist:37i9dQZF1DXcBWIGoYBM5M',
        'spotify:album:4m2880jivSbbyEGAKfITCa',
        'spotify:track:0DiWol3AO6WpXZgp0goxAV',
        'deezer:playlist:908622995',
        'deezer:album:6575789',
        'youtubeMusic:playlist:PLSdoVPM5WnneERBKycA1lhN_vPM6IGiAg',
        'youtubeMusic:album:MPREb_abcdefghijk',
        'bandcamp:album:https://daftpunk.bandcamp.com/album/random-access-memories',
        'soundcloud:playlist:https://soundcloud.com/someone/sets/my-mix',
      ]);
    });

    test('a pasted Spotify selection: one song per line, no duplicates', () {
      final links = parseImportLinks(
          'https://open.spotify.com/track/0DiWol3AO6WpXZgp0goxAV\r\n'
          'https://open.spotify.com/track/2cGxRwrMyEAp8dEbuZaVv6\r\n'
          'https://open.spotify.com/track/0DiWol3AO6WpXZgp0goxAV\r\n');
      expect(links, hasLength(2));
      expect(links.every((l) => l.kind == LinkKind.track), isTrue);
    });

    test('words are not links', () {
      expect(parseImportLinks('daft punk get lucky'), isEmpty);
    });
  });

  group('Spotify', () {
    test('playlist embed page', () {
      final l = parseSpotifyEmbed(fixture('spotify_embed_playlist.html'));
      expect(l.kind, LinkKind.playlist);
      expect(l.name, "Today’s Top Hits");
      expect(l.tracks, hasLength(3));
      expect(l.tracks.first.title, 'DtMF');
      expect(l.tracks.first.artist, 'Bad Bunny');
      expect(l.tracks.first.durationMs, 237117);
      expect(l.warning, isNull); // fewer than 100
    });

    test('album embed page: the album name fills each song', () {
      final l = parseSpotifyEmbed(fixture('spotify_embed_album.html'));
      expect(l.kind, LinkKind.album);
      expect(l.name, 'Random Access Memories');
      expect(l.tracks.first.title, 'Give Life Back to Music');
      expect(l.tracks.first.artist, 'Daft Punk');
      expect(l.tracks.first.album, 'Random Access Memories');
    });

    test('a song page', () {
      final t = parseSpotifyTrackPage(fixture('spotify_track_page.html'));
      expect(t.title, 'One More Time');
      expect(t.artist, 'Daft Punk');
      expect(t.album, 'Discovery');
      expect(t.durationMs, 320000);
    });

    test('a changed page is reported, not crashed on', () {
      expect(() => parseSpotifyEmbed('<html></html>'),
          throwsA(isA<ImportException>()));
      expect(() => parseSpotifyTrackPage('<html></html>'),
          throwsA(isA<ImportException>()));
    });

    test('100 songs: the embed limit is explained', () {
      final tracks = List.generate(100,
          (i) => {'title': 'Song $i', 'subtitle': 'A', 'duration': 1000});
      final big = '<script id="__NEXT_DATA__" type="application/json">'
          '${jsonEncode({
            'props': {
              'pageProps': {
                'state': {
                  'data': {
                    'entity': {'type': 'playlist', 'name': 'Big', 'trackList': tracks}
                  }
                }
              }
            }
          })}</script>';
      final l = parseSpotifyEmbed(big);
      expect(l.tracks, hasLength(100));
      expect(l.warning, contains('Ctrl+A'));
    });

    test('pasted song links are read one by one', () async {
      final f = FakeFetcher({
        'https://open.spotify.com/track/0DiWol3AO6WpXZgp0goxAV':
            fixture('spotify_track_page.html'),
      });
      final r = SpotifyReader(f, pace: Duration.zero);
      final l = await r.readTracks(parseImportLinks(
          'https://open.spotify.com/track/0DiWol3AO6WpXZgp0goxAV\n'
          'https://open.spotify.com/track/2cGxRwrMyEAp8dEbuZaVv6'));
      expect(l.tracks.single.title, 'One More Time');
      expect(l.warning, '1 links could not be read');
      expect(f.asked, hasLength(2));
    });

    test('a playlist link reads the embed page', () async {
      final f = FakeFetcher({
        'https://open.spotify.com/embed/playlist/37i9dQZF1DXcBWIGoYBM5M':
            fixture('spotify_embed_playlist.html'),
      });
      final l = await SpotifyReader(f).read(parseImportLinks(
              'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M')
          .single);
      expect(l.tracks, hasLength(3));
      expect(l.url, 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M');
    });
  });

  group('Deezer', () {
    final f = FakeFetcher({
      'https://api.deezer.com/playlist/908622995': fixture('deezer_playlist.json'),
      'https://api.deezer.com/playlist/908622995/tracks?limit=100&index=0':
          fixture('deezer_playlist_tracks_0.json'),
      'https://api.deezer.com/playlist/908622995/tracks?limit=100&index=2':
          fixture('deezer_playlist_tracks_2.json'),
      'https://api.deezer.com/album/6575789': fixture('deezer_album.json'),
      'https://api.deezer.com/track/3135556': fixture('deezer_track.json'),
      'https://api.deezer.com/playlist/1':
          '{"error":{"type":"DataException","message":"no data","code":800}}',
    });
    final r = DeezerReader(f);
    ImportLink link(String s) => parseImportLinks(s).single;

    test('playlist, all pages, in order', () async {
      final l = await r.read(link('https://www.deezer.com/playlist/908622995'));
      expect(l.name, 'En mode 60');
      expect(l.tracks.map((t) => t.artist), [
        'The Beatles',
        'Louis Armstrong',
        'The Moody Blues',
        'The Rolling Stones',
      ]);
      expect(l.tracks.first.title, 'Hey Jude (Remastered 2015)');
      expect(l.tracks.first.durationMs, 429000);
    });

    test('album and track', () async {
      final a = await r.read(link('https://www.deezer.com/album/6575789'));
      expect(a.name, 'Random Access Memories');
      expect(a.tracks.first.artist, 'Daft Punk');
      expect(a.tracks.first.album, 'Random Access Memories');
      final t = await r.read(link('https://www.deezer.com/track/3135556'));
      expect(t.tracks.single.title, 'Harder, Better, Faster, Stronger');
      expect(t.tracks.single.album, 'Discovery');
    });

    test('a next page off api.deezer.com is never fetched', () async {
      for (final next in [
        'https://evil.example/playlist/5/tracks?index=1',
        'http://api.deezer.com/playlist/5/tracks?index=1',
        'https://api.deezer.com.evil.example/playlist/5/tracks?index=1',
        'https://user@api.deezer.com/playlist/5/tracks?index=1',
      ]) {
        final g = FakeFetcher({
          'https://api.deezer.com/playlist/5': '{"title":"Mix"}',
          'https://api.deezer.com/playlist/5/tracks?limit=100&index=0':
              jsonEncode({
            'data': [
              {
                'title': 'One',
                'duration': 100,
                'artist': {'name': 'A'},
              },
            ],
            'next': next,
          }),
        });
        final l = await DeezerReader(g)
            .read(link('https://www.deezer.com/playlist/5'));
        expect(l.tracks.map((t) => t.title), ['One'], reason: next);
        expect(g.asked,
            everyElement(startsWith('https://api.deezer.com/')),
            reason: next);
        expect(g.asked, hasLength(2), reason: next);
      }
    });

    test('a private or missing playlist', () async {
      await expectLater(r.read(link('https://www.deezer.com/playlist/1')),
          throwsA(isA<ImportException>().having(
              (e) => e.message, 'message', contains('private'))));
    });
  });

  group('YouTube Music playlist', () {
    test('first page and title', () {
      final r = parsePlaylistPage(
          jsonDecodeMap(fixture('ytm_playlist.json')));
      expect(r.page.title, 'Daft Punk Essentials');
      expect(r.page.tracks.map((t) => t.title),
          ['Human After All', 'Voyager', 'Contact']);
      expect(r.page.tracks.first.artist, 'Daft Punk');
      expect(r.page.tracks.first.durationMs, 157000);
    });

    test('continuations, both shapes', () {
      final page = jsonDecodeMap(fixture('ytm_playlist.json'));
      final shelf = ((((page['contents'] as Map<String, dynamic>)[
                          'twoColumnBrowseResultsRenderer']
                      as Map<String, dynamic>)['secondaryContents']
                  as Map<String, dynamic>)['sectionListRenderer']
              as Map<String, dynamic>)['contents'] as List<dynamic>;
      final rows = ((shelf.first as Map<String, dynamic>)[
              'musicPlaylistShelfRenderer'] as Map<String, dynamic>)['contents']
          as List<dynamic>;
      final old = parsePlaylistContinuation({
        'continuationContents': {
          'musicPlaylistShelfContinuation': {
            'contents': rows.take(2).toList(),
            'continuations': [
              {
                'nextContinuationData': {'continuation': 'NEXT'}
              }
            ],
          },
        },
      });
      expect(old.tracks, hasLength(2));
      expect(old.next, 'NEXT');
      final fresh = parsePlaylistContinuation({
        'onResponseReceivedActions': [
          {
            'appendContinuationItemsAction': {
              'continuationItems': [
                rows.last,
                {
                  'continuationItemRenderer': {
                    'continuationEndpoint': {
                      'continuationCommand': {'token': 'MORE'}
                    }
                  }
                },
              ],
            },
          },
        ],
      });
      expect(fresh.tracks.single.title, 'Contact');
      expect(fresh.next, 'MORE');
    });
  });

  group('Bandcamp and SoundCloud through yt-dlp', () {
    test('argv and parsing', () async {
      final runner = FakeRunner([
        FakeRun(stdout: [
          '{"title": "Random Access Memories", "uploader": "Daft Punk", '
              '"entries": [{"title": "Give Life Back to Music", '
              '"duration": 274.0}, {"title": "Someone - Other Song"}]}'
        ]),
      ]);
      final reader = YtDlpListReader(runner, () async => '/tools/yt-dlp.exe');
      final l = await reader.read(parseImportLinks(
              'https://daftpunk.bandcamp.com/album/random-access-memories')
          .single);
      expect(runner.calls.single.arguments, [
        '--ignore-config',
        '--no-plugin-dirs',
        '--flat-playlist',
        '--dump-single-json',
        '--no-warnings',
        '--',
        'https://daftpunk.bandcamp.com/album/random-access-memories',
      ]);
      expect(l.name, 'Random Access Memories');
      expect(l.tracks.first.artist, 'Daft Punk');
      expect(l.tracks.first.durationMs, 274000);
      expect(l.tracks.last.title, 'Someone - Other Song');
    });
  });

  group('CSV', () {
    test('Exportify columns, quotes and several artists', () {
      final l = parseCsv('﻿"Track URI","Track Name","Artist Name(s)",'
          '"Album Name","Duration (ms)"\r\n'
          '"spotify:track:1","Get Lucky (feat. Pharrell Williams)",'
          '"Daft Punk;Pharrell Williams","Random Access Memories","369626"\r\n'
          '"spotify:track:2","Say ""Hello""","Someone","An, Album","200000"\r\n');
      expect(l.tracks, hasLength(2));
      expect(l.tracks.first.artist, 'Daft Punk, Pharrell Williams');
      expect(l.tracks.first.durationMs, 369626);
      expect(l.tracks.last.title, 'Say "Hello"');
      expect(l.tracks.last.album, 'An, Album');
    });

    test('simple columns, semicolons, m:ss', () {
      final l = parseCsv('title;artist;duration\nIntro;The xx;2:08\n');
      expect(l.tracks.single.durationMs, 128000);
    });

    test('no title column', () {
      expect(() => parseCsv('a,b\n1,2\n'), throwsA(isA<ImportException>()));
    });
  });
}

Map<String, dynamic> jsonDecodeMap(String s) =>
    jsonDecode(s) as Map<String, dynamic>;
