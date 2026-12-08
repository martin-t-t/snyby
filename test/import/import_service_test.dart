import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/import/import_service.dart';
import 'package:snyby/import/sources.dart';

import 'sources_test.dart' show FakeFetcher, fixture;

CatalogSong song(String id, String title, String artist, int seconds,
        {String? album}) =>
    CatalogSong(
      videoId: id.padRight(11, '_'),
      title: title,
      artists: [ArtistRef(artist)],
      album: album == null ? null : AlbumRef(album),
      durationMs: seconds * 1000,
    );

/// Answers searches from a table: query → songs.
class TableCatalog implements Catalog {
  TableCatalog(this.table);
  final Map<String, List<CatalogSong>> table;
  final queries = <String>[];

  @override
  Future<List<CatalogSong>> searchSongs(String query) async {
    queries.add(query);
    return table[query] ?? const [];
  }

  @override
  Future<SearchResults> search(String query) async => const SearchResults();
  @override
  Future<AlbumPage> album(String browseId) => throw UnimplementedError();
  @override
  Future<ArtistPage> artist(String browseId) => throw UnimplementedError();
  @override
  Future<PlaylistPage> playlist(String playlistId) async => PlaylistPage(
      'YT mix', [song('ytA', 'Voyager', 'Daft Punk', 226)]);
}

void main() {
  group('matching', () {
    const jude = SourceTrack(
        title: 'Hey Jude (Remastered 2015)',
        artist: 'The Beatles',
        durationMs: 429000);

    test('version noise is ignored; the same song matches', () {
      expect(coreTitle('Hey Jude (Remastered 2015)'), 'Hey Jude');
      expect(coreTitle('Paint It, Black - Mono'), 'Paint It, Black');
      expect(coreTitle('Nights In White Satin'), 'Nights In White Satin');
      expect(matchScore(jude, song('a', 'Hey Jude', 'The Beatles', 431)),
          isNotNull);
    });

    test('another version, artist or length is refused', () {
      expect(matchScore(jude, song('a', 'Hey Jude (Live)', 'The Beatles', 431)),
          isNull);
      expect(matchScore(jude, song('a', 'Hey Jude', 'Wilson Pickett', 429)),
          isNull);
      expect(matchScore(jude, song('a', 'Hey Jude', 'The Beatles', 300)),
          isNull);
      expect(matchScore(jude, song('a', 'Let It Be', 'The Beatles', 429)),
          isNull);
    });

    test('the closest length wins', () {
      final m = bestMatch(jude, [
        song('far', 'Hey Jude', 'The Beatles', 435),
        song('near', 'Hey Jude', 'The Beatles', 429),
      ]);
      expect(m!.videoId, startsWith('near'));
    });

    test('several artists: the first one must match', () {
      const lucky = SourceTrack(
          title: 'Get Lucky (feat. Pharrell Williams)',
          artist: 'Daft Punk, Pharrell Williams',
          durationMs: 369000);
      expect(
          matchScore(lucky,
              song('a', 'Get Lucky (feat. Pharrell Williams)', 'Daft Punk', 369)),
          isNotNull);
    });
  });

  group('service', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late TableCatalog catalog;
    late List<(String, String?)> added;
    late ImportService service;
    late FakeFetcher fetcher;

    setUp(() {
      db = AppDatabase.memory();
      repo = LibraryRepository(db, HlcClock('pc'), deviceId: 'pc');
      catalog = TableCatalog({
        'The Beatles Hey Jude': [song('jude', 'Hey Jude', 'The Beatles', 431)],
        'Louis Armstrong What a Wonderful World': [
          song('world', 'What a Wonderful World', 'Louis Armstrong', 139),
        ],
        'The Moody Blues Nights In White Satin': [
          song('satin', 'Nights In White Satin', 'The Moody Blues', 266),
        ],
      });
      added = [];
      fetcher = FakeFetcher({
        'https://api.deezer.com/playlist/908622995':
            fixture('deezer_playlist.json'),
        'https://api.deezer.com/playlist/908622995/tracks?limit=100&index=0':
            fixture('deezer_playlist_tracks_0.json'),
        'https://api.deezer.com/playlist/908622995/tracks?limit=100&index=2':
            fixture('deezer_playlist_tracks_2.json'),
      });
      service = ImportService(
        repo: repo,
        catalog: catalog,
        spotify: SpotifyReader(fetcher, pace: Duration.zero),
        deezer: DeezerReader(fetcher),
        pace: Duration.zero,
        add: (s, {playlistId}) async {
          added.add((s.title, playlistId));
          final w = await repo.addWanted(NewWanted(
              sourceKey: s.sourceKey, title: s.title, artist: s.artist));
          if (playlistId != null) {
            await repo.addWantedToPlaylist(playlistId, w.id);
          }
        },
      );
    });
    tearDown(() => db.close());

    Future<ImportReview> review() async => service.match(
        await service.read('https://www.deezer.com/playlist/908622995'));

    test('review: found, already in library, not found', () async {
      // Hey Jude is already in the library.
      final w = await repo.addWanted(const NewWanted(
          sourceKey: 'ytm:jude_______', title: 'Hey Jude'));
      final t = await repo.createTrack(const NewTrack(
          contentHash:
              '1111111111111111111111111111111111111111111111111111111111111111',
          title: 'Hey Jude',
          fileExt: 'opus',
          fileSize: 1));
      await repo.resolveWanted(w.id, t.id);

      final r = await review();
      expect(r.items, hasLength(4));
      expect(r.found, 3);
      expect(r.inLibrary, 1);
      expect(r.notFound, 1); // Satisfaction (Mono): nothing in the table
      expect(r.toDownload, 2);
      expect(r.summary, '3 found · 1 already in library · 1 not found');
      expect(catalog.queries.first, 'The Beatles Hey Jude');
    });

    test('confirm: a playlist in the source order, skipped songs left out, '
        'a taken name gets (2)', () async {
      await repo.createPlaylist('En mode 60');
      final r = await review();
      r.items[1].skipped = true;
      final pl = await service.confirm(r);
      expect(pl.name, 'En mode 60 (2)');
      expect(added.map((a) => a.$1),
          ['Hey Jude', 'Nights In White Satin']);
      expect(added.every((a) => a.$2 == pl.id), isTrue);
      final rows = await repo.watchPlaylistRows(pl.id).first;
      expect(rows.map((x) => x.wanted!.title),
          ['Hey Jude', 'Nights In White Satin']);
      expect(await service.sourceOf(pl.id), ImportSite.deezer);
    });

    test('a not-found song can be picked by hand', () async {
      final r = await review();
      final missing = r.items.firstWhere((i) => !i.found);
      missing.match = song('sat', 'Satisfaction', 'The Rolling Stones', 222);
      final pl = await service.confirm(r);
      expect((await repo.watchPlaylistRows(pl.id).first), hasLength(4));
    });

    test('update adds only the songs the source gained', () async {
      catalog.table.remove('The Moody Blues Nights In White Satin');
      final pl = await service.confirm(await review());
      expect(added, hasLength(2));
      catalog.table['The Moody Blues Nights In White Satin'] = [
        song('satin', 'Nights In White Satin', 'The Moody Blues', 266),
      ];
      added.clear();
      expect(await service.update(pl.id), 1);
      expect(added.single.$1, 'Nights In White Satin');
      expect(await service.update(pl.id), 0);
    });

    test('a YouTube Music playlist needs no matching', () async {
      final list = await service
          .read('https://music.youtube.com/playlist?list=PLSdoVPM5WnneERBKycA1lhN_vPM6IGiAg');
      final r = await service.match(list);
      expect(r.items.single.match!.title, 'Voyager');
      expect(catalog.queries, isEmpty);
    });

    test('Bandcamp needs the PC app', () async {
      await expectLater(
          service.read('https://x.bandcamp.com/album/y'),
          throwsA(isA<ImportException>()));
    });

    test('no link', () async {
      await expectLater(service.read('hello'), throwsA(isA<ImportException>()));
    });
  });
}
