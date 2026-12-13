// TEMPORARY benchmark, removed before merge: times libmpv (media_kit)
// opening and seeking a 1080p H.264 file with the episode player's old and
// new settings. Run on CI with LIBMPV (libmpv-2.dll) and BENCH_FILE set.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:snyby/anime/episode_playback.dart';

const resume = Duration(seconds: 400);

class Variant {
  const Variant(this.name, this.props,
      {required this.newStart, required this.dragFast});
  final String name;
  final Map<String, String> props;
  final bool newStart;
  final bool dragFast;
}

final variants = <Variant>[
  const Variant('old (0.8.11)', {}, newStart: false, dragFast: false),
  Variant('new', episodeMpvOptions, newStart: true, dragFast: true),
  const Variant('new start path only', {}, newStart: true, dragFast: false),
  const Variant('fast drag only', {}, newStart: false, dragFast: true),
  Variant('framedrop only', const {'hr-seek-framedrop': 'yes'},
      newStart: false, dragFast: false),
  /*Variant('new + cache-on-disk=no',
      {...episodeMpvOptions, 'cache-on-disk': 'no'},
      newStart: true, dragFast: true),
  Variant('new + cache=no', {...episodeMpvOptions, 'cache': 'no'},
      newStart: true, dragFast: true),*/
];

void out(String s) => stdout.writeln('BENCH $s');

/// Completes when mpv's `seeking` goes back to no after [act].
class Restart {
  Restart(this.player);
  final Player player;
  Completer<void>? _wait;
  int restarts = 0;

  Future<void> init() async {
    final n = player.platform! as NativePlayer;
    await n.observeProperty('seeking', (v) async {
      if (v == 'no') {
        restarts++;
        final w = _wait;
        if (w != null && !w.isCompleted) w.complete();
      }
    });
  }

  Future<int> time(Future<void> Function() act) async {
    final w = _wait = Completer<void>();
    final sw = Stopwatch()..start();
    await act();
    await w.future.timeout(const Duration(seconds: 20));
    return sw.elapsedMilliseconds;
  }
}

Future<String> prop(Player p, String name) =>
    (p.platform! as NativePlayer).getProperty(name);

Future<List<Chapter>> readChapters(NativePlayer native) async {
  final n = int.tryParse(await native.getProperty('chapter-list/count')) ?? 0;
  return [
    for (var i = 0; i < n; i++)
      Chapter(
          await native.getProperty('chapter-list/$i/title'),
          Duration(
              milliseconds: ((double.tryParse(
                              await native.getProperty('chapter-list/$i/time')) ??
                          0) *
                      1000)
                  .round())),
  ];
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 600));

Future<Map<String, int>> runOnce(Variant v, String file) async {
  final r = <String, int>{};
  final player = Player();
  final native = player.platform! as NativePlayer;
  for (final e in v.props.entries) {
    await native.setProperty(e.key, e.value);
  }
  final counts = <String, int>{
    'track': 0, 'tracks': 0, 'playing': 0, 'buffering': 0, 'position': 0
  };
  final subs = <StreamSubscription<Object?>>[
    player.stream.track.listen((_) => counts['track'] = counts['track']! + 1),
    player.stream.tracks.listen((_) => counts['tracks'] = counts['tracks']! + 1),
    player.stream.playing
        .listen((_) => counts['playing'] = counts['playing']! + 1),
    player.stream.buffering
        .listen((_) => counts['buffering'] = counts['buffering']! + 1),
    player.stream.position
        .listen((_) => counts['position'] = counts['position']! + 1),
  ];

  // ---- start: open -> playing at the resume point
  final sw = Stopwatch()..start();
  if (v.newStart) {
    final tracks = player.stream.tracks
        .firstWhere((t) => t.audio.length > 2 || t.subtitle.length > 2);
    await player.open(Media(file, start: resume), play: false);
    await tracks.timeout(const Duration(seconds: 5), onTimeout: () => const Tracks());
    r['start: tracks known'] = sw.elapsedMilliseconds;
    unawaited(readChapters(native));
    await player.play();
  } else {
    await player.open(Media(file), play: false);
    if (player.state.duration <= Duration.zero) {
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 15), onTimeout: () => Duration.zero);
    }
    r['start: length known'] = sw.elapsedMilliseconds;
    final c = Stopwatch()..start();
    await readChapters(native);
    r['start: chapters read'] = c.elapsedMilliseconds;
    await player.seek(resume);
    await player.play();
  }
  // Playing at the resume point: not seeking, not idle, time near it.
  while (true) {
    final seeking = await prop(player, 'seeking');
    final idle = await prop(player, 'core-idle');
    final t = double.tryParse(await prop(player, 'time-pos')) ?? -1;
    if (seeking == 'no' &&
        idle == 'no' &&
        t >= resume.inSeconds - 0.2 &&
        t < resume.inSeconds + 5) {
      break;
    }
    if (sw.elapsed > const Duration(seconds: 30)) {
      r['start TIMEOUT'] = 1;
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 4));
  }
  r['start: open -> playing at resume'] = sw.elapsedMilliseconds;
  out('${v.name} hwdec-current=${await prop(player, 'hwdec-current')} '
      'chapters=${await prop(player, 'chapter-list/count')} '
      'keyframe-check vcodec=${await prop(player, 'video-codec')}');

  final restart = Restart(player);
  await restart.init();
  await settle();
  counts.updateAll((_, _) => 0);

  Future<int> seekTo(Duration to) => restart.time(() => player.seek(to));
  Duration at() => player.state.position;

  r['seek absolute 300 s'] = await seekTo(const Duration(seconds: 300));
  await settle();
  r['seek +5 s'] = await seekTo(at() + const Duration(seconds: 5));
  await settle();
  r['seek -5 s'] = await seekTo(at() - const Duration(seconds: 5));
  await settle();
  r['seek +85 s'] = await seekTo(at() + const Duration(seconds: 85));
  await settle();
  r['seek -85 s'] = await seekTo(at() - const Duration(seconds: 85));
  await settle();
  r['seek absolute 700 s'] = await seekTo(const Duration(seconds: 700));
  await settle();
  r['keyframe seek +85 s'] = await restart.time(() => native.command([
        'seek',
        ((at().inMilliseconds + 85000) / 1000).toStringAsFixed(3),
        'absolute+keyframes'
      ]));
  await settle();

  // ---- a drag on the seek bar: 25 moves 16 ms apart, then let go
  final drag = DragSeeker(
    fast: (d) => native.command(
        ['seek', (d.inMilliseconds / 1000).toStringAsFixed(3), 'absolute+keyframes']),
    exact: (d) => player.seek(d),
  );
  Future<void> dragSeek(Duration d) =>
      v.dragFast ? drag.seek(d) : player.seek(d);
  final before = restart.restarts;
  drag.pointerDown();
  var to = const Duration(seconds: 100);
  for (var i = 0; i < 25; i++) {
    to = Duration(seconds: 100 + i * 20);
    unawaited(dragSeek(to));
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
  r['drag: pictures shown while dragging'] = restart.restarts - before;
  r['drag: release -> playing at target'] = await restart.time(() async {
    unawaited(dragSeek(to));
    drag.pointerUp();
  });
  r['drag: landed ms from target'] =
      ((double.parse(await prop(player, 'time-pos')) * 1000) -
              to.inMilliseconds)
          .round()
          .abs();
  await settle();

  // ---- a slow drag: 12 moves 120 ms apart
  final before2 = restart.restarts;
  drag.pointerDown();
  for (var i = 0; i < 12; i++) {
    to = Duration(seconds: 150 + i * 40);
    unawaited(dragSeek(to));
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
  r['slow drag: pictures shown while dragging (of 12)'] =
      restart.restarts - before2;
  r['slow drag: release -> playing at target'] = await restart.time(() async {
    unawaited(dragSeek(to));
    drag.pointerUp();
  });
  await settle();
  for (final e in counts.entries) {
    r['events during seeks: ${e.key}'] = e.value;
  }
  for (final s in subs) {
    await s.cancel();
  }
  await player.dispose();
  return r;
}

void main() {
  final lib = Platform.environment['LIBMPV'];
  final file = Platform.environment['BENCH_FILE'];
  test('episode player bench', () async {
    if (lib == null || file == null) {
      markTestSkipped('LIBMPV and BENCH_FILE not set');
      return;
    }
    MediaKit.ensureInitialized(libmpv: lib);
    // vo=null, ao=null, and video decoded without a VideoController.
    // ignore: invalid_use_of_visible_for_testing_member
    NativePlayer.test = true;
    final all = <String, Map<String, List<int>>>{};
    // Warm the disk cache first, then alternate the variants.
    await runOnce(variants.first, file);
    for (var rep = 0; rep < 3; rep++) {
      for (final v in variants) {
        final r = await runOnce(v, file);
        out('${v.name} #$rep $r');
        final m = all.putIfAbsent(v.name, () => {});
        for (final e in r.entries) {
          m.putIfAbsent(e.key, () => []).add(e.value);
        }
      }
    }
    for (final v in all.entries) {
      out('== ${v.key}');
      for (final e in v.value.entries) {
        final l = [...e.value]..sort();
        out('   ${e.key}: median ${l[l.length ~/ 2]}  all $l');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 40)));
}
