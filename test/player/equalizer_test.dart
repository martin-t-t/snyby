import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/equalizer.dart';

import 'player_service_test.dart' show FakeEngine;

class FilterEngine extends FakeEngine {
  final filters = <String?>[];
  @override
  Future<void> setAudioFilter(String? lavfi) async => filters.add(lavfi);
}

void main() {
  test('a curve becomes a lavfi chain; flat is no filter', () {
    expect(lavfiFor(List.filled(10, 0)), isNull);
    expect(
        lavfiFor([6, 5, 4, 2, 0, 0, 0, 0, 0, -1.5]),
        'volume=-7.2dB,'
        'equalizer=f=31:t=o:w=1:g=6,equalizer=f=62:t=o:w=1:g=5,'
        'equalizer=f=125:t=o:w=1:g=4,equalizer=f=250:t=o:w=1:g=2,'
        'equalizer=f=16000:t=o:w=1:g=-1.5');
    // Cuts only: no preamp needed.
    expect(lavfiFor([-6, -5, 0, 0, 0, 0, 0, 0, 0, 0]),
        'equalizer=f=31:t=o:w=1:g=-6,equalizer=f=62:t=o:w=1:g=-5');
  });

  test('the preamp covers neighbouring boosts that add up', () {
    double preamp(List<double> g) => double.parse(
        RegExp(r'^volume=-([\d.]+)dB,').firstMatch(lavfiFor(g)!)!.group(1)!);
    // One band alone: its own boost.
    expect(preamp([0, 0, 0, 0, 6, 0, 0, 0, 0, 0]), 6);
    // Two +12 dB bands an octave apart peak higher than 12 dB.
    expect(preamp([0, 0, 0, 12, 12, 0, 0, 0, 0, 0]), 14.6);
    // Every band at +6 dB: about +8.8 dB in between.
    expect(preamp(List.filled(10, 6)), 8.9);
    for (final p in builtInPresets.skip(1)) {
      final g = p.gains;
      final top = g.fold<double>(0, math.max);
      if (top <= 0) continue;
      expect(eqPeakGain(g), greaterThanOrEqualTo(top), reason: p.name);
      expect(preamp(g), greaterThanOrEqualTo(eqPeakGain(g)), reason: p.name);
    }
  });

  test('libmpv only gets filters its ffmpeg has; the preamp goes apart', () {
    // 0.6.1 sent `volume=` to libmpv, which has no such filter: the EQ did
    // nothing and every next song failed to open.
    for (final p in builtInPresets) {
      final (factor, chain) = splitPreamp(lavfiFor(p.gains));
      expect(factor, inInclusiveRange(0, 1), reason: p.name);
      for (final f in (chain ?? '').split(',').where((f) => f.isNotEmpty)) {
        expect(bundledAudioFilters, contains(f.split('=').first),
            reason: '${p.name}: $f');
      }
    }
    final (factor, chain) =
        splitPreamp(lavfiFor([0, 0, 0, 0, 6, 0, 0, 0, 0, 0]));
    expect(factor, closeTo(0.501, 0.001)); // -6 dB
    expect(chain, 'equalizer=f=500:t=o:w=1:g=6');
    expect(splitPreamp(null), (1, null));
    expect(splitPreamp('equalizer=f=31:t=o:w=1:g=-6'),
        (1, 'equalizer=f=31:t=o:w=1:g=-6'));
  });

  test('every built-in preset has 10 bands within ±12 dB', () {
    expect(builtInPresets.map((p) => p.name), contains('Late night'));
    for (final p in builtInPresets) {
      expect(p.gains, hasLength(10), reason: p.name);
      expect(p.gains.every((g) => g.abs() <= eqMaxGain), isTrue, reason: p.name);
    }
    expect(builtInPresets, hasLength(12));
  });

  group('service', () {
    late AppDatabase db;
    late LibraryRepository repo;
    late FilterEngine engine;

    setUp(() {
      db = AppDatabase.memory();
      repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
      engine = FilterEngine();
    });
    tearDown(() => db.close());

    Future<EqualizerService> fresh() async {
      final eq = EqualizerService(repo, FilterEngine());
      await eq.load();
      return eq;
    }

    test('off at first; applied at start and on change; off keeps the curve',
        () async {
      final eq = EqualizerService(repo, engine);
      await eq.load();
      expect(engine.filters, [null]);
      expect(eq.state.enabled, isFalse);

      await eq.choose('Bass boost');
      expect(eq.state.enabled, isTrue);
      expect(engine.filters.last, startsWith('volume=-7.2dB,equalizer=f=31'));

      await eq.setEnabled(false);
      expect(engine.filters.last, isNull);
      expect(eq.state.gains.first, 6);
      await eq.setEnabled(true);
      expect(engine.filters.last, startsWith('volume=-7.2dB'));

      // Same filter again: not re-applied (no glitch).
      final n = engine.filters.length;
      await eq.choose('Bass boost');
      expect(engine.filters, hasLength(n));

      // Kept per device across restarts.
      final again = EqualizerService(repo, engine);
      await again.load();
      expect(again.state.enabled, isTrue);
      expect(again.state.preset, 'Bass boost');
      expect(engine.filters.last, startsWith('volume=-7.2dB'));
    });

    test('moving a band makes it custom; save, rename, delete', () async {
      final eq = await fresh();
      await eq.choose('Rock');
      await eq.setGain(4, 3);
      expect(eq.state.preset, isNull);
      expect(eq.state.gains[4], 3);

      await eq.saveCustom(' My headphones ');
      expect(eq.state.preset, 'My headphones');
      expect(eq.state.custom.single.gains[4], 3);
      expect(() => eq.saveCustom('rock'), throwsA(isA<EqNameException>()));
      expect(() => eq.saveCustom('  '), throwsA(isA<EqNameException>()));

      await eq.saveCustom('Car');
      expect(() => eq.renameCustom('Car', 'my headphones'),
          throwsA(isA<EqNameException>()));
      await eq.renameCustom('My headphones', 'Studio');
      expect(eq.state.preset, 'Car'); // renaming another preset keeps this one
      expect(eq.state.custom.map((c) => c.name), ['Studio', 'Car']);

      final reloaded = await fresh();
      expect(reloaded.state.custom.map((c) => c.name), ['Studio', 'Car']);
      await reloaded.choose('Car');
      expect(reloaded.state.gains[4], 3);

      await reloaded.deleteCustom('Car');
      expect(reloaded.state.preset, isNull);
      expect(reloaded.state.gains[4], 3);
      expect(reloaded.state.custom.map((c) => c.name), ['Studio']);
    });

    test('gains are kept within ±12 dB; a broken pref starts flat', () async {
      final eq = await fresh();
      await eq.setGain(0, 40);
      expect(eq.state.gains[0], 12);
      await repo.setPref(EqualizerService.stateKey, '{broken');
      final again = await fresh();
      expect(again.state.enabled, isFalse);
      expect(again.state.lavfi, isNull);
    });

    test('a band being moved is applied once it rests, last value first',
        () async {
      final eq = EqualizerService(repo, engine);
      await eq.load();
      await eq.setEnabled(true);
      final n = engine.filters.length;
      final steps = [for (var i = 1; i <= 5; i++) eq.setGain(0, i.toDouble())];
      expect(eq.state.gains.first, 5); // the panel follows at once
      expect(engine.filters, hasLength(n)); // mpv is left alone meanwhile
      await Future.wait(steps);
      expect(engine.filters, hasLength(n + 1));
      expect(engine.filters.last, contains('equalizer=f=31:t=o:w=1:g=5'));

      // Closing right after a move still applies and saves it.
      final last = eq.setGain(1, 3);
      await eq.dispose();
      await last;
      expect(engine.filters.last, contains('equalizer=f=62:t=o:w=1:g=3'));
      final again = await fresh();
      expect(again.state.gains[1], 3);
    });

    test('the filter stays across track changes', () async {
      final eq = EqualizerService(repo, engine);
      await eq.load();
      await eq.choose('Vocal');
      final n = engine.filters.length;
      await engine.setPlaylist(['/a.mp3', '/b.mp3']);
      await engine.jump(1);
      expect(engine.filters, hasLength(n)); // mpv keeps `af` across files
    });
  });
}
