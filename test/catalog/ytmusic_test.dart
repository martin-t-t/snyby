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
      expect(a.artists.map((x) => x.name), ['Daft Punk']);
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

  group('videos and playlists (recorded 2026-12-16, `subarashiki hibi ost`)',
      () {
    test('videos: title, channel, views, length, cleaned tags', () {
      final videos = parseVideoResults(fixture('yt_videos'));
      expect(videos, hasLength(20));
      final v = videos.first;
      expect(v.title, 'SubaHibi OST: Yoru no Himawari');
      expect(v.videoId, 'dQ5g1Va7CjI');
      expect(v.channel, 'Cecelia IsAWeeb');
      expect(v.views, '1M views');
      expect(v.durationMs, 165000);
      expect(v.isLong, isFalse);
      expect(v.cover(), startsWith('https://i.ytimg.com/vi/dQ5g1Va7CjI/'));
      // What is downloaded.
      expect(v.song.sourceKey, 'ytm:dQ5g1Va7CjI');
      expect(v.song.title, 'Yoru no Himawari');
      expect(v.song.album?.title, 'SubaHibi OST');
      expect(v.song.album?.browseId, isNull);
      expect(v.song.artist, 'Cecelia IsAWeeb');
      // A YouTube channel has no artist page.
      expect(v.song.artists.single.browseId, isNull);

      final full = videos[1];
      expect(full.title, 'Subarashiki Hibi - Full OST');
      expect(full.durationMs, 8763000);
      expect(full.isLong, isTrue);
      expect(full.song.title, 'Subarashiki Hibi - Full OST');
      expect(full.song.album, isNull);

      final tagged = videos[3];
      expect(tagged.title,
          '[Visual Novel OSTs] Subarashiki Hibi OST - Yoru no Himawari');
      expect(tagged.song.title, 'Yoru no Himawari');
      expect(tagged.song.album?.title, 'Subarashiki Hibi OST');
      expect(videos[4].song.title, 'Tractatus Logico-philosophicus');
      expect(videos[4].song.artist, 'Subarashiki Hibi');
    });

    test('videos are not songs: song search still leaves them out', () {
      expect(parseSongResults(fixture('yt_videos')), isEmpty);
    });

    test('playlists: title, owner, views, browse id', () {
      final lists = parsePlaylistResults(fixture('yt_playlists'));
      expect(lists, hasLength(20));
      final p = lists.first;
      expect(p.title, 'Subahibi OST');
      expect(p.owner, 'Carno.39');
      expect(p.views, '149K views');
      expect(p.browseId, 'VLPLkxF_HGSsNJbJaTi_PYIjJJD_kokUzNiU');
      expect(p.playlistId, 'PLkxF_HGSsNJbJaTi_PYIjJJD_kokUzNiU');
      expect(p.cover(), startsWith('https://'));
      expect(lists[1].title, '[KeroQ] Subarashiki Hibi OST');
      expect(lists[1].owner, 'Cecelia IsAWeeb');
      expect(lists[1].views, '705K views');
    });

    test('playlist page: header, every video, cleaned titles', () {
      final r = parsePlaylistPage(fixture('yt_playlist'));
      final page = r.page;
      expect(page.title, 'Wonderful Everyday ~Diskontinuierliches Dasein~ OST');
      expect(page.owner, 'throwaway channel');
      expect(page.views, '54K views');
      expect(page.cover(), startsWith('https://i.ytimg.com/'));
      expect(page.tracks, hasLength(50));
      expect(page.tracks.first.title,
          'Subarashiki Hibi OST - 1 - Yoru no Himawari');
      expect(page.tracks.first.durationMs, 165000);
      expect(page.tracks.first.artist, 'throwaway channel');

      final songs = cleanVideoSongs(page.tracks);
      expect(songs, hasLength(50));
      expect(songs.first.title, 'Yoru no Himawari');
      expect(songs.first.album?.title, 'Subarashiki Hibi OST');
      expect(songs.first.artist, 'throwaway channel');
      expect(songs.first.videoId, page.tracks.first.videoId);
      expect(songs.first.cover(), startsWith('https://i.ytimg.com/vi/'));
      expect(songs[11].title, 'updowncity');
      expect(songs[46].title, 'Naze Hi wa Katamuku no ka');
      // Not like the others: kept whole.
      expect(songs[47].title, 'Subarashiki Hibi - Full OST');
      expect(songs[47].album, isNull);
      expect(songs[47].durationMs, 8763000);
    });

    test('playlist page: most share the prefix, one other uploader', () {
      final page = parsePlaylistPage(fixture('yt_playlist_mixed')).page;
      expect(page.title, 'Subahibi OST');
      expect(page.owner, 'Carno.39');
      expect(page.views, '149K views');
      final songs = cleanVideoSongs(page.tracks);
      expect(songs, hasLength(9));
      expect(songs.take(8).map((s) => s.album?.title),
          everyElement('SubaHibi OST'));
      expect(songs.first.title, 'Yoru no Himawari');
      expect(songs.first.artist, 'Cecelia IsAWeeb');
      expect(songs.last.title, 'Cursed Life/Blessed Life');
      expect(songs.last.artist, 'Subarashiki Hibi ED');
      expect(songs.last.album, isNull);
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
    final failing = <String>{};

    setUp(() async {
      requests.clear();
      status = 200;
      failing.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
        requests.add({'path': req.uri.path, ...body});
        final browseId = body['browseId'] as String? ?? '';
        final name = req.uri.path.endsWith('browse')
            ? browseId.startsWith('UC')
                ? 'artist'
                : browseId.startsWith('VL')
                    ? 'yt_playlist'
                    : 'album'
            : switch (body['params']) {
                'EgWKAQIYAWoMEA4QChADEAQQCRAF' => 'albums',
                'EgWKAQIgAWoMEA4QChADEAQQCRAF' => 'artists',
                'EgWKAQIQAWoMEA4QChADEAQQCRAF' => 'yt_videos',
                'EgeKAQQoAEABagwQDhAKEAMQBBAJEAU=' => 'yt_playlists',
                _ => 'songs',
              };
        req.response.statusCode = failing.contains(name) ? 500 : status;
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

    test('search asks for songs, albums, artists, videos and playlists',
        () async {
      final r = await catalog.search('daft punk');
      expect(r.songs, hasLength(20));
      expect(r.albums, isNotEmpty);
      expect(r.artists.first.name, 'Daft Punk');
      expect(r.videos, hasLength(20));
      expect(r.playlists, hasLength(20));
      expect(requests, hasLength(5));
      for (final q in requests) {
        expect(q['path'], '/youtubei/v1/search');
        expect(q['query'], 'daft punk');
        expect(q['context']['client']['clientName'], 'WEB_REMIX');
      }
    });

    test('videos or playlists failing leave the other results', () async {
      failing.addAll(['yt_videos', 'yt_playlists']);
      final r = await catalog.search('daft punk');
      expect(r.songs, hasLength(20));
      expect(r.artists.first.name, 'Daft Punk');
      expect(r.videos, isEmpty);
      expect(r.playlists, isEmpty);
    });

    test('songs failing still fails the search', () async {
      failing.add('songs');
      await expectLater(
          catalog.search('x'), throwsA(isA<CatalogException>()));
    });

    test('a YouTube playlist: every video, titles cleaned', () async {
      final p = await catalog.playlist('PLO-8vCfzPgffhyQS7O9evgufg7gNiriHW');
      expect(requests.last['browseId'], 'VLPLO-8vCfzPgffhyQS7O9evgufg7gNiriHW');
      expect(p.tracks, hasLength(50));
      expect(p.tracks.first.title, 'Yoru no Himawari');
      expect(p.tracks.first.album?.title, 'Subarashiki Hibi OST');
      expect(p.owner, 'throwaway channel');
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
