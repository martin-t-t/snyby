import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/core/cover_url.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/library/cover_cache.dart';
import 'package:snyby/library/missing_covers.dart';
import 'package:snyby/library/musicbrainz.dart';

/// YouTube Music and Cover Art Archive images, and MusicBrainz answering
/// "Midnight City" to every search.
class _Web implements Fetcher {
  final searches = <String>[];
  final downloads = <String>[];
  bool byUrl = false;

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async {
    searches.add(uri.queryParameters['query'] ?? '');
    return File('test/fixtures/musicbrainz/recording_search.json')
        .readAsStringSync();
  }

  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress,
      int? maxBytes}) async {
    downloads.add('$uri');
    if (uri.host.endsWith('googleusercontent.com')) {
      // One picture per link when asked.
      await into.writeAsBytes(byUrl ? utf8.encode(uri.path) : [3, 3]);
    } else if (uri.host == 'coverartarchive.org') {
      await into.writeAsBytes([4]);
    } else {
      throw FetchException('404');
    }
    return 'hash';
  }
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late _Web web;
  late Map<String, Uint8List> files;
  late Map<String, Uint8List> art;
  late CoverCache cache;

  String hash(String name) => name.padLeft(64, '0');

  Future<Track> track(String name,
          {String album = '', String artist = 'Artist', int durationMs = 0}) =>
      repo.createTrack(NewTrack(
          contentHash: hash(name),
          title: name,
          artist: artist,
          album: album,
          durationMs: durationMs,
          fileExt: 'mp3',
          fileSize: 1));

  Future<List<int>?> thumbOf(String name) async =>
      (await cache.thumb(hash(name)))?.readAsBytesSync();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_missing_');
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    web = _Web();
    files = {};
    art = {};
    cache = CoverCache(
      dir: Directory(p.join(tmp.path, 'covers')),
      locate: (h) async => files.containsKey(h)
          ? CoverSource('/music/$h.mp3', inUserFolder: false)
          : null,
      read: (s) async => files[p.basenameWithoutExtension(s.path)],
      resize: (bytes, size) async => bytes,
      fallback: (h, size) async => art[h],
    );
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  MissingCoverService service() => MissingCoverService(
        db: db,
        cache: cache,
        fetcher: web,
        jobsRoot: Directory(p.join(tmp.path, 'jobs')),
        musicBrainz: MusicBrainz(web,
            minGap: Duration.zero, sleep: (_) async {}),
      );

  test('Music library first, then the album, then online', () async {
    // Discovery: one song with a cover in its file, one without.
    await track('one-more-time', album: 'Discovery');
    await track('aerodynamic', album: 'Discovery');
    files[hash('one-more-time')] = Uint8List.fromList([1]);
    // In the iPhone's Music library.
    await track('da-funk', album: 'Homework');
    art[hash('da-funk')] = Uint8List.fromList([2]);
    // Downloaded from YouTube Music.
    final yt = await track('downloaded', album: 'Singles 2024');
    final w = await repo.addWanted(const NewWanted(
        sourceKey: 'ytm:abc',
        title: 'downloaded',
        coverUrl: 'https://lh3.googleusercontent.com/c=w120-h120-l90-rj'));
    await repo.resolveWanted(w.id, yt.id);
    // MusicBrainz: no album, the length fits.
    await track('Midnight City', artist: 'M83', durationMs: 244000);
    // MusicBrainz finds a song of another album: no cover.
    await track('Elsewhere', album: 'Nope');
    // A cover found before.
    await track('kept');
    await cache.put(hash('kept'), Uint8List.fromList([9]));

    final s = service();
    final r = await s.start();

    expect(r.finished, isTrue);
    expect(r.cancelled, isFalse);
    expect(r.total, 7);
    expect(r.done, 7);
    expect(r.found, 4);
    expect(s.progress.value!.found, 4);
    expect(await thumbOf('one-more-time'), [1]);
    expect(await thumbOf('aerodynamic'), [1]);
    expect(await thumbOf('da-funk'), [2]);
    expect(await thumbOf('downloaded'), [3, 3]);
    expect(await cache.full(hash('downloaded')), [3, 3]);
    expect(await thumbOf('Midnight City'), [4]);
    expect(await thumbOf('Elsewhere'), isNull);
    expect(await thumbOf('kept'), [9]);
    // Online only for the songs nothing on the device had a cover for.
    expect(web.searches, hasLength(2));
    expect(web.downloads.where((u) => u.contains('googleusercontent')),
        hasLength(1));
    // Files are left alone: the jobs folder is emptied.
    expect(Directory(p.join(tmp.path, 'jobs')).listSync(), isEmpty);
  });

  test('a second run finds nothing new and leaves covers alone', () async {
    await track('Midnight City', artist: 'M83', durationMs: 244000);
    expect((await service().start()).found, 1);
    web.searches.clear();
    final again = await service().start();
    expect(again.found, 0);
    expect(web.searches, isEmpty);
    expect(await thumbOf('Midnight City'), [4]);
  });

  test('offline: MusicBrainz is left alone after a few failures', () async {
    for (var i = 0; i < 6; i++) {
      await track('song $i');
    }
    final s = MissingCoverService(
      db: db,
      cache: cache,
      fetcher: web,
      jobsRoot: Directory(p.join(tmp.path, 'jobs')),
      musicBrainz: MusicBrainz(_Offline(),
          minGap: Duration.zero, sleep: (_) async {}),
    );
    final r = await s.start();
    expect(r.found, 0);
    expect(r.done, 6);
    expect(_Offline.asked, MissingCoverService.maxFailures);
  });

  group('one song', () {
    Future<WantedSong> downloaded(Track t, {String? coverUrl}) async {
      final w = await repo.addWanted(NewWanted(
          sourceKey: 'ytm:${t.title}', title: t.title, coverUrl: coverUrl));
      await repo.resolveWanted(w.id, t.id);
      return (await repo.wantedById(w.id))!;
    }

    DownloadCovers covers() => DownloadCovers(repo: repo, covers: service());

    test('a download without a cover gets the catalog one', () async {
      final t = await track('new', album: 'Album');
      final w = await downloaded(t,
          coverUrl: 'https://lh3.googleusercontent.com/c=w544');
      expect(await covers().add(w, t.id), isTrue);
      expect(await thumbOf('new'), [3, 3]);
      expect(await cache.full(hash('new')), [3, 3]);
      // Fetched once, the HD version first; nothing else asked.
      expect(web.downloads, [
        'https://lh3.googleusercontent.com/c=w1200-h1200-l90-rj',
      ]);
      expect(web.searches, isEmpty);
      expect(Directory(p.join(tmp.path, 'jobs')).listSync(), isEmpty);
    });

    test('no catalog cover: the album, else MusicBrainz', () async {
      await track('a', album: 'Discovery');
      files[hash('a')] = Uint8List.fromList([1]);
      final b = await track('b', album: 'discovery ');
      expect(await covers().add(await downloaded(b), b.id), isTrue);
      expect(await thumbOf('b'), [1]);
      expect(web.downloads, isEmpty);

      final m =
          await track('Midnight City', artist: 'M83', durationMs: 244000);
      expect(await covers().add(await downloaded(m), m.id), isTrue);
      expect(await thumbOf('Midnight City'), [4]);
      expect(web.searches, hasLength(1));
    });

    test('a file with a cover: nothing is fetched', () async {
      final t = await track('own', album: 'Album');
      files[hash('own')] = Uint8List.fromList([1]);
      final w = await downloaded(t,
          coverUrl: 'https://lh3.googleusercontent.com/c=w544');
      expect(await covers().add(w, t.id), isFalse);
      expect(web.downloads, isEmpty);
      expect(web.searches, isEmpty);
      expect(await thumbOf('own'), [1]);
    });

    test('a cover already kept is never replaced', () async {
      final t = await track('kept', album: 'Album');
      await cache.put(hash('kept'), Uint8List.fromList([9]));
      final w = await downloaded(t,
          coverUrl: 'https://lh3.googleusercontent.com/c=w544');
      expect(await covers().add(w, t.id), isFalse);
      expect(await service().findFor(t,
          coverUrl: 'https://lh3.googleusercontent.com/c=w544'), isTrue);
      expect(web.downloads, isEmpty);
      expect(await thumbOf('kept'), [9]);
    });

    test('findFor fills the songs of the album without a cover', () async {
      await track('a', album: 'Homework', artist: 'Daft Punk');
      final b = await track('b', album: 'HOMEWORK', artist: 'daft punk');
      files[hash('a')] = Uint8List.fromList([1]);
      // Another artist's album of the same name.
      await track('c', album: 'Homework', artist: 'Someone');
      expect((await service().groupOf(b)).map((t) => t.title),
          unorderedEquals(['a', 'b']));
      expect(await service().findFor(b), isTrue);
      expect(await thumbOf('b'), [1]);
      expect(await thumbOf('a'), [1]);
      expect(await thumbOf('c'), isNull);
    });

    test('nothing found: false, failures only logged', () async {
      final t = await track('Elsewhere', album: 'Nope');
      final w = await downloaded(t);
      expect(await covers().add(w, t.id), isFalse);
      // A track gone since.
      expect(await covers().add(w, 'gone'), isFalse);
      expect(await thumbOf('Elsewhere'), isNull);
    });
  });

  group('Find another cover', () {
    const hurry = "Hurry Up, We're Dreaming";
    late _Catalog catalog;

    MissingCoverService withCatalog() => MissingCoverService(
          db: db,
          cache: cache,
          fetcher: web,
          catalog: catalog,
          jobsRoot: Directory(p.join(tmp.path, 'jobs')),
          musicBrainz: MusicBrainz(web,
              minGap: Duration.zero, sleep: (_) async {}),
        );

    Future<List<CoverCandidate>> candidates(Track t) =>
        withCatalog().candidatesFor(t).toList();

    String path(String name) => '/$name$kHdCoverSuffix';

    setUp(() {
      catalog = _Catalog();
      web.byUrl = true;
    });

    test('every source, the current cover and repeats skipped', () async {
      final t = await track('Midnight City',
          artist: 'M83', album: hurry, durationMs: 244000);
      files[hash('Midnight City')] = Uint8List.fromList([1]);
      art[hash('Midnight City')] = Uint8List.fromList([2]);
      final w = await repo.addWanted(const NewWanted(
          sourceKey: 'ytm:mc',
          title: 'Midnight City',
          coverUrl: 'https://lh3.googleusercontent.com/dl=w544'));
      await repo.resolveWanted(w.id, t.id);
      catalog.songs = [
        _song('single', 'M83', 'Midnight City', 'single'),
        _song('album', 'M83', hurry, 'hurry'),
        // Another artist; a video frame; the download's own cover.
        _song('other', 'Someone', 'Else', 'other'),
        _song('video', 'M83', hurry, null),
        _song('same', 'M83', hurry, 'dl'),
      ];

      final found = await candidates(t);

      expect(found.map((c) => c.source), [
        'Music library',
        'YouTube Music',
        'YouTube Music',
        'YouTube Music',
        'MusicBrainz',
      ]);
      expect(found[0].bytes, [2]);
      // The download's cover, then its album's first.
      expect(found.skip(1).take(3).map((c) => utf8.decode(c.bytes)),
          [path('dl'), path('hurry'), path('single')]);
      expect(found[4].bytes, [4]);
      // Only the artist and title asked for.
      expect(catalog.queries, ['M83 Midnight City']);
      expect(web.searches.single, contains('Midnight City'));
      expect(web.downloads.where((u) => u.contains('other')), isEmpty);
      expect(Directory(p.join(tmp.path, 'jobs')).listSync(), isEmpty);
    });

    test('nothing new: the current cover is not offered', () async {
      final t = await track('Midnight City',
          artist: 'M83', album: hurry, durationMs: 244000);
      files[hash('Midnight City')] = Uint8List.fromList([4]);
      art[hash('Midnight City')] = Uint8List.fromList([4]);
      expect(await candidates(t), isEmpty);
    });

    test('no song found by title: its album is looked for', () async {
      final t = await track('Rare B-side', artist: 'M83', album: hurry);
      catalog.byQuery = {
        'M83 $hurry': [
          _song('a', 'M83', hurry, 'hurry'),
          _song('b', 'M83', 'Saturdays = Youth', 'youth'),
        ],
      };
      final found = await candidates(t);
      expect(catalog.queries, ['M83 Rare B-side', 'M83 $hurry']);
      expect(found.map((c) => utf8.decode(c.bytes)), [path('hurry')]);
    });

    test('offline: nothing, no error', () async {
      final t = await track('Midnight City', artist: 'M83', album: hurry);
      catalog.fail = true;
      final s = MissingCoverService(
        db: db,
        cache: cache,
        fetcher: web,
        catalog: catalog,
        jobsRoot: Directory(p.join(tmp.path, 'jobs')),
        musicBrainz: MusicBrainz(_Offline(),
            minGap: Duration.zero, sleep: (_) async {}),
      );
      expect(await s.candidatesFor(t).toList(), isEmpty);
    });

    test('choose: the album takes it over its files\' covers, until undone',
        () async {
      final a = await track('a', album: 'Discovery');
      await track('b', album: 'discovery');
      await track('c', album: 'Homework');
      files[hash('a')] = Uint8List.fromList([1]);
      files[hash('b')] = Uint8List.fromList([1]);
      expect(await thumbOf('a'), [1]);

      final s = withCatalog();
      expect(await s.choose(a, Uint8List.fromList([6, 6])), isTrue);
      expect(await thumbOf('a'), [6, 6]);
      expect(await thumbOf('b'), [6, 6]);
      expect(await cache.full(hash('a')), [6, 6]);
      expect(await thumbOf('c'), isNull);
      expect(await cache.chosen(hash('b')), isTrue);
      // "Find missing covers" leaves it alone.
      expect((await s.start()).found, 0);
      expect(await cache.put(hash('a'), Uint8List.fromList([9])), isFalse);
      expect(await thumbOf('a'), [6, 6]);

      await s.useFileCover(a);
      expect(await thumbOf('a'), [1]);
      expect(await thumbOf('b'), [1]);
      expect(await cache.full(hash('a')), [1]);
      expect(await cache.chosen(hash('a')), isFalse);
    });
  });

  test('sameAlbum', () {
    expect(MissingCoverService.sameAlbum('', 'Anything'), isTrue);
    expect(MissingCoverService.sameAlbum('Discovery', 'discovery'), isTrue);
    expect(
        MissingCoverService.sameAlbum('Discovery', 'Discovery (Deluxe)'),
        isTrue);
    expect(MissingCoverService.sameAlbum("Hurry Up, We're Dreaming",
        'Hurry Up We’re Dreaming'), isTrue);
    expect(MissingCoverService.sameAlbum('Nope', 'Midnight City'), isFalse);
    expect(MissingCoverService.sameAlbum('Nope', ''), isFalse);
  });
}

class _Offline implements Fetcher {
  static int asked = 0;

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async {
    asked++;
    throw FetchException('network error');
  }

  @override
  Future<String> download(Uri uri, File into,
          {void Function(int received, int? total)? onProgress,
          int? maxBytes}) =>
      throw FetchException('network error');
}

/// YouTube Music search: [songs] for every query, else [byQuery]'s.
class _Catalog implements Catalog {
  final queries = <String>[];
  List<CatalogSong> songs = const [];
  Map<String, List<CatalogSong>>? byQuery;
  bool fail = false;

  @override
  Future<List<CatalogSong>> searchSongs(String query) async {
    queries.add(query);
    if (fail) throw CatalogException('offline');
    return byQuery == null ? songs : byQuery![query] ?? const [];
  }

  @override
  Future<SearchResults> search(String query) => throw UnimplementedError();
  @override
  Future<AlbumPage> album(String browseId) => throw UnimplementedError();
  @override
  Future<ArtistPage> artist(String browseId) => throw UnimplementedError();
  @override
  Future<PlaylistPage> playlist(String playlistId) =>
      throw UnimplementedError();
}

/// A catalog song whose cover is [cover] on Google's image server, or a
/// video frame when null.
CatalogSong _song(String id, String artist, String album, String? cover) =>
    CatalogSong(
      videoId: id,
      title: 'Midnight City',
      artists: [ArtistRef(artist)],
      album: AlbumRef(album),
      thumbnails: [
        Thumbnail(
            cover == null
                ? 'https://i.ytimg.com/vi/$id-video/hqdefault.jpg'
                : 'https://lh3.googleusercontent.com/$cover=w544',
            544,
            544),
      ],
    );
