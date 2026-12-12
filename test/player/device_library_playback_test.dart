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

  /// Track i, matched to Music library song `100 + i`.
  Future<Track> matched(int i) async {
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
            matchedAt: 0));
    return t;
  }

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
    playback = DeviceLibraryPlayback(
        library: lib, cacheDir: p.join(tmp.path, 'library-cache'), keep: 3);
  });
  tearDown(() async {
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

  test('a new queue copies its first songs; the others get their place, '
      'copied when their turn comes', () async {
    for (var i = 0; i < 5; i++) {
      await matched(i);
    }
    final batch = playback.batchResolver(noFiles);
    final out = await batch([for (var i = 0; i < 5; i++) hashOf(i)],
        verify: {hashOf(2), hashOf(3), hashOf(4)});
    expect(out, {
      for (var i = 0; i < 5; i++) hashOf(i): playback.cachePath(id(i)),
    });
    // In queue order: the song that starts, and the next.
    expect(music.exported, [id(2), id(3)]);
    expect(File(playback.cachePath(id(4))).existsSync(), isFalse);
    expect(await playback.resolver(noFile)(hashOf(4)),
        playback.cachePath(id(4)));
    expect(File(playback.cachePath(id(4))).existsSync(), isTrue);
  });

  test('only the most recently played copies are kept', () async {
    final resolve = playback.resolver(noFile);
    for (var i = 0; i < 5; i++) {
      await matched(i);
      final path = (await resolve(hashOf(i)))!;
      // Older and older, in play order.
      await File(path).setLastModified(DateTime(2020, 1, 1, 0, i));
    }
    final left = Directory(p.join(tmp.path, 'library-cache'))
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
    await player.dispose();
  });
}
