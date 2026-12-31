import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/anime/anime_providers.dart';
import 'package:snyby/anime/anime_themes.dart';
import 'package:snyby/video/player_item.dart';
import 'package:snyby/app/part.dart';
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/core/device_kind.dart';
import 'package:snyby/download/downloads.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/anime/anime_music_page.dart';

import '../anime/anime_themes_test.dart' show themesFixture;
import '../import/import_service_test.dart' show TableCatalog;
import 'anime_pages_test.dart' show show;
import 'test_services.dart';

void main() {
  testWidgets('openings and endings: add all, watch, search', (tester) async {
    DeviceKind.debugOs = DeviceOs.android;
    addTearDown(() => DeviceKind.debugOs = null);
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = (await tester.runAsync(() async {
      final (base, _) = await buildTestServices();
      await base.db.into(base.db.animeShows).insert(show());
      return withDownloads(
          base,
          Downloads(
              repo: base.repo,
              catalog: TableCatalog({
                'LiSA Gurenge': [
                  const CatalogSong(
                      videoId: 'gurenge____',
                      title: 'Gurenge',
                      artists: [ArtistRef('LiSA')],
                      album: AlbumRef('Gurenge', 'MPREb_g'),
                      durationMs: 238000),
                ],
              }),
              mobile: true));
    }))!;
    final opened = <String>[];
    final router = GoRouter(initialLocation: '/anime/show/1/music', routes: [
      GoRoute(
          path: '/anime/show/:id/music',
          builder: (_, _) => const AnimeMusicPage(mediaId: 1)),
      GoRoute(
          path: '/:rest(.*)',
          builder: (_, st) {
            opened.add('${st.uri}');
            return const Scaffold(body: Text('elsewhere'));
          }),
    ]);
    await tester.pumpWidget(ProviderScope(overrides: [
      servicesProvider.overrideWithValue(s),
      initialPartProvider.overrideWithValue(AppPart.anime),
      animeThemesReaderProvider.overrideWithValue(AnimeThemesReader(
          post: (_) async => themesFixture('demon_slayer'))),
    ], child: MaterialApp.router(routerConfig: router)));
    Future<void> until(Finder f) async {
      for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(f, findsWidgets);
    }

    await until(find.text('Gurenge'));
    expect(find.text('OP1'), findsOneWidget);
    expect(find.text('ED2'), findsOneWidget);
    expect(find.byTooltip('Watch'), findsNWidgets(3));
    await until(find.text('No soundtrack album found on YouTube Music.'));

    await tester.tap(find.text('Add all to Music'));
    await until(find.text('Added 1 song to “Show 1”. 2 not found.'));
    await until(find.text('Search'));
    expect(find.text('Not found'), findsNWidgets(2));
    final playlists =
        (await tester.runAsync(() => s.repo.watchPlaylists().first))!;
    expect(playlists.single.name, 'Show 1');

    // Links: the song's album, and an artist (searched for: not on YouTube
    // Music here). Each comes back by itself in this test.
    Future<void> follow(Finder link, String to) async {
      await tester.tap(link);
      await until(find.text('elsewhere'));
      expect(opened.last, to);
      router.go('/anime/show/1/music');
      await until(find.text('Gurenge'));
      // The other page has finished leaving.
      for (var i = 0; i < 20 && find.text('elsewhere').evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text('elsewhere'), findsNothing);
    }

    await follow(find.text('Gurenge'), '/search/album/MPREb_g');
    await follow(find.text('FictionJunction'), '/search?q=FictionJunction');

    await tester.tap(find.byTooltip('Watch').first);
    await until(find.text('elsewhere'));
    expect(opened.last, '/anime/play/1/theme/9139');
    // What the player compares to know it is still in front.
    expect(router.state.uri.path, const ThemeVideoItem(1, 9139).route);
    await disposeTestServices(tester, s);
  });

  testWidgets('AnimeThemes down: says so, and Retry reads again',
      (tester) async {
    final s = (await tester.runAsync(() async {
      final (base, _) = await buildTestServices();
      await base.db.into(base.db.animeShows).insert(show());
      return base;
    }))!;
    var asked = 0;
    await tester.pumpWidget(ProviderScope(overrides: [
      servicesProvider.overrideWithValue(s),
      animeThemesReaderProvider.overrideWithValue(AnimeThemesReader(
          post: (b) async => asked++ == 0
              ? throw ThemesUnavailable('AnimeThemes answered 503')
              : b.contains('filterAnimeByExternalSite')
                  ? themesFixture('unknown')
                  : '{"data":{"animeConnection":{"nodes":[]}}}')),
    ], child: const MaterialApp(home: AnimeMusicPage(mediaId: 1))));
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(find.text('AnimeThemes couldn’t be read.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await settle();
    expect(find.textContaining('lists no opening or ending'), findsOneWidget);
    // Without downloads there is nothing to add, and no soundtrack.
    expect(find.text('Add all to Music'), findsNothing);
    expect(find.text('Soundtrack'), findsNothing);
    await disposeTestServices(tester, s);
  });

  test('where each video plays, and where leaving it goes', () {
    expect(const EpisodeItem(1, 3).route, '/anime/play/1/3');
    expect(const EpisodeItem(1, 3).backTo, '/anime/show/1');
    expect(const ThemeVideoItem(1, 9).route, '/anime/play/1/theme/9');
    expect(const ThemeVideoItem(1, 9).backTo, '/anime/show/1/music');
  });
}
