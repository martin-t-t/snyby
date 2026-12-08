import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/catalog/ytmusic.dart';

/// Recorded on 2026-12-08 (`daft punk`), trimmed of tracking fields.
Map<String, dynamic> fixture(String name) =>
    jsonDecode(File('test/fixtures/ytmusic/$name.json').readAsStringSync())
        as Map<String, dynamic>;

/// The first song row of a search answer, for tests that edit it.
Map<String, dynamic> firstSongRow(Map<String, dynamic> json) {
  final dynamic j = json;
  final sections = j['contents']['tabbedSearchResultsRenderer']['tabs'][0]
      ['tabRenderer']['content']['sectionListRenderer']['contents'];
  for (final dynamic s in sections as List<dynamic>) {
    final dynamic shelf = s['musicShelfRenderer'];
    if (shelf != null) {
      return (shelf['contents'] as List<dynamic>).first
          ['musicResponsiveListItemRenderer'] as Map<String, dynamic>;
    }
  }
  throw StateError('no shelf');
}

void main() {
  group('search answers', () {
    test('songs: title, artists, album, duration, cover, videoId', () {
      final songs = parseSongResults(fixture('songs'));
      expect(songs, hasLength(20));
      final s = songs.first;
      expect(s.title, 'Instant Crush (feat. Julian Casablancas)');
      expect(s.videoId, 'khnokW3Mw24');
      expect(s.sourceKey, 'ytm:khnokW3Mw24');
      expect(s.artists.map((a) => a.name), ['Daft Punk', 'Julian Casablancas']);
      expect(s.artists.first.browseId, 'UCRr1xG_2WIDs18a6cIiCxeA');
      expect(s.artist, 'Daft Punk & Julian Casablancas');
      expect(s.album?.title, 'Random Access Memories');
      expect(s.album?.browseId, 'MPREb_K8qWMWVqXGi');
      expect(s.durationMs, 338000);
      expect(s.cover(), startsWith('https://'));
      expect(songs[1].title, 'Robot Rock (Edit)');
      expect(songs[1].durationMs, 188000);
    });

    test('albums: title, kind, artist, year, browseId', () {
      final albums = parseAlbumResults(fixture('albums'));
      expect(albums, isNotEmpty);
      final a = albums.first;
      expect(a.title, 'Random Access Memories');
      expect(a.kind, 'Album');
      expect(a.artist, 'Daft Punk');
      expect(a.year, 2013);
      expect(a.browseId, startsWith('MPRE'));
      expect(a.cover(), startsWith('https://'));
      expect(albums[1].title, 'Discovery');
      expect(albums[1].year, 2001);
    });

    test('artists: name and browseId', () {
      final artists = parseArtistResults(fixture('artists'));
      expect(artists.first.name, 'Daft Punk');
      expect(artists.first.browseId, 'UCRr1xG_2WIDs18a6cIiCxeA');
    });

    test('greyed-out and user-uploaded items are left out', () {
      final json = fixture('songs');
      firstSongRow(json)['musicItemRendererDisplayPolicy'] =
          'MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT';
      final songs = parseSongResults(json);
      expect(songs, hasLength(19));
      expect(songs.first.title, 'Robot Rock (Edit)');

      final ugc = fixture('songs');
      final dynamic row = firstSongRow(ugc);
      row['overlay']['musicItemThumbnailOverlayRenderer']['content']
                  ['musicPlayButtonRenderer']['playNavigationEndpoint']
              ['watchEndpoint']['watchEndpointMusicSupportedConfigs']
          ['watchEndpointMusicConfig']['musicVideoType'] = 'MUSIC_VIDEO_TYPE_UGC';
      expect(parseSongResults(ugc), hasLength(19));
    });

    test('a malformed item is skipped, the rest still parse', () {
      final json = fixture('songs');
      firstSongRow(json)['flexColumns'] = 'garbage';
      expect(parseSongResults(json), hasLength(19));
    });

    test('a page of the wrong shape is a CatalogException', () {
      expect(() => parseSongResults({'contents': {}}),
          throwsA(isA<CatalogException>()));
      expect(() => parseAlbumPage('x', {'contents': {}}),
          throwsA(isA<CatalogException>()));
      expect(() => parseArtistPage('x', {}),
          throwsA(isA<CatalogException>()));
    });
  });

  group('browse answers', () {
    test('album page: header and tracks in order', () {
      final page = parseAlbumPage('MPREb_K8qWMWVqXGi', fixture('album'));
      expect(page.album.title, 'Random Access Memories');
      expect(page.album.artist, 'Daft Punk');
      expect(page.album.year, 2013);
      expect(page.album.kind, 'Album');
      expect(page.tracks, hasLength(13));
      expect(page.tracks.map((t) => t.trackNo),
          [for (var i = 1; i <= 13; i++) i]);
      final first = page.tracks.first;
      expect(first.title, 'Give Life Back to Music');
      expect(first.videoId, 'IluRBvnYMoY');
      expect(first.durationMs, 276000);
      expect(first.artist, 'Daft Punk');
      expect(first.album?.browseId, 'MPREb_K8qWMWVqXGi');
      expect(first.cover(), isNotNull); // the album's cover
      final lucky = page.tracks[7];
      expect(lucky.artists.map((a) => a.name),
          ['Daft Punk', 'Pharrell Williams', 'Nile Rodgers']);
    });

    test('artist page: top songs, albums, singles, all-songs list', () {
      final page = parseArtistPage('UCRr1xG_2WIDs18a6cIiCxeA', fixture('artist'));
      expect(page.artist.name, 'Daft Punk');
      expect(page.topSongs, hasLength(5));
      expect(page.topSongs.first.title,
          'Instant Crush (feat. Julian Casablancas)');
      expect(page.topSongs.first.album?.title, 'Random Access Memories');
      expect(page.albums, hasLength(10));
      expect(page.albums.first.title,
          'Random Access Memories (Drumless Edition)');
      expect(page.albums.first.year, 2023);
      expect(page.albums.first.artist, 'Daft Punk');
      expect(page.singles.first.kind, 'Single');
      expect(page.singles.first.year, 2023);
      expect(page.allSongsBrowseId, startsWith('VL'));
    });
  });

  test('durations', () {
    expect(parseDuration('5:38'), 338000);
    expect(parseDuration('1:02:03'), 3723000);
    expect(parseDuration('2013'), isNull);
    expect(parseDuration('1.2B plays'), isNull);
  });

  group('client', () {
    late HttpServer server;
    late YtMusicCatalog catalog;
    final requests = <Map<String, dynamic>>[];
    var status = 200;

    setUp(() async {
      requests.clear();
      status = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
        requests.add({'path': req.uri.path, ...body});
        final name = req.uri.path.endsWith('browse')
            ? (body['browseId'] as String).startsWith('UC') ? 'artist' : 'album'
            : switch (body['params']) {
                'EgWKAQIYAWoMEA4QChADEAQQCRAF' => 'albums',
                'EgWKAQIgAWoMEA4QChADEAQQCRAF' => 'artists',
                _ => 'songs',
              };
        req.response.statusCode = status;
        req.response.headers.contentType = ContentType.json;
        req.response.write(
            File('test/fixtures/ytmusic/$name.json').readAsStringSync());
        await req.response.close();
      });
      catalog = YtMusicCatalog(
          base: Uri.parse('http://127.0.0.1:${server.port}/youtubei/v1/'));
    });
    tearDown(() async {
      catalog.close();
      await server.close(force: true);
    });

    test('search asks for songs, albums and artists', () async {
      final r = await catalog.search('daft punk');
      expect(r.songs, hasLength(20));
      expect(r.albums, isNotEmpty);
      expect(r.artists.first.name, 'Daft Punk');
      expect(requests, hasLength(3));
      for (final q in requests) {
        expect(q['path'], '/youtubei/v1/search');
        expect(q['query'], 'daft punk');
        expect(q['context']['client']['clientName'], 'WEB_REMIX');
      }
    });

    test('album and artist pages', () async {
      expect((await catalog.album('MPREb_K8qWMWVqXGi')).tracks, hasLength(13));
      expect((await catalog.artist('UCRr1xG_2WIDs18a6cIiCxeA')).artist.name,
          'Daft Punk');
      expect(requests.last['browseId'], 'UCRr1xG_2WIDs18a6cIiCxeA');
    });

    test('an HTTP error is a CatalogException', () async {
      status = 429;
      await expectLater(
          catalog.searchSongs('x'), throwsA(isA<CatalogException>()));
    });

    test('no server is a CatalogException', () async {
      final port = server.port;
      await server.close(force: true);
      final c = YtMusicCatalog(
          base: Uri.parse('http://127.0.0.1:$port/youtubei/v1/'));
      await expectLater(c.searchSongs('x'), throwsA(isA<CatalogException>()));
      c.close();
    });
  });
}
