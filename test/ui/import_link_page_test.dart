import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/download/downloads.dart';
import 'package:snyby/ui/import/import_link_page.dart';

import '../import/import_service_test.dart' show TableCatalog, song;
import '../import/sources_test.dart' show FakeFetcher, fixture;
import 'test_services.dart';

void main() {
  testWidgets('a Deezer link is read, matched and reviewed', (tester) async {
    final catalog = TableCatalog({
      'The Beatles Hey Jude': [song('jude', 'Hey Jude', 'The Beatles', 431)],
      'Louis Armstrong What a Wonderful World': [
        song('world', 'What a Wonderful World', 'Louis Armstrong', 139),
      ],
      'The Moody Blues Nights In White Satin': [
        song('satin', 'Nights In White Satin', 'The Moody Blues', 266),
      ],
    });
    final fetcher = FakeFetcher({
      'https://api.deezer.com/playlist/908622995': fixture('deezer_playlist.json'),
      'https://api.deezer.com/playlist/908622995/tracks?limit=100&index=0':
          fixture('deezer_playlist_tracks_0.json'),
      'https://api.deezer.com/playlist/908622995/tracks?limit=100&index=2':
          fixture('deezer_playlist_tracks_2.json'),
    });
    final s = (await tester.runAsync(() async {
      final (base, _) = await buildTestServices();
      await base.repo.createPlaylist('En mode 60');
      return withDownloads(
          base,
          Downloads(
              repo: base.repo,
              catalog: catalog,
              fetcher: fetcher,
              mobile: true));
    }))!;

    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(scoped(
        s,
        const MaterialApp(
            home: ImportLinkPage(
                initialText: 'https://www.deezer.com/playlist/908622995'))));
    // The reading and matching pace themselves with timers on the fake
    // clock; the database answers on the real one.
    for (var i = 0; i < 60 && find.text('Options').evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('IMPORT FROM DEEZER'), findsOneWidget);
    expect(find.textContaining('3 found · 1 not found'), findsOneWidget);
    expect(find.text('Hey Jude (Remastered 2015)'), findsOneWidget);
    expect(find.text('Not found'), findsOneWidget);
    expect(find.textContaining('already exists'), findsOneWidget);
    expect(find.text('Create playlist · download 3 songs'), findsOneWidget);

    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(find.text('Skipped'), findsOneWidget);

    await disposeTestServices(tester, s);
  });
}
