import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/audio_engine.dart';
import 'package:snyby/player/play_queue.dart';
import 'package:snyby/player/player_service.dart';

import 'fake_system_volume.dart';

class FakeEngine implements AudioEngine {
  final pos = StreamController<Duration>.broadcast(sync: true);
  final dur = StreamController<Duration>.broadcast(sync: true);
  final play_ = StreamController<bool>.broadcast(sync: true);
  final done = StreamController<void>.broadcast(sync: true);
  final idx = StreamController<int>.broadcast(sync: true);

  List<String> paths = [];
  int index = -1;
  Duration startedAt = Duration.zero;
  bool autoplayed = false;
  RepeatMode repeat = RepeatMode.off;
  final seeks = <Duration>[];

  @override
  Stream<Duration> get position => pos.stream;
  @override
  Stream<Duration> get duration => dur.stream;
  @override
  Stream<bool> get playing => play_.stream;
  @override
  Stream<void> get completed => done.stream;
  @override
  Stream<int> get indexChanged => idx.stream;

  @override
  Future<void> setPlaylist(List<String> filePaths,
      {int startIndex = 0, Duration start = Duration.zero, bool autoplay = true}) async {
    paths = filePaths;
    index = startIndex;
    startedAt = start;
    autoplayed = autoplay;
  }

  int updates = 0;
  @override
  Future<void> updatePlaylist(List<String> filePaths, int i) async {
    paths = filePaths;
    index = i;
    updates++;
  }

  @override
  Future<void> jump(int i) async {
    index = i;
    idx.add(i);
  }

  @override
  Future<void> play() async => play_.add(true);
  @override
  Future<void> pause() async => play_.add(false);
  var stopped = false;
  @override
  Future<void> stop() async {
    stopped = true;
    paths = [];
    play_.add(false);
  }
  @override
  Future<void> seek(Duration d) async => seeks.add(d);
  @override
  Future<void> setRepeat(RepeatMode mode) async => repeat = mode;
  @override
  Future<void> setVolume(double v) async => volumes.add(v);
  final volumes = <double>[];
  List<String?> albumKeys = [];
  @override
  Future<void> setAlbumKeys(List<String?> keys) async => albumKeys = keys;
  Map<String, double> gains = {};
  @override
  Future<void> setGains(Map<String, double> g) async => gains = g;
  @override
  Future<void> setAudioFilter(String? lavfi) async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late FakeEngine engine;
  late PlayerService player;
  late List<String> ids;
  final available = <String, String>{};

  Future<String> addTrack(String c, String title) async {
    final hash = c * 64;
    final t = await repo.createTrack(
        NewTrack(contentHash: hash, title: title, fileExt: 'mp3', fileSize: 1));
    available[hash] = '/music/$title.mp3';
    return t.id;
  }

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    engine = FakeEngine();
    available.clear();
    ids = [
      await addTrack('a', 'A'),
      await addTrack('b', 'B'),
      await addTrack('c', 'C'),
    ];
    player = PlayerService(
        repo: repo, engine: engine, resolvePath: (h) async => available[h]);
  });
  tearDown(() => db.close());

  test('playTracks loads resolved paths and starts at index', () async {
    await player.playTracks(ids, start: 1);
    expect(engine.paths, ['/music/A.mp3', '/music/B.mp3', '/music/C.mp3']);
    expect(engine.index, 1);
    expect(engine.autoplayed, isTrue);
    expect(player.state.nowPlaying!.title, 'B');
  });

  test('tracks without a local file are skipped and reported', () async {
    available.remove('b' * 64);
    final reported = <List<String>>[];
    player.missing.listen(reported.add);
    await player.playTracks(ids, start: 1); // start track is missing
    expect(engine.paths, ['/music/A.mp3', '/music/C.mp3']);
    expect(engine.index, 1); // next playable (C) takes its place
    expect(player.state.nowPlaying!.title, 'C');
    await Future<void>.delayed(Duration.zero);
    expect(reported.single, [ids[1]]);
  });

  group('a file moved while queued', () {
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('a skip to it plays it where it is now', () async {
      await player.playTracks(ids);
      available['b' * 64] = '/music/Abba/B.mp3';
      await player.next();
      expect(engine.index, 1);
      expect(engine.paths, ['/music/A.mp3', '/music/Abba/B.mp3', '/music/C.mp3']);
      await settle();
    });

    test('a pick in the queue too', () async {
      await player.playTracks(ids);
      available['c' * 64] = '/music/Abba/C.mp3';
      await player.jumpTo(2);
      expect(engine.paths[2], '/music/Abba/C.mp3');
      await settle();
    });

    test('the engine going on looks up the song after it', () async {
      await player.playTracks(ids);
      available['c' * 64] = '/music/Abba/C.mp3';
      engine.idx.add(1);
      await settle();
      expect(engine.paths[2], '/music/Abba/C.mp3');
      expect(engine.updates, 1);
      // Nothing moved: the engine is left alone.
      engine.idx.add(2);
      await settle();
      expect(engine.updates, 1);
    });

    test('a queue edit hands the engine the path of now', () async {
      await player.playTracks([ids[0], ids[1]]);
      engine.play_.add(true);
      available['b' * 64] = '/music/Abba/B.mp3';
      await player.append([ids[2]]);
      expect(engine.paths,
          ['/music/A.mp3', '/music/Abba/B.mp3', '/music/C.mp3']);
    });

    test('a reload (paused shuffle) too', () async {
      await player.playTracks(ids);
      available['a' * 64] = '/music/Abba/A.mp3';
      await player.setShuffle(true);
      expect(engine.paths[engine.index], '/music/Abba/A.mp3');
    });

    test('a file gone keeps its old path (the engine skips it)', () async {
      await player.playTracks(ids);
      available.remove('b' * 64);
      await player.next();
      expect(engine.index, 1);
      expect(engine.paths[1], '/music/B.mp3');
      await settle();
    });

    test('only the queue stays in memory', () async {
      await player.playTracks(ids);
      expect(player.queuedTrack(ids[1]), isNotNull);
      await player.playTracks([ids[0]]);
      expect(player.queuedTrack(ids[0]), isNotNull);
      expect(player.queuedTrack(ids[1]), isNull);
      expect(player.queuedTrack(ids[2]), isNull);
    });
  });

  test('engine gapless advance updates queue and nowPlaying', () async {
    await player.playTracks(ids);
    engine.idx.add(2);
    expect(player.state.queue.index, 2);
    expect(player.state.nowPlaying!.title, 'C');
  });

  test('previous restarts the track after 3 s, otherwise goes back', () async {
    await player.playTracks(ids, start: 1);
    engine.pos.add(const Duration(seconds: 10));
    await player.previous();
    expect(engine.seeks.last, Duration.zero);
    expect(engine.index, 1);
    engine.pos.add(const Duration(seconds: 1));
    await player.previous();
    expect(engine.index, 0);
  });

  test('repeat mode is forwarded to the engine', () async {
    await player.playTracks(ids);
    await player.setRepeat(RepeatMode.one);
    expect(engine.repeat, RepeatMode.one);
    expect(player.state.repeat, RepeatMode.one);
  });

  test('shuffle keeps the current track and position', () async {
    await player.playTracks(ids, start: 2);
    engine.play_.add(true);
    engine.pos.add(const Duration(seconds: 42));
    await player.setShuffle(true);
    expect(player.state.shuffle, isTrue);
    expect(player.state.queue.current, ids[2]);
    expect(engine.paths[engine.index], '/music/C.mp3');
    // Playing: the song goes on, only the playlist around it changes.
    expect(engine.updates, 1);
    // Paused: reloaded where it is.
    engine.play_.add(false);
    await player.setShuffle(false);
    expect(player.state.queue.order, ids);
    expect(engine.updates, 1);
    expect(engine.startedAt, const Duration(seconds: 42));
    expect(engine.autoplayed, isFalse);
  });

  test('a queue edit while playing does not reload the song', () async {
    await player.playTracks([ids[0], ids[1]]);
    engine.play_.add(true);
    engine.startedAt = const Duration(seconds: -1);
    engine.pos.add(const Duration(seconds: 42));
    await player.append([ids[2]]);
    await player.move(1, 2);
    await player.removeAt(2);
    expect(engine.updates, 3);
    expect(engine.startedAt, const Duration(seconds: -1)); // never reloaded
    expect(engine.paths, ['/music/A.mp3', '/music/C.mp3']);
    expect(engine.index, 0);
    expect(player.state.queue.order, [ids[0], ids[2]]);
    expect(player.state.nowPlaying!.title, 'A');
    expect(player.state.position, const Duration(seconds: 42));
  });

  Future<void> listen(int from, int to) async {
    for (var s = from; s <= to; s++) {
      engine.pos.add(Duration(seconds: s));
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  test('repeat one: each time round is a new play', () async {
    await player.playTracks([ids[0]]);
    await player.setRepeat(RepeatMode.one);
    engine.play_.add(true);
    engine.dur.add(const Duration(seconds: 60));
    await listen(0, 59);
    expect(await repo.playCount(ids[0]), 1);
    // The engine loops the file: no index change, back to 0.
    await listen(0, 35);
    expect(await repo.playCount(ids[0]), 2);
    // A seek back in the middle is not a new play.
    await listen(5, 40);
    expect(await repo.playCount(ids[0]), 2);
  });

  test('previous restarting the song is a new play', () async {
    await player.playTracks([ids[0], ids[1]]);
    engine.play_.add(true);
    engine.dur.add(const Duration(seconds: 60));
    await listen(0, 40);
    expect(await repo.playCount(ids[0]), 1);
    await player.previous();
    expect(engine.seeks.last, Duration.zero);
    await listen(0, 31);
    expect(await repo.playCount(ids[0]), 2);
  });

  test('Shuffle starts anywhere; Play plays in order; a tapped row keeps '
      'shuffle on', () async {
    final starts = <String>{};
    for (var seed = 0; seed < 12; seed++) {
      await player.playTracks(ids, shuffle: true, random: Random(seed));
      expect(player.state.shuffle, isTrue);
      expect(player.state.queue.order.toSet(), ids.toSet());
      starts.add(player.state.queue.current!);
    }
    expect(starts.length, greaterThan(1), reason: 'not always track 1');

    await player.playTracks(ids, start: 1);
    expect(player.state.shuffle, isTrue);
    expect(player.state.queue.current, ids[1]);

    await player.playTracks(ids, shuffle: false);
    expect(player.state.shuffle, isFalse);
    expect(player.state.queue.order, ids);
  });

  test('removing the last song stops playback', () async {
    await player.playTracks([ids[0]]);
    engine.play_.add(true);
    await player.removeAt(0);
    expect(engine.stopped, isTrue);
    expect(player.state.nowPlaying, isNull);
    expect(player.state.playing, isFalse);
  });

  test('a new track shows its library length at once', () async {
    final long = await repo.createTrack(const NewTrack(
        contentHash: 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd',
        title: 'D',
        fileExt: 'mp3',
        fileSize: 1,
        durationMs: 263000));
    available['d' * 64] = '/music/D.mp3';
    await player.playTracks([ids[0], long.id]);
    engine.dur.add(const Duration(seconds: 99));
    expect(player.state.duration, const Duration(seconds: 99));
    engine.idx.add(1);
    expect(player.state.duration, const Duration(milliseconds: 263000));
  });

  test('restore reloads last queue paused at the saved position', () async {
    await player.playTracks(ids, start: 2);
    engine.pos.add(const Duration(seconds: 30));
    engine.play_.add(false); // pause persists
    await Future<void>.delayed(Duration.zero);
    final engine2 = FakeEngine();
    final player2 = PlayerService(
        repo: repo, engine: engine2, resolvePath: (h) async => available[h]);
    await player2.restore();
    expect(engine2.index, 2);
    expect(engine2.autoplayed, isFalse);
    expect(engine2.startedAt, const Duration(seconds: 30));
    expect(player2.state.nowPlaying!.title, 'C');
  });

  test('playNext inserts after current', () async {
    await player.playTracks([ids[0], ids[1]]);
    await player.playNext([ids[2]]);
    expect(player.state.queue.order, [ids[0], ids[2], ids[1]]);
    expect(engine.paths, ['/music/A.mp3', '/music/C.mp3', '/music/B.mp3']);
  });

  test('playNow plays a song after the current one, keeping the queue',
      () async {
    await player.playTracks([ids[0], ids[1]]);
    await player.playNow(ids[2]);
    expect(player.state.queue.order, [ids[0], ids[2], ids[1]]);
    expect(engine.index, 1);
    await Future<void>.delayed(Duration.zero);
    expect(player.state.playing, isTrue);

    // The playing song again: the queue stays as it is.
    await player.playNow(player.state.queue.current!);
    expect(player.state.queue.order.length, 3);
  });

  test('playNow with no queue starts one', () async {
    await player.playNow(ids[1]);
    expect(player.state.queue.order, [ids[1]]);
  });

  test('volume: set, muted, saved and restored at the next start', () async {
    await player.setVolume(0.4);
    expect(engine.volumes.last, 0.4);
    await player.toggleMute();
    expect(player.muted.value, isTrue);
    expect(engine.volumes.last, 0);
    // The level is kept while muted.
    expect(player.volume.value, 0.4);

    final next = PlayerService(
        repo: repo, engine: FakeEngine(), resolvePath: (h) async => null);
    await next.restore();
    expect(next.volume.value, 0.4);
    expect(next.muted.value, isTrue);
    expect((next.engine as FakeEngine).volumes.last, 0);

    // Moving the slider unmutes.
    await next.setVolume(0.7);
    expect(next.muted.value, isFalse);
    expect((next.engine as FakeEngine).volumes.last, 0.7);
  });

  test('unmuting a volume dragged to 0 brings some back', () async {
    await player.setVolume(0);
    await player.toggleMute();
    await player.toggleMute();
    expect(player.muted.value, isFalse);
    expect(player.volume.value, 0.5);
    expect(engine.volumes.last, 0.5);
  });

  Future<void> settleAll() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('a shuffled queue comes back shuffled, its order kept', () async {
    await player.playTracks(ids);
    await player.setShuffle(true);
    final shuffled = player.state.queue.order;
    await settleAll();

    final player2 = PlayerService(
        repo: repo,
        engine: FakeEngine(),
        resolvePath: (h) async => available[h]);
    await player2.restore();
    expect(player2.state.shuffle, isTrue);
    expect(player2.state.queue.order, shuffled);
    // Shuffle off brings back the order the songs were played in.
    await player2.setShuffle(false);
    expect(player2.state.queue.order, ids);
  });

  test('a queue saved before 0.8.2 (no original order) restores in order',
      () async {
    await repo.setPref(
        'player_queue',
        jsonEncode({
          'ids': ids,
          'index': 1,
          'positionMs': 0,
          'repeat': 'off',
        }));
    await player.restore();
    expect(player.state.shuffle, isFalse);
    expect(player.state.queue.order, ids);
    expect(player.state.queue.index, 1);
  });

  test('the position is saved every 10 s while playing', () async {
    await player.playTracks(ids);
    engine.play_.add(true);
    for (var s = 1; s <= 12; s++) {
      engine.pos.add(Duration(seconds: s));
    }
    await settleAll();
    var saved = jsonDecode((await repo.pref('player_queue'))!)
        as Map<String, dynamic>;
    expect(saved['positionMs'], 10000);
    for (var s = 13; s <= 21; s++) {
      engine.pos.add(Duration(seconds: s));
    }
    await settleAll();
    saved = jsonDecode((await repo.pref('player_queue'))!)
        as Map<String, dynamic>;
    expect(saved['positionMs'], 20000);
  });

  test('a big "Play all" reads the paths in one batch, checking a few',
      () async {
    final many = [
      ...ids,
      for (final c in '0123456789'.split('')) await addTrack(c, 'N$c'),
    ];
    available.remove('5' * 64); // no copy at all
    final calls = <(Set<String>, Set<String>)>[];
    final batched = PlayerService(
        repo: repo,
        engine: engine,
        resolvePath: (h) async => throw StateError('one by one: $h'),
        resolvePaths: (hashes, {Set<String> verify = const {}}) async {
          calls.add((hashes.toSet(), verify));
          return {
            for (final h in hashes) h: ?available[h],
          };
        });
    final reported = <List<String>>[];
    batched.missing.listen(reported.add);
    await batched.playTracks(many, start: 2);
    expect(calls, hasLength(1));
    expect(calls.single.$1, hasLength(many.length));
    // Only the start song and the few after it are looked for on disk.
    expect(calls.single.$2, {'c' * 64, '0' * 64, '1' * 64, '2' * 64, '3' * 64});
    expect(engine.paths, hasLength(many.length - 1));
    expect(engine.index, 2);
    expect(batched.state.nowPlaying!.title, 'C');
    await settleAll();
    expect(reported.single, [many[8]]);
  });

  group('iPhone: the volume is the media volume', () {
    late FakeSystemVolume system;
    late PlayerService phone;

    setUp(() {
      system = FakeSystemVolume(0.4);
      phone = PlayerService(
          repo: repo,
          engine: engine,
          resolvePath: (h) async => available[h],
          systemVolume: system);
    });

    test('the player stays at 100 %; the app shows the media volume',
        () async {
      await phone.restore();
      expect(engine.volumes, [1.0]);
      expect(phone.volume.value, 0.4);
      // The volume buttons, Control Center.
      system.press(0.7);
      expect(phone.volume.value, 0.7);
      expect(phone.muted.value, isFalse);
      system.press(0);
      expect(phone.volume.value, 0);
    });

    test('the app sets the media volume, never the player', () async {
      await phone.setVolume(0.6);
      expect(system.level, 0.6);
      expect(phone.volume.value, 0.6);
      expect(engine.volumes, isEmpty);
      // The iPhone keeps it: nothing saved.
      expect(await repo.pref(PlayerService.volumeKey), isNull);
    });

    test('mute: the media volume to 0, then back', () async {
      await phone.setVolume(0.6);
      await phone.toggleMute();
      expect(system.level, 0);
      expect(phone.muted.value, isTrue);
      expect(phone.volume.value, 0.6);
      await phone.toggleMute();
      expect(system.level, 0.6);
      expect(phone.muted.value, isFalse);
      // Muted, a volume button unmutes at its level.
      await phone.toggleMute();
      system.press(0.2);
      expect(phone.muted.value, isFalse);
      expect(phone.volume.value, 0.2);
      expect(engine.volumes, isEmpty);
    });
  });
}
