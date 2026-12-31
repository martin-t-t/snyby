import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/even_volume.dart';
import 'package:snyby/player/loudness.dart';
import 'package:snyby/player/player_service.dart';

import 'player_service_test.dart' show FakeEngine;

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late FakeEngine engine;
  late EvenVolume even;
  late PlayerService player;
  late List<String> ids;

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    engine = FakeEngine();
    even = EvenVolume();
    await even.load(repo);
    ids = [
      for (final h in ['a', 'b', 'c'])
        (await repo.createTrack(NewTrack(
                contentHash: h, title: h, fileExt: 'mp3', fileSize: 1)))
            .id,
    ];
    await repo.setLoudness({
      ids[0]: const Loudness(-8, 0, 'a'),
      ids[1]: const Loudness(-18, -9, 'b'),
    });
    player = PlayerService(
        repo: repo,
        engine: engine,
        resolvePath: (h) async => '/$h.mp3',
        evenVolume: even);
  });
  tearDown(() async {
    await player.dispose();
    await db.close();
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  test('each song plays with its own gain', () async {
    await player.playTracks(ids);
    expect(engine.gains, {'/a.mp3': -6, '/b.mp3': 4, '/c.mp3': 0});
  });

  test('off, then on again: at once, and kept for the next start', () async {
    await player.playTracks(ids);
    await even.set(false);
    await settle();
    expect(engine.gains, isEmpty);
    final again = EvenVolume();
    await again.load(repo);
    expect(again.value, isFalse);
    await even.set(true);
    await settle();
    expect(engine.gains['/a.mp3'], -6);
  });

  test('a song measured while it waits in the queue', () async {
    await player.playTracks(ids);
    await settle();
    await repo.setLoudness({ids[2]: const Loudness(-10, 0, 'c')});
    engine.idx.add(1); // the next song starts
    await settle();
    expect(engine.gains['/c.mp3'], -4);
  });
}
