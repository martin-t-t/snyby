import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/cover_cache.dart';
import 'package:snyby/library/device_library.dart';
import 'package:snyby/library/device_music_library.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/song_matcher.dart';
import 'package:snyby/sync/file_sync.dart';

import 'fake_device_music_library.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late ContentStore store;
  late FakeDeviceMusicLibrary music;
  late DeviceLibrary lib;
  late FileSync sync;

  List<int> content(int i) => List.generate(2000, (j) => (i * 31 + j) % 256);
  String hashOf(int i) => sha256.convert(content(i)).toString();

  final served = <String, List<int>>{};
  final fetched = <String>[];
  Future<void> fetch(String hash, File dest, {int? maxBytes}) async {
    fetched.add(hash);
    await dest.writeAsBytes(served[hash]!);
  }

  /// Track i: "Song i" by "Artist", on "Album", 3:00 + i s.
  Future<Track> track(int i, {String? title}) =>
      repo.createTrack(NewTrack(
          contentHash: hashOf(i),
          title: title ?? 'Song $i',
          artist: 'Artist',
          album: 'Album',
          trackNo: i + 1,
          durationMs: 180000 + i * 1000,
          fileExt: 'mp3',
          fileSize: 2000));

  /// The same song in the Music library, as persistent id `100 + i`.
  DeviceSong song(int i, {String? id, String? title}) => DeviceSong(
      persistentId: id ?? '${100 + i}',
      title: title ?? 'Song $i',
      artist: 'Artist',
      album: 'Album',
      trackNo: i + 1,
      durationMs: 180000 + i * 1000 + 300);

  Future<List<DeviceLibraryMatch>> rows() =>
      db.select(db.deviceLibraryMatches).get();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_dl_');
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-i'), deviceId: 'dev-i');
    store = ContentStore(p.join(tmp.path, 'lib'));
    music = FakeDeviceMusicLibrary();
    lib = DeviceLibrary(db: db, repo: repo, music: music);
    sync = FileSync(db: db, store: store, deviceLibrary: lib);
    served.clear();
    fetched.clear();
    for (var i = 0; i < 10; i++) {
      served[hashOf(i)] = content(i);
    }
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('a song the Music library has is matched, not downloaded', () async {
    final t0 = await track(0);
    await track(1);
    music.songList = [song(0)];
    final changesBefore = await db.select(db.changes).get();

    final r = await sync.download(fetch);

    expect(r.downloaded, 1);
    expect(fetched, [hashOf(1)]);
    final m = (await rows()).single;
    expect(m.trackId, t0.id);
    expect(m.contentHash, hashOf(0));
    expect(m.persistentId, '100');
    expect(m.neverMatch, isFalse);
    expect((await sync.wanted()).map((w) => w.hash), isEmpty);
    expect((await lib.watchMatched().first).map((t) => t.id), [t0.id]);
    expect(await lib.songsFor([hashOf(0), hashOf(1)]), {hashOf(0): '100'});
    // Nothing of it is in the change log, nor in the library's files.
    expect(await db.select(db.changes).get(), changesBefore);
    expect(
        (await db.select(db.localFiles).get()).map((f) => f.contentHash),
        [hashOf(1)]);
    final library = LibraryService(db: db, repo: repo, store: store);
    expect(await library.resolvePath(hashOf(0)), isNull);
  });

  test('the next sync keeps a match whose song is still there', () async {
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    final again = await sync.download(fetch);
    expect(again.downloaded, 0);
    expect(fetched, isEmpty);
    expect((await rows()).single.persistentId, '100');
  });

  test('a song deleted from the Music app is downloaded at the next sync',
      () async {
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    music.songList = [];
    final r = await sync.download(fetch);
    expect(r.downloaded, 1);
    expect(fetched, [hashOf(0)]);
    expect(await rows(), isEmpty);
  });

  test('a song there under a new id (its file was tagged again) is found '
      'again at once, not downloaded', () async {
    await track(0);
    music.songList = [song(0, id: '100-2000-1')];
    await sync.download(fetch);
    music.songList = [song(0, id: '100-2010-2')];
    final r = await sync.download(fetch);
    expect(r.downloaded, 0);
    expect(fetched, isEmpty);
    expect((await rows()).single.persistentId, '100-2010-2');
  });

  test('a better file for the track (another format) is downloaded, and '
      'the old song is not matched again while that file stays', () async {
    final t = await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(5), fileExt: 'flac', fileSize: 2000);
    final r = await sync.download(fetch);
    expect(r.downloaded, 1);
    expect(fetched, [hashOf(5)]);
    final m = (await rows()).single;
    expect(m.persistentId, isNull);
    expect(m.neverMatch, isFalse); // only "Download anyway" sets it
    expect(m.contentHash, hashOf(5));
    expect(await lib.watchMatched().first, isEmpty);
    await sync.download(fetch);
    expect(fetched, [hashOf(5)]);
  });

  test('a file of another length (same format) is a replacement too',
      () async {
    final t = await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(5),
        fileExt: 'mp3',
        fileSize: 2000,
        durationMs: 180000 + 1500);
    await sync.download(fetch);
    expect(fetched, [hashOf(5)]);
    expect((await rows()).single.persistentId, isNull);
  });

  test('tags written into the file on the PC (same format and length) keep '
      'the match: nothing is downloaded', () async {
    final t = await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(5), fileExt: 'MP3', fileSize: 2100);
    final r = await sync.download(fetch);
    expect(r.downloaded, 0);
    expect(fetched, isEmpty);
    final m = (await rows()).single;
    expect((m.persistentId, m.contentHash, m.neverMatch),
        ('100', hashOf(5), false));
    expect((await lib.watchMatched().first).map((x) => x.id), [t.id]);
    expect(await lib.songsFor([hashOf(5)]), {hashOf(5): '100'});
  });

  test('a tag write whose new tags no longer match drops the match',
      () async {
    final t = await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(5), fileExt: 'mp3', fileSize: 2100);
    await repo.editTags([t.id], const TagEdit(album: Value('Other album')));
    await sync.download(fetch);
    expect(fetched, [hashOf(5)]);
    expect(await rows(), isEmpty);
  });

  test('the Music library is listed again only when it changed', () async {
    await track(0);
    await track(1);
    music.songList = [song(0)];
    await sync.download(fetch);
    expect(music.listed, 1);
    await sync.download(fetch);
    await lib.reconcile();
    expect(music.listed, 1);
    await track(2);
    music.songList = [song(0), song(2)];
    await sync.download(fetch);
    expect(music.listed, 2);
    expect(await rows(), hasLength(2));
    expect(fetched, [hashOf(1)]);
    // Turned on again: listed again.
    await lib.setEnabled(true);
    await lib.reconcile();
    expect(music.listed, 3);
  });

  test('new tags that still match keep the match; others drop it',
      () async {
    final t = await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await repo.editTags([t.id], const TagEdit(title: Value('SONG 0')));
    await sync.download(fetch);
    expect(fetched, isEmpty);
    expect((await rows()).single.persistentId, '100');

    await repo.editTags([t.id], const TagEdit(title: Value('Another song')));
    await sync.download(fetch);
    expect(fetched, [hashOf(0)]);
    expect(await rows(), isEmpty);
  });

  test('several songs that could be it: none is taken', () async {
    await track(0);
    music.songList = [song(0), song(0, id: '999')];
    await sync.download(fetch);
    expect(fetched, [hashOf(0)]);
    expect(await rows(), isEmpty);
  });

  test('"Download anyway" downloads it and never matches it again',
      () async {
    final t = await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    expect(fetched, isEmpty);

    await lib.downloadAnyway(t.id);
    expect(await lib.watchMatched().first, isEmpty);
    await sync.download(fetch);
    expect(fetched, [hashOf(0)]);
    // Downloaded: not wanted any more, and still never matched.
    await sync.download(fetch);
    expect(fetched, [hashOf(0)]);
    final m = (await rows()).single;
    expect((m.neverMatch, m.persistentId), (true, null));
    expect(await db.select(db.changes).get(),
        isNot(contains(predicate<Change>((c) => c.entity.contains('device')))));
  });

  test('a track that gets a file of its own loses its match', () async {
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
        path: store.relativeObjectPath(hashOf(0), 'mp3'),
        contentHash: hashOf(0),
        source: 'store',
        size: 2000,
        mtime: 0));
    await lib.reconcile();
    expect(await rows(), isEmpty);
  });

  test('a deleted track loses its match', () async {
    final t = await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await repo.deleteTrack(t.id);
    await lib.reconcile();
    expect(await rows(), isEmpty);
  });

  test('turned off: every match dropped, songs downloaded', () async {
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    expect(await lib.setEnabled(false), MusicAccess.allowed);
    expect(await lib.enabled(), isFalse);
    expect(await rows(), isEmpty);
    await sync.download(fetch);
    expect(fetched, [hashOf(0)]);
    expect(music.listed, 1);
  });

  test('asked once; refused: downloaded as before', () async {
    music
      ..access = MusicAccess.unknown
      ..answer = MusicAccess.denied;
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    expect(music.asked, 1);
    expect(music.listed, 0);
    expect(fetched, [hashOf(0)]);
    expect(await rows(), isEmpty);
    await track(1);
    await sync.download(fetch);
    expect(music.asked, 1);
  });

  test('allowed when asked: matched', () async {
    music.access = MusicAccess.unknown;
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    expect(music.asked, 1);
    expect(fetched, isEmpty);
    expect(await rows(), hasLength(1));
  });

  test('access taken back in iOS Settings: matches dropped, downloaded',
      () async {
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    music.access = MusicAccess.denied;
    await sync.download(fetch);
    expect(fetched, [hashOf(0)]);
    expect(await rows(), isEmpty);
  });

  test('the Music library cannot be read: matches kept, others downloaded',
      () async {
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await track(1);
    music
      ..songsError = StateError('busy')
      ..modified += 1;
    await sync.download(fetch);
    expect(fetched, [hashOf(1)]);
    expect((await rows()).single.persistentId, '100');
  });

  test('turning it on asks for access', () async {
    music
      ..access = MusicAccess.unknown
      ..answer = MusicAccess.allowed;
    await lib.setEnabled(false);
    expect(await lib.setEnabled(true), MusicAccess.allowed);
    expect(music.asked, 1);
    expect(await lib.enabled(), isTrue);
  });

  test('forget drops the match of a song that cannot be read', () async {
    await track(0);
    music.songList = [song(0)];
    await sync.download(fetch);
    await lib.forget(hashOf(0));
    expect(await rows(), isEmpty);
  });

  test('without a device library (Windows), nothing changes', () async {
    final plain = FileSync(db: db, store: store);
    final t = await track(0);
    await db.into(db.deviceLibraryMatches).insert(
        DeviceLibraryMatchesCompanion.insert(
            trackId: t.id,
            contentHash: hashOf(0),
            persistentId: const Value('100'),
            matchedAt: 0));
    expect((await plain.wanted()).map((w) => w.hash), [hashOf(0)]);
  });

  test('a large library is matched in one pass', () async {
    await repo.debugBulkInsertTracks(3000);
    final tracks = await db.select(db.tracks).get();
    music.songList = [
      for (final t in tracks.take(1500))
        DeviceSong(
            persistentId: '${t.id.hashCode.abs()}',
            title: t.title,
            artist: t.artist,
            album: t.album,
            durationMs: 1000),
    ];
    // debugBulkInsertTracks gives no length: none can match.
    final run = await lib.reconcile();
    expect(run.matched, 0);
    expect(music.listed, 1);
  });

  group('covers from the Music library', () {
    /// Songs with a file here: their embedded picture by content hash.
    late Map<String, Uint8List?> files;
    setUp(() => files = {});

    CoverCache covers() => CoverCache(
          dir: Directory(p.join(tmp.path, 'covers')),
          locate: (hash) async => files.containsKey(hash)
              ? CoverSource('/music/$hash.mp3', inUserFolder: false)
              : null,
          read: (s) async => files[p.basenameWithoutExtension(s.path)],
          resize: (bytes, size) async => bytes,
          fallback: (hash, size) => lib.artwork(hash, maxSize: size),
        );

    test('a matched track gets its artwork when it is matched', () async {
      await track(0);
      await track(1);
      music.songList = [song(0)];
      music.artworks['100'] = Uint8List.fromList([7, 7]);
      final cache = covers();
      final filled = Completer<int>();
      lib.onMatched = (hashes) => filled.complete(cache.fill(hashes));

      expect((await lib.reconcile()).matched, 1);
      expect(await filled.future, 1);
      expect(music.artworkAsked, ['100']);
      expect(await cache.stored(hashOf(0)), isTrue);
      expect((await cache.thumb(hashOf(0)))!.readAsBytesSync(), [7, 7]);
      expect(await cache.full(hashOf(0)), [7, 7]);
      // Not in the Music library: nothing to ask.
      expect(await lib.artwork(hashOf(1)), isNull);
      expect(await cache.thumb(hashOf(1)), isNull);
      expect(music.artworkAsked, ['100', '100']);
    });

    test('a track matched before takes its artwork when first shown',
        () async {
      await track(0);
      music.songList = [song(0)];
      await lib.reconcile();
      music.artworks['100'] = Uint8List.fromList([4]);
      final cache = covers();
      expect((await cache.thumb(hashOf(0)))!.readAsBytesSync(), [4]);
      expect(cache.fromFallback(hashOf(0)), isTrue);
    });

    test('an existing cover is never replaced', () async {
      await track(0);
      await track(1);
      files[hashOf(1)] = Uint8List.fromList([1]);
      final cache = covers();
      // A cover found before the song was matched.
      expect(await cache.put(hashOf(0), Uint8List.fromList([5])), isTrue);
      music.songList = [song(0)];
      music.artworks['100'] = Uint8List.fromList([7]);
      final filled = Completer<int>();
      lib.onMatched = (hashes) => filled.complete(cache.fill(hashes));
      expect((await lib.reconcile()).matched, 1);
      expect(await filled.future, 0);
      expect((await cache.thumb(hashOf(0)))!.readAsBytesSync(), [5]);
      expect((await cache.thumb(hashOf(1)))!.readAsBytesSync(), [1]);
      expect(await cache.put(hashOf(1), Uint8List.fromList([9])), isFalse);
      expect((await cache.thumb(hashOf(1)))!.readAsBytesSync(), [1]);
    });
  });
}
