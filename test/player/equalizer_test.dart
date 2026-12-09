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
        'volume=-6dB,'
        'equalizer=f=31:t=o:w=1:g=6,equalizer=f=62:t=o:w=1:g=5,'
        'equalizer=f=125:t=o:w=1:g=4,equalizer=f=250:t=o:w=1:g=2,'
        'equalizer=f=16000:t=o:w=1:g=-1.5');
    // Cuts only: no preamp needed.
    expect(lavfiFor([-6, -5, 0, 0, 0, 0, 0, 0, 0, 0]),
        'equalizer=f=31:t=o:w=1:g=-6,equalizer=f=62:t=o:w=1:g=-5');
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
      expect(engine.filters.last, startsWith('volume=-6dB,equalizer=f=31'));

      await eq.setEnabled(false);
      expect(engine.filters.last, isNull);
      expect(eq.state.gains.first, 6);
      await eq.setEnabled(true);
      expect(engine.filters.last, startsWith('volume=-6dB'));

      // Same filter again: not re-applied (no glitch).
      final n = engine.filters.length;
      await eq.choose('Bass boost');
      expect(engine.filters, hasLength(n));

      // Kept per device across restarts.
      final again = EqualizerService(repo, engine);
      await again.load();
      expect(again.state.enabled, isTrue);
      expect(again.state.preset, 'Bass boost');
      expect(engine.filters.last, startsWith('volume=-6dB'));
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
