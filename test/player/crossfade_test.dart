import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/crossfade.dart';
import 'package:snyby/player/play_queue.dart';

import 'player_service_test.dart' show FakeEngine;

class FakeVoice implements Voice {
  FakeVoice(this.name);
  final String name;
  final pos = StreamController<Duration>.broadcast(sync: true);
  final dur = StreamController<Duration>.broadcast(sync: true);
  final done = StreamController<void>.broadcast(sync: true);

  String? path;
  bool playing = false;
  bool stopped = false;
  double volume = 1;
  String? filter;
  final seeks = <Duration>[];

  @override
  Stream<Duration> get position => pos.stream;
  @override
  Stream<Duration> get duration => dur.stream;
  @override
  Stream<void> get completed => done.stream;

  @override
  Future<void> open(String p,
      {Duration start = Duration.zero, bool play = false}) async {
    path = p;
    stopped = false;
    playing = play;
  }

  @override
  Future<void> play() async => playing = true;
  @override
  Future<void> pause() async => playing = false;
  @override
  Future<void> stop() async {
    playing = false;
    stopped = true;
  }

  @override
  Future<void> seek(Duration d) async => seeks.add(d);
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> setAudioFilter(String? lavfi) async => filter = lavfi;
  @override
  Future<void> dispose() async {}

  /// The file reports its length and where it is.
  void at(int seconds, {int ms = 0, int length = 200}) {
    dur.add(Duration(seconds: length));
    pos.add(Duration(seconds: seconds, milliseconds: ms));
  }
}

class _NoTimer implements Timer {
  @override
  void cancel() {}
  @override
  bool get isActive => false;
  @override
  int get tick => 0;
}

Future<void> flush() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late FakeVoice a, b;
  late CrossfadeSettings settings;
  late CrossfadeEngine engine;
  late DateTime t;
  late List<int> indexes;
  late List<Duration> positions;

  setUp(() {
    a = FakeVoice('a');
    b = FakeVoice('b');
    t = DateTime(2026, 12, 9, 20);
    settings = CrossfadeSettings(seconds: 4);
    engine = CrossfadeEngine(a, b,
        settings: settings, now: () => t, periodic: (_, _) => _NoTimer());
    indexes = [];
    positions = [];
    engine.indexChanged.listen(indexes.add);
    engine.position.listen(positions.add);
  });

  Future<void> advance(int ms) async {
    t = t.add(Duration(milliseconds: ms));
    engine.tick();
    await flush();
  }

  double cosAt(double x) => math.cos(x * math.pi / 2);

  test('the next song starts 4 s before the end, with equal-power ramps',
      () async {
    await engine.setPlaylist(['1.mp3', '2.mp3', '3.mp3']);
    expect(a.path, '1.mp3');
    expect(indexes, [0]);

    a.at(195);
    await advance(50);
    expect(engine.fading, isFalse);

    a.at(196, ms: 500);
    await advance(50);
    expect(engine.fading, isTrue);
    expect(indexes, [0, 1]); // the incoming song takes over now
    expect(engine.current, same(b));
    expect(b.path, '2.mp3');
    expect(b.playing, isTrue);
    expect(b.volume, 0);

    await advance(2000);
    expect(a.volume, closeTo(cosAt(0.5), 1e-9));
    expect(b.volume, closeTo(math.sin(math.pi / 4), 1e-9));
    expect(a.volume * a.volume + b.volume * b.volume, closeTo(1, 1e-9));

    await advance(2000);
    expect(engine.fading, isFalse);
    expect(a.stopped, isTrue);
    expect(b.volume, 1);
  });

  test('the user volume multiplies with the fade', () async {
    await engine.setPlaylist(['1.mp3', '2.mp3']);
    await engine.setVolume(0.5);
    expect(a.volume, 0.5);
    a.at(197);
    await advance(50);
    await advance(2000);
    expect(a.volume, closeTo(0.5 * cosAt(0.5), 1e-9));
    expect(b.volume, closeTo(0.5 * cosAt(0.5), 1e-9));
    await advance(2000);
    expect(b.volume, 0.5);
  });

  test('songs of one album follow without a fade when kept gapless',
      () async {
    await engine.setAlbumKeys(['live', 'live', 'other']);
    await engine.setPlaylist(['1.mp3', '2.mp3', '3.mp3']);
    a.at(199);
    await advance(50);
    expect(engine.fading, isFalse);
    a.done.add(null);
    await flush();
    expect(indexes, [0, 1]);
    expect(a.path, '2.mp3');
    expect(a.playing, isTrue);

    // Album to another album: a fade.
    a.at(198);
    await advance(50);
    expect(engine.fading, isTrue);
    expect(b.path, '3.mp3');

    // With the switch off, albums fade too.
    await settings.setKeepAlbumsGapless(false);
    await engine.setAlbumKeys(['x', 'x']);
    await engine.stop();
    await engine.setPlaylist(['1.mp3', '2.mp3']);
    (engine.current as FakeVoice).at(198);
    await advance(50);
    expect(engine.fading, isTrue);
  });

  test('skip, previous and a pick fade in 0.3 s', () async {
    await engine.setPlaylist(['1.mp3', '2.mp3', '3.mp3']);
    a.at(30);
    await engine.jump(2);
    await flush();
    expect(engine.fading, isTrue);
    expect(indexes.last, 2);
    expect(b.path, '3.mp3');
    await advance(150);
    expect(a.volume, closeTo(cosAt(0.5), 1e-9));
    await advance(200);
    expect(engine.fading, isFalse);
    expect(a.stopped, isTrue);

    // Picking a song (a new playlist) while playing: the same short fade.
    await engine.setPlaylist(['9.mp3'], startIndex: 0);
    expect(engine.fading, isTrue);
    expect(a.path, '9.mp3');
    await advance(400);
    expect(engine.fading, isFalse);
    expect(b.stopped, isTrue);
  });

  test('pause during a fade pauses both; resume continues it', () async {
    await engine.setPlaylist(['1.mp3', '2.mp3']);
    a.at(197);
    await advance(50);
    await advance(1000);
    final mid = a.volume;
    await engine.pause();
    expect(a.playing, isFalse);
    expect(b.playing, isFalse);
    await advance(5000);
    expect(a.volume, mid);
    expect(engine.fading, isTrue);

    await engine.play();
    expect(a.playing, isTrue);
    expect(b.playing, isTrue);
    await advance(1000);
    expect(a.volume, closeTo(cosAt(0.5), 1e-9));
  });

  test('repeat one never fades; repeat all fades into the first song',
      () async {
    await engine.setRepeat(RepeatMode.one);
    await engine.setPlaylist(['1.mp3', '2.mp3']);
    a.at(199);
    await advance(50);
    expect(engine.fading, isFalse);
    a.done.add(null);
    await flush();
    expect(a.seeks, [Duration.zero]);
    expect(indexes, [0]);

    await engine.setRepeat(RepeatMode.all);
    await engine.jump(1);
    await advance(400);
    final last = engine.current as FakeVoice;
    last.at(198);
    await advance(50);
    expect(engine.fading, isTrue);
    expect(indexes.last, 0);
  });

  test('the end of the queue: completed, not playing', () async {
    final done = <void>[];
    final playing = <bool>[];
    engine.completed.listen(done.add);
    engine.playing.listen(playing.add);
    await engine.setPlaylist(['1.mp3']);
    a.at(199);
    await advance(50);
    expect(engine.fading, isFalse);
    a.done.add(null);
    await flush();
    expect(done, hasLength(1));
    expect(playing.last, isFalse);
  });

  test('a song shorter than twice the crossfade fades in half its length',
      () async {
    settings.seconds = 12;
    await engine.setPlaylist(['short.mp3', '2.mp3']);
    a.at(2, ms: 900, length: 6);
    await advance(50);
    expect(engine.fading, isFalse);
    a.at(3, ms: 100, length: 6);
    await advance(50);
    expect(engine.fading, isTrue);
    await advance(1500);
    expect(a.volume, closeTo(cosAt(0.5), 1e-9));
    await advance(1500);
    expect(engine.fading, isFalse);
  });

  test('the outgoing song no longer reports its position', () async {
    await engine.setPlaylist(['1.mp3', '2.mp3']);
    a.at(197);
    await advance(50);
    positions.clear();
    a.pos.add(const Duration(seconds: 198));
    b.pos.add(const Duration(seconds: 1));
    await flush();
    expect(positions, [const Duration(seconds: 1)]);
  });

  test('off: no fade at all, songs follow on completion', () async {
    settings.seconds = 0;
    await engine.setPlaylist(['1.mp3', '2.mp3']);
    a.at(199, ms: 900);
    await advance(50);
    expect(engine.fading, isFalse);
  });

  test('the EQ filter goes to both voices', () async {
    await engine.setAudioFilter('equalizer=f=31:t=o:w=1:g=3');
    expect(a.filter, b.filter);
    expect(a.filter, isNotNull);
  });

  group('switching engine', () {
    test('crossfade off plays gapless; turned on, the next song fades',
        () async {
      settings.seconds = 0;
      final gapless = FakeEngine();
      final sw = SwitchingEngine(
          gapless: gapless, crossfade: engine, settings: settings);
      final seen = <int>[];
      sw.indexChanged.listen(seen.add);

      await sw.setPlaylist(['1.mp3', '2.mp3', '3.mp3']);
      expect(gapless.paths, ['1.mp3', '2.mp3', '3.mp3']);
      expect(sw.active, same(gapless));
      expect(a.path, isNull);

      await settings.setSeconds(5);
      // The gapless player moves on to song 2: from there on, crossfade.
      gapless.idx.add(1);
      await flush();
      expect(seen, [1]);
      expect(sw.active, same(engine));
      expect(a.path, '2.mp3');
      expect(engine.index, 1);

      // Turned off again: the next song is gapless again.
      await settings.setSeconds(0);
      a.at(199);
      a.done.add(null);
      await flush();
      expect(sw.active, same(gapless));
      expect(gapless.index, 2);
    });
  });

  test('settings are kept per device', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    final s = CrossfadeSettings();
    await s.load(repo);
    expect(s.on, isFalse);
    expect(s.keepAlbumsGapless, isTrue);
    await s.setSeconds(30);
    await s.setKeepAlbumsGapless(false);
    final again = CrossfadeSettings();
    await again.load(repo);
    expect(again.seconds, 12);
    expect(again.keepAlbumsGapless, isFalse);
  });
}
