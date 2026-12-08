import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/ui/library/edit_tags_page.dart';

import 'test_services.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  Future<List<Track>> seed(AppServices s) async => [
        for (final (i, title, year) in [(1, 'Aerodynamic', 2001), (2, 'Digital Love', 2000)])
          await s.repo.createTrack(NewTrack(
              contentHash: '$i' * 64,
              title: title,
              artist: 'Daft Punk',
              album: 'Discovry',
              year: year,
              fileExt: 'mp3',
              fileSize: 1000)),
      ];

  testWidgets('edits one song', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    final tracks = (await tester.runAsync(() => seed(s)))!;
    await tester.pumpWidget(scoped(
        s, MaterialApp(home: EditTagsPage(tracks: [tracks.first]))));
    await settle(tester);

    await tester.enterText(find.widgetWithText(TextField, 'Aerodynamic'), 'Aerodynamite');
    await tester.enterText(find.widgetWithText(TextField, '2001'), 'soon');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('Year must be a number.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'soon'), '2002');
    await tester.tap(find.text('Save'));
    await settle(tester);
    final t = (await tester.runAsync(() => s.repo.trackById(tracks.first.id)))!;
    expect(t.title, 'Aerodynamite');
    expect(t.year, 2002);
    await disposeTestServices(tester, s);
  });

  for (final (name, size) in [('PC', const Size(1280, 800)), ('phone', const Size(390, 844))]) {
    testWidgets('edits an album at once, leaving mixed fields ($name)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, _) = (await tester.runAsync(buildTestServices))!;
      final tracks = (await tester.runAsync(() => seed(s)))!;
      await tester.pumpWidget(
          scoped(s, MaterialApp(home: EditTagsPage(tracks: tracks))));
      await settle(tester);

      expect(find.text('Edit 2 songs'), findsOneWidget);
      expect(find.text('(several values)'), findsOneWidget); // Year
      expect(find.text('Title'), findsNothing);
      await tester.enterText(find.widgetWithText(TextField, 'Discovry'), 'Discovery');
      await tester.tap(find.text('Save 2 songs'));
      await settle(tester);
      expect(tester.takeException(), isNull);

      final after = (await tester.runAsync(() async => [
            for (final t in tracks) (await s.repo.trackById(t.id))!
          ]))!;
      expect(after.map((t) => t.album), ['Discovery', 'Discovery']);
      expect(after.map((t) => t.year), [2001, 2000]);
      await disposeTestServices(tester, s);
    });
  }
}
