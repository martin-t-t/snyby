import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/loudness_service.dart';
import 'package:snyby/player/even_volume.dart';
import 'package:snyby/player/loudness.dart';

import '../download/fake_runner.dart';

/// What FFmpeg 9.1 prints at the end.
List<String> summary(String lufs, String peak) => [
      '    title           : I:  -1.0 LUFS',
      '[Parsed_ebur128_0 @ 000002a55b57ed40] Summary:',
      '',
      '  Integrated loudness:',
      '    I:         $lufs LUFS',
      '    Threshold: -33.7 LUFS',
      '',
      '  Loudness range:',
      '    LRA:         0.0 LU',
      '    Threshold:   0.0 LUFS',
      '',
      '  True peak:',
      '    Peak:      $peak dBFS',
      '[out#0/null @ 0] video:0KiB audio:86KiB',
    ];

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late FakeRunner runner;
  late EvenVolume even;
  late LoudnessService service;
  final gone = <String>{};
  var clock = 1000;

  LoudnessService build() => LoudnessService(
        repo: repo,
        evenVolume: even,
        resolvePath: (h) async => gone.contains(h) ? null : '/m/$h.mp3',
        runner: runner,
        ffmpeg: () async => 'ffmpeg',
        gap: Duration.zero,
        saveEvery: 2,
      );

  setUp(() {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'),
        deviceId: 'd', nowMillis: () => clock++);
    runner = FakeRunner();
    even = EvenVolume();
    gone.clear();
    service = build();
  });
  tearDown(() => db.close());

  Future<Track> add(String hash) => repo.createTrack(
      NewTrack(contentHash: hash, title: hash, fileExt: 'mp3', fileSize: 1));

  Future<double?> gainOf(Track t) async {
    final now = (await repo.trackById(t.id))!;
    return Loudness.parse(now.loudness, contentHash: now.contentHash)?.gainDb;
  }

  test('each song is measured once, and again when its file changes',
      () async {
    final a = await add('a');
    final b = await add('b');
    final c = await add('c');
    runner.script.addAll([
      FakeRun(stderr: summary('-8.0', '0.4')), // c: the newest first
      FakeRun(stderr: summary('-14.0', '-1.0')),
      FakeRun(stderr: summary('-18.0', '-9.0')),
    ]);
    await service.run();
    expect(await gainOf(c), -6);
    expect(await gainOf(b), 0);
    expect(await gainOf(a), 4);
    expect(runner.calls.first.arguments,
        containsAllInOrder(['-i', '/m/c.mp3', '-vn', '-f', 'null']));
    expect(service.left.value, 0);

    await service.run();
    expect(runner.calls, hasLength(3));

    await repo.replaceTrackFile(a.id,
        contentHash: 'a2', fileExt: 'flac', fileSize: 2, durationMs: 1);
    expect(await gainOf(a), isNull, reason: 'measured on another file');
    runner.script.add(FakeRun(stderr: summary('-10.0', '-1.0')));
    await service.run();
    expect(await gainOf(a), -4);
  });

  test('silence', () {
    final l = LoudnessService.parse(summary('-inf', '-inf').join('\n'), 'h')!;
    expect((l.lufs, l.peakDb, l.gainDb), (-70, -70, 0));
    expect(LoudnessService.parse('Invalid data', 'h'), isNull);
  });

  test('a song FFmpeg cannot read is not tried again; one without its file '
      'is, later', () async {
    final a = await add('a');
    await add('b');
    gone.add('a');
    runner.script
        .add(FakeRun(exitCode: 1, stderr: ['/m/b.mp3: Invalid data found']));
    await service.run();
    gone.clear();
    runner.script.add(FakeRun(stderr: summary('-9.0', '0.0')));
    service = build(); // the next start
    await service.run();
    expect(runner.calls, hasLength(2));
    expect(await gainOf(a), -5);
  });

  test('turned off: nothing is measured', () async {
    await add('a');
    even.value = false;
    await service.run();
    expect(runner.calls, isEmpty);
  });

  test('stopping keeps what was measured', () async {
    final a = await add('a');
    final b = await add('b');
    runner.script.addAll([
      FakeRun(stderr: summary('-8.0', '0.0')),
      FakeRun(hang: true),
    ]);
    service.start();
    final running = service.run();
    for (var i = 0; i < 100 && runner.calls.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await service.stop();
    await running;
    expect(await gainOf(b), -6);
    expect(await gainOf(a), isNull);
    expect(await repo.pref(LoudnessService.failedKey), isNull);
  });

  test('a disk that no longer answers is left alone', () async {
    for (final h in ['a', 'b', 'c', 'd', 'e']) {
      await add(h);
    }
    runner.script.addAll([for (var i = 0; i < 3; i++) FakeRun(hang: true)]);
    service = LoudnessService(
      repo: repo,
      evenVolume: even,
      resolvePath: (h) async => '/m/$h.mp3',
      runner: runner,
      ffmpeg: () async => 'ffmpeg',
      gap: Duration.zero,
      timeout: const Duration(milliseconds: 5),
    );
    await service.run();
    await service.run();
    expect(runner.calls, hasLength(3));
  });

  test('a song deleted meanwhile is not brought back', () async {
    final a = await add('a');
    await repo.deleteTrack(a.id);
    await repo.setLoudness({a.id: const Loudness(-8, 0, 'a')});
    final now = (await repo.trackById(a.id))!;
    expect((now.deleted, now.loudness), (true, null));
  });
}
