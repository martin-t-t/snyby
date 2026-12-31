import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/device_library.dart';
import 'package:snyby/library/song_matcher.dart';
import 'package:snyby/player/device_library_playback.dart';
import 'package:snyby/player/player_service.dart';

import '../library/fake_device_music_library.dart';
import 'player_service_test.dart' show FakeEngine;

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late FakeDeviceMusicLibrary music;
  late DeviceLibrary lib;
  late DeviceLibraryPlayback playback;

  String hashOf(int i) => i.toRadixString(16).padLeft(64, '0');
  String id(int i) => '${100 + i}';
  String cacheDir() => p.join(tmp.path, 'library-cache');

  /// Track i, matched to Music library song `100 + i` ([ext]: the
  /// track's format when it was matched).
  Future<Track> matched(int i, {String ext = ''}) async {
    final t = await repo.createTrack(NewTrack(
        contentHash: hashOf(i),
        title: 'Song $i',
        artist: 'Artist',
        album: 'Album',
        durationMs: 180000,
        fileExt: 'mp3',
        fileSize: 1000));
    music.songList.add(DeviceSong(
        persistentId: id(i),
        title: 'Song $i',
        artist: 'Artist',
        album: 'Album',
        durationMs: 180000));
    await db.into(db.deviceLibraryMatches).insert(
        DeviceLibraryMatchesCompanion.insert(
            trackId: t.id,
            contentHash: hashOf(i),
            persistentId: Value(id(i)),
            fileExt: Value(ext),
            matchedAt: 0));
    return t;
  }

  /// Copy [i] waits until [release].
  void hold(Iterable<int> songs) {
    for (final i in songs) {
      music.gates[id(i)] = Completer<void>();
    }
  }

  void release(Iterable<int> songs) {
    for (final i in songs) {
      final g = music.gates.remove(id(i));
      if (g != null && !g.isCompleted) g.complete();
    }
  }

  /// Waits (real time: files are written) until [ok].
  Future<void> until(bool Function() ok, {String? reason}) async {
    for (var i = 0; i < 400 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(ok(), isTrue, reason: reason);
  }

  /// Every copy let through, and none made for a while.
  Future<void> idle() async {
    release(music.gates.keys.map((k) => int.parse(k) - 100).toList());
    var quiet = 0;
    for (var i = 0; i < 400 && quiet < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      quiet = music.copying == 0 ? quiet + 1 : 0;
    }
  }

  bool copied(int i, [String ext = 'm4a']) =>
      File(p.join(cacheDir(), '${id(i)}.$ext')).existsSync();

  Future<String?> noFile(String hash) async => null;
  Future<Map<String, String>> noFiles(Iterable<String> hashes,
          {Set<String> verify = const {}}) async =>
      {};

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_dlp_');
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-i'), deviceId: 'dev-i');
    music = FakeDeviceMusicLibrary();
    lib = DeviceLibrary(db: db, repo: repo, music: music);
    // 3 copies of 4 bytes.
    playback =
        DeviceLibraryPlayback(library: lib, cacheDir: cacheDir(), maxBytes: 12);
  });
  tearDown(() async {
    await idle();
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('a matched song is copied when it plays, then the copy is reused',
      () async {
    await matched(0);
    final resolve = playback.resolver(noFile);
    final path = await resolve(hashOf(0));
    expect(path, playback.cachePath(id(0)));
    expect(p.basename(path!), '100.m4a');
    expect(File(path).existsSync(), isTrue);
    expect(await resolve(hashOf(0)), path);
    expect(music.exported, [id(0)]);
  });

  test('an MP3 is copied as it is into a .mov, found again as such',
      () async {
    await matched(0, ext: 'mp3');
    music.movs.add(id(0));
    final path = await playback.resolver(noFile)(hashOf(0));
    expect(p.basename(path!), '100.mov');
    expect(File(path).existsSync(), isTrue);
    // Another start of the app: the copy on disk is found.
    final again =
        DeviceLibraryPlayback(library: lib, cacheDir: cacheDir(), maxBytes: 12);
    expect(await again.resolver(noFile)(hashOf(0)), path);
    expect(music.exported, [id(0)]);
  });

  test('Android: a copy keeps its own format, found again as such', () async {
    await db.into(db.deviceLibraryMatches).insert(
        DeviceLibraryMatchesCompanion.insert(
            trackId: (await repo.createTrack(NewTrack(
                    contentHash: hashOf(0),
                    title: 'Song 0',
                    fileExt: 'mp3',
                    fileSize: 1000)))
                .id,
            contentHash: hashOf(0),
            persistentId: const Value('7-2000-1700000000'),
            fileExt: const Value('mp3'),
            matchedAt: 0));
    music.songList = [
      const DeviceSong(persistentId: '7-2000-1700000000', title: 'Song 0'),
    ];
    music.formats['7-2000-1700000000'] = 'flac';
    DeviceLibraryPlayback android() => DeviceLibraryPlayback(
        library: lib, cacheDir: cacheDir(), maxBytes: 12, ownFormat: true);

    // Not copied yet: the track's own format is the best guess.
    expect(await android().batchResolver(noFiles)([hashOf(0)]),
        {hashOf(0): p.join(cacheDir(), '7-2000-1700000000.mp3')});
    final path = await android().resolver(noFile)(hashOf(0));
    expect(p.basename(path!), '7-2000-1700000000.flac');
    expect(await android().resolver(noFile)(hashOf(0)), path);
    expect(music.exported, hasLength(1));
  });

  test("the device's own file comes first", () async {
    await matched(0);
    final resolve = playback.resolver((h) async => '/own/$h.mp3');
    expect(await resolve(hashOf(0)), '/own/${hashOf(0)}.mp3');
    expect(music.exported, isEmpty);
  });

  test('not matched: no path', () async {
    expect(await playback.resolver(noFile)(hashOf(7)), isNull);
    expect(music.exported, isEmpty);
  });

  test('a song gone from the Music library is missing, and its match '
      'dropped (the next sync downloads it)', () async {
    await matched(0);
    music.songList.clear();
    expect(await playback.resolver(noFile)(hashOf(0)), isNull);
    expect(await db.select(db.deviceLibraryMatches).get(), isEmpty);
  });

  test('a new queue waits for its start song only; the next two are '
      'copied in the background', () async {
    for (var i = 0; i < 6; i++) {
      await matched(i, ext: i == 5 ? 'mp3' : 'm4a');
    }
    hold([3, 4]);
    final batch = playback.batchResolver(noFiles);
    final out = await batch([for (var i = 0; i < 6; i++) hashOf(i)],
        verify: {hashOf(2), hashOf(3), hashOf(4), hashOf(5)});
    // Back before 3 and 4 are copied.
    expect(copied(2), isTrue);
    expect(copied(3), isFalse);
    expect(out, {
      for (var i = 0; i < 5; i++) hashOf(i): playback.cachePath(id(i)),
      // Its place guessed from its format.
      hashOf(5): p.join(cacheDir(), '105.mov'),
    });
    await until(() => music.exported.length == 3);
    expect(music.exported.first, id(2));
    expect(music.exported.toSet(), {id(2), id(3), id(4)});
    release([3, 4]);
    await until(() => copied(3) && copied(4));
    // The others when their turn comes.
    expect(music.exported, hasLength(3));
  });

  test('the start song gone: the next one starts, copied now', () async {
    for (var i = 0; i < 3; i++) {
      await matched(i);
    }
    music.songList.removeWhere((s) => s.persistentId == id(0));
    final out = await playback.batchResolver(noFiles)(
        [for (var i = 0; i < 3; i++) hashOf(i)],
        verify: {hashOf(0), hashOf(1), hashOf(2)});
    expect(out.containsKey(hashOf(0)), isFalse);
    expect(copied(1), isTrue);
  });

  test('the song starting never waits for the background copies', () async {
    for (var i = 0; i < 4; i++) {
      await matched(i);
    }
    hold([1, 2, 3]);
    final ahead = playback.aheadResolver(noFile);
    final soon = [for (final i in [1, 2, 3]) ahead(hashOf(i))];
    await until(() => music.copying == 2);
    // Two at a time: 3 waits its turn.
    expect(music.exported.toSet(), {id(1), id(2)});
    final now = await playback.resolver(noFile)(hashOf(0));
    expect(now, playback.cachePath(id(0)));
    // A song waiting its turn, wanted now: copied at once.
    final three = playback.resolver(noFile)(hashOf(3));
    await until(() => music.exported.contains(id(3)));
    release([3]);
    expect(await three, playback.cachePath(id(3)));
    release([1, 2]);
    expect(await Future.wait(soon),
        [for (final i in [1, 2, 3]) playback.cachePath(id(i))]);
    expect(music.exported, hasLength(4));
  });

  test('each song is copied once at a time, whoever asks', () async {
    await matched(0);
    hold([0]);
    final asks = [
      playback.aheadResolver(noFile)(hashOf(0)),
      playback.resolver(noFile)(hashOf(0)),
      playback.aheadResolver(noFile)(hashOf(0)),
    ];
    await until(() => music.exported.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    release([0]);
    expect((await Future.wait(asks)).toSet(), {playback.cachePath(id(0))});
    expect(music.exported, [id(0)]);
  });

  test('background copies run two at a time at most', () async {
    for (var i = 0; i < 6; i++) {
      await matched(i);
    }
    hold([0, 1, 2, 3, 4, 5]);
    final ahead = playback.aheadResolver(noFile);
    final all = [for (var i = 0; i < 4; i++) ahead(hashOf(i))];
    unawaited(playback.warm([hashOf(4), hashOf(5)]));
    await until(() => music.copying == 2);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(music.exported, hasLength(2));
    release([0, 1, 2, 3, 4, 5]);
    await Future.wait(all);
    await until(() => music.exported.length == 6 && music.copying == 0);
    expect(music.mostAtOnce, 2);
    expect(music.exported.toSet(), {for (var i = 0; i < 6; i++) id(i)});
    expect(music.exported, hasLength(6));
  });

  test('the copies used last are kept, up to the size allowed', () async {
    final resolve = playback.resolver(noFile);
    for (var i = 0; i < 5; i++) {
      await matched(i);
      final path = (await resolve(hashOf(i)))!;
      // Older and older, in play order.
      await File(path).setLastModified(DateTime(2020, 1, 1, 0, i));
    }
    final left = Directory(cacheDir())
        .listSync()
        .map((e) => p.basename(e.path))
        .toSet();
    expect(left, {'102.m4a', '103.m4a', '104.m4a'});
    // A copy that went away is made again.
    expect(await resolve(hashOf(0)), playback.cachePath(id(0)));
    expect(music.exported.where((e) => e == id(0)), hasLength(2));
  });

  test('the player plays a matched track from its copy', () async {
    final t = await matched(0);
    final engine = FakeEngine();
    final player = PlayerService(
        repo: repo,
        engine: engine,
        resolvePath: playback.resolver(noFile),
        resolvePaths: playback.batchResolver(noFiles));
    final gone = await repo.createTrack(NewTrack(
        contentHash: hashOf(9), title: 'X', fileExt: 'mp3', fileSize: 1));
    final missing = <List<String>>[];
    player.missing.listen(missing.add);
    await player.playTracks([t.id, gone.id]);
    expect(engine.paths, [playback.cachePath(id(0))]);
    expect(missing, [
      [gone.id]
    ]);
    await idle();
    await player.dispose();
  });

  group('the player', () {
    late FakeEngine engine;
    late PlayerService player;
    late List<String> ids;

    setUp(() async {
      playback = DeviceLibraryPlayback(library: lib, cacheDir: cacheDir());
      ids = [for (var i = 0; i < 5; i++) (await matched(i)).id];
      engine = FakeEngine();
      player = PlayerService(
          repo: repo,
          engine: engine,
          resolvePath: playback.resolver(noFile),
          resolvePaths: playback.batchResolver(noFiles),
          resolveAhead: playback.aheadResolver(noFile),
          warm: (h) => unawaited(playback.warm(h)));
    });
    tearDown(() async {
      await idle();
      await player.dispose();
    });

    test('starts once the song it starts on is copied, not the others',
        () async {
      hold([0, 2, 3, 4]);
      await player.playTracks(ids, start: 1);
      expect(engine.index, 1);
      expect(engine.paths[1], playback.cachePath(id(1)));
      expect(File(engine.paths[1]).existsSync(), isTrue);
      expect(music.exported.first, id(1));
      for (final i in [0, 2, 3, 4]) {
        expect(copied(i), isFalse);
      }
    });

    test('the next and the previous songs are copied as one plays, so a '
        'skip waits for nothing', () async {
      await player.playTracks(ids, start: 2);
      await until(() => copied(1) && copied(3),
          reason: 'next and previous copied in the background');
      final before = music.exported.length;
      await player.next();
      expect(engine.index, 3);
      await player.previous();
      expect(engine.index, 2);
      await player.previous();
      expect(engine.index, 1);
      expect(music.exported.sublist(before), isNot(contains(id(3))));
      expect(music.exported.where((e) => e == id(1)), hasLength(1));
      expect(music.exported.where((e) => e == id(3)), hasLength(1));
    });

    test('a song copied into a .mov: the engine gets its real place',
        () async {
      music.movs.add(id(1));
      await player.playTracks(ids);
      await until(() => engine.paths[1].endsWith('101.mov'),
          reason: 'the playlist follows the copy');
      expect(File(engine.paths[1]).existsSync(), isTrue);
    });
  });
}
