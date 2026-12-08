import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/ui/stats/stats_page.dart';

import 'test_services.dart';

void main() {
  test('listening time reads naturally', () {
    expect(formatListening(0), '0 min');
    expect(formatListening(20 * 1000), 'less than a minute');
    expect(formatListening(58 * 60 * 1000), '58 min');
    expect(formatListening((6 * 60 + 42) * 60 * 1000), '6 h 42 min');
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  for (final (name, size) in [
    ('PC', const Size(1280, 800)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('shows top songs and artists, switches period, plays ($name)',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final (s, engine) = (await tester.runAsync(() async {
        final r = await buildTestServices();
        final repo = r.$1.repo;
        final now = DateTime.now().millisecondsSinceEpoch;
        for (final (i, title, artist, plays) in [
          (1, 'Midnight City', 'M83', 3),
          (2, 'Digital Love', 'Daft Punk', 1),
        ]) {
          final t = await repo.createTrack(NewTrack(
              contentHash: '$i' * 64,
              title: title,
              artist: artist,
              album: '$artist album',
              fileExt: 'mp3',
              fileSize: 1000));
          for (var k = 0; k < plays; k++) {
            await repo.incrementPlayCount(t.id);
            await repo.recordPlay(t.id,
                playedAt: now - (k + 1) * 60000, listenedMs: 200000);
          }
        }
        return r;
      }))!;

      await tester.pumpWidget(
          scoped(s, const MaterialApp(home: StatsPage())));
      await settle(tester);

      expect(find.text('Top songs'), findsOneWidget);
      expect(find.text('Midnight City'), findsWidgets);
      expect(find.text('3 plays'), findsWidgets);
      expect(find.text('M83'), findsWidgets);
      expect(find.text('13 min'), findsWidgets); // 4 plays × 3 min 20 s
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(name == 'PC' ? 'All time' : 'All time').first);
      await settle(tester);
      expect(find.text('4'), findsWidgets);

      await tester.tap(find.text('Digital Love').first);
      await settle(tester);
      expect(engine.paths, isNotEmpty);

      await disposeTestServices(tester, s);
    });
  }

  testWidgets('nothing played yet', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(scoped(s, const MaterialApp(home: StatsPage())));
    await settle(tester);
    expect(find.text('Nothing played yet'), findsOneWidget);
    await disposeTestServices(tester, s);
  });
}
