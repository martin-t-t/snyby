import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/play_queue.dart';
import 'package:snyby/player/player_service.dart';
import 'package:snyby/second_screen/bridge.dart';
import 'package:snyby/second_screen/remote_state.dart';

import '../player/player_service_test.dart' show FakeEngine;

class FakeEpisode implements EpisodeRemote {
  final changes = StreamController<void>.broadcast();
  final commands = <RemoteAction>[];

  @override
  RemoteState get remoteState => const RemoteState(
      mode: RemoteMode.episode, title: 'Episode 3', subtitle: 'Show');

  @override
  Stream<void> get remoteChanges => changes.stream;

  @override
  Future<void> remoteCommand(RemoteCommand c) async => commands.add(c.action);
}

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late FakeEngine engine;
  late PlayerService player;
  late List<String> ids;
  late List<RemoteState> sent;
  late SecondScreenBridge bridge;

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    engine = FakeEngine();
    final files = <String, String>{};
    ids = [];
    for (final (c, title) in [
      ('a', 'Alpha'),
      ('b', 'Beta'),
      ('c', 'Gamma'),
    ]) {
      final t = await repo.createTrack(NewTrack(
          contentHash: c * 64,
          title: title,
          artist: 'Band',
          fileExt: 'mp3',
          fileSize: 1));
      files[c * 64] = '/music/$title.mp3';
      ids.add(t.id);
    }
    player = PlayerService(
        repo: repo, engine: engine, resolvePath: (h) async => files[h]);
    sent = [];
    bridge = SecondScreenBridge(
      player: player,
      send: (s) async => sent.add(RemoteState.decode(s)),
      coverPath: (t) async => '/covers/${t.title}.img',
      minGap: Duration.zero,
    );
  });
  tearDown(() async {
    await bridge.dispose();
    await db.close();
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

  test('nothing playing: idle', () async {
    bridge.start();
    await settle();
    expect(sent.last.mode, RemoteMode.idle);
    expect(SecondScreenBridge.current, same(bridge));
  });

  test('music: the song, what comes next, its cover', () async {
    bridge.start();
    await player.playTracks(ids);
    engine.play_.add(true); // the fake engine doesn't start by itself
    await settle();
    final s = sent.last;
    expect(s.mode, RemoteMode.music);
    expect(s.title, 'Alpha');
    expect(s.subtitle, 'Band');
    expect(s.upNext, ['Beta', 'Gamma']);
    expect(s.playing, isTrue);
    expect(s.coverPath, '/covers/Alpha.img');
  });

  test('the bottom screen is used only while something plays', () async {
    final active = <bool>[];
    var now = DateTime(2026, 12, 18, 20);
    final b = SecondScreenBridge(
      player: player,
      send: (s) async {},
      onActive: active.add,
      minGap: Duration.zero,
      keepPaused: const Duration(milliseconds: 40),
      now: () => now,
    )..start();
    await settle();
    expect(active, [false]); // nothing loaded: the screen stays the user's
    await player.playTracks(ids);
    engine.play_.add(true);
    await settle();
    expect(active, [false, true]);
    engine.play_.add(false); // paused: kept a while
    await settle();
    expect(active, [false, true]);
    now = now.add(const Duration(minutes: 1));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(active, [false, true, false]);
    engine.play_.add(true); // playing again: back
    await settle();
    expect(active, [false, true, false, true]);
    await b.dispose();
  });

  test('the same state is sent once', () async {
    bridge.start();
    await player.playTracks(ids);
    await settle();
    final n = sent.length;
    bridge.changed();
    await settle();
    expect(sent.length, n);
    await bridge.resend();
    expect(sent.length, n + 1);
  });

  test('changes close together are sent at most every minGap', () async {
    final slow = SecondScreenBridge(
      player: player,
      send: (s) async => sent.add(RemoteState.decode(s)),
      minGap: const Duration(milliseconds: 200),
    )..start();
    await player.playTracks(ids);
    final before = sent.length;
    for (var i = 0; i < 10; i++) {
      engine.pos.add(Duration(seconds: i));
    }
    await settle();
    expect(sent.length - before, lessThanOrEqualTo(1));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(sent.last.position, const Duration(seconds: 9));
    await slow.dispose();
  });

  test('music commands drive the player', () async {
    bridge.start();
    await player.playTracks(ids);
    engine.play_.add(true);
    await bridge.handle(const RemoteCommand(RemoteAction.next).encode());
    expect(player.state.nowPlaying!.title, 'Beta');
    await bridge.handle(const RemoteCommand(RemoteAction.jump, value: 0).encode());
    expect(player.state.nowPlaying!.title, 'Gamma');
    await bridge
        .handle(const RemoteCommand(RemoteAction.seek, value: 30000).encode());
    expect(engine.seeks.last, const Duration(seconds: 30));
    await bridge
        .handle(const RemoteCommand(RemoteAction.volume, value: 0.3).encode());
    expect(player.volume.value, closeTo(0.3, 1e-9));
    await bridge.handle(const RemoteCommand(RemoteAction.repeat).encode());
    expect(player.state.repeat, RepeatMode.all);
    await bridge.handle(const RemoteCommand(RemoteAction.playPause).encode());
    await settle();
    expect(player.state.playing, isFalse);
    await bridge.handle('garbage');
  });

  test('while an episode plays, it has the second screen', () async {
    bridge.start();
    await player.playTracks(ids);
    final ep = FakeEpisode();
    bridge.episode = ep;
    await settle();
    expect(sent.last.mode, RemoteMode.episode);
    expect(sent.last.title, 'Episode 3');

    await bridge.handle(const RemoteCommand(RemoteAction.seekBy, value: 10).encode());
    expect(ep.commands, [RemoteAction.seekBy]);
    expect(player.state.nowPlaying!.title, 'Alpha');

    bridge.episode = null;
    await settle();
    expect(sent.last.mode, RemoteMode.music);
  });
}
