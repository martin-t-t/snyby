import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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
      await into.writeAsBytes([3, 3]);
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
