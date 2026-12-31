import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/data/repo/auto_playlists.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/ui/library/auto_playlist_page.dart';
import 'package:snyby/ui/library/playlists_page.dart';

import 'test_services.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final (name, size) in [
    ('PC', const Size(1280, 800)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('automatic playlists come first, open and play ($name)',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, engine) = (await tester.runAsync(() async {
        final r = await buildTestServices();
        final repo = r.$1.repo;
        await repo.createPlaylist('Mine');
        for (final t in ['One', 'Two']) {
          await repo.createTrack(NewTrack(
              contentHash: t, title: t, fileExt: 'mp3', fileSize: 1));
        }
        return r;
      }))!;
      final router = GoRouter(initialLocation: '/library', routes: [
        GoRoute(
            path: '/library',
            builder: (_, _) => const Scaffold(body: PlaylistsPage()),
            routes: [
              GoRoute(
                  path: 'auto/:name',
                  builder: (_, s) => AutoPlaylistPage(
                      list: AutoPlaylist.byName(s.pathParameters['name']))),
            ]),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(
          scoped(s, MaterialApp.router(routerConfig: router)));
      await settle(tester);
      expect(find.text('Automatic'), findsNWidgets(3));
      expect(find.text('Mine'), findsWidgets);

      await tester.tap(find.text('Added recently').first);
      await settle(tester);
      expect(find.text('AUTOMATIC PLAYLIST'), findsOneWidget);
      expect(find.text('One'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('One'));
      await settle(tester);
      expect(engine.paths, hasLength(2));

      router.go('/library/auto/mostPlayed');
      await settle(tester);
      expect(find.text('No song played this month yet.'), findsOneWidget);
      router.go('/library/auto/nothing');
      await settle(tester);
      expect(find.textContaining('any more'), findsOneWidget);
      await disposeTestServices(tester, s);
    });
  }
}
