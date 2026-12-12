import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/ui/library/tracks_page.dart';
import 'package:snyby/ui/widgets/track_table.dart';

import 'test_services.dart';

void main() {
  testWidgets('lists, filters and plays tracks', (tester) async {
    final (s, engine) = (await tester.runAsync(() async {
      final r = await buildTestServices();
      for (final (i, title, artist) in [
        (1, 'Alpha Song', 'Ann'),
        (2, 'Beta Song', 'Bob'),
        (3, 'Gamma Tune', 'Ann'),
      ]) {
        await r.$1.repo.createTrack(NewTrack(
            contentHash: '$i' * 64, title: title, artist: artist,
            fileExt: 'mp3', fileSize: 1000));
      }
      return r;
    }))!;

    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: Scaffold(body: TracksPage()))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);
    expect(find.text('Gamma Tune'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'tune');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('Gamma Tune'), findsOneWidget);
    expect(find.text('Alpha Song'), findsNothing);

    await tester.tap(find.text('Gamma Tune'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(engine.paths, ['/fake/${'3' * 64}.mp3']);

    await disposeTestServices(tester, s);
  });
  testWidgets('phone: the sort menu orders the tracks both ways',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, _) = (await tester.runAsync(() async {
      final r = await buildTestServices();
      for (final (i, title) in [(1, 'Beta'), (2, 'Alpha'), (3, 'Gamma')]) {
        await r.$1.repo.createTrack(NewTrack(
            contentHash: '$i' * 64, title: title, artist: 'Ann',
            fileExt: 'mp3', fileSize: 1000));
      }
      return r;
    }))!;
    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: Scaffold(body: TracksPage()))));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    double y(String t) => tester.getTopLeft(find.text(t)).dy;

    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title · A to Z'));
    await tester.pumpAndSettle();
    expect(y('Alpha') < y('Beta') && y('Beta') < y('Gamma'), isTrue);

    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title · Z to A'));
    await tester.pumpAndSettle();
    expect(y('Gamma') < y('Beta') && y('Beta') < y('Alpha'), isTrue);
    await tester.runAsync(() async {
      expect(await s.repo.pref(TracksSortPref.prefKey), 'title:desc');
    });

    // Kept: the tab opens again in the same order.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: Scaffold(body: TracksPage()))));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(y('Gamma') < y('Beta') && y('Beta') < y('Alpha'), isTrue);

    await disposeTestServices(tester, s);
  });
}
