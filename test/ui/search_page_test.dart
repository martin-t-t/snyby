import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/download_queue.dart';
import 'package:snyby/download/downloads.dart';
import 'package:snyby/download/youtube_downloader.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/downloads/downloads_page.dart';
import 'package:snyby/ui/library/playlists_page.dart';
import 'package:snyby/ui/search/search_page.dart';
import 'package:snyby/ui/search/search_widgets.dart';

import 'test_services.dart';

const _lucky = CatalogSong(
  videoId: 'aaaaaaaaaaa',
  title: 'Get Lucky',
  artists: [ArtistRef('Daft Punk', 'UC_dp'), ArtistRef('Pharrell')],
  album: AlbumRef('Random Access Memories', 'MPREb_ram'),
  durationMs: 369000,
);
const _crush = CatalogSong(
  videoId: 'bbbbbbbbbbb',
  title: 'Instant Crush',
  artists: [ArtistRef('Daft Punk')],
  durationMs: 337000,
);

const _himawariSong = CatalogSong(
  videoId: 'vvvvvvvvvv1',
  title: 'Yoru no Himawari',
  artists: [ArtistRef('Cecelia IsAWeeb')],
  album: AlbumRef('SubaHibi OST'),
  durationMs: 165000,
);
const _himawari = CatalogVideo(
  song: _himawariSong,
  title: 'SubaHibi OST: Yoru no Himawari',
  channel: 'Cecelia IsAWeeb',
  views: '1M views',
);
const _fullOst = CatalogVideo(
  song: CatalogSong(
    videoId: 'vvvvvvvvvv2',
    title: 'Subarashiki Hibi - Full OST',
    artists: [ArtistRef('throwaway channel')],
    durationMs: 8763000,
  ),
  title: 'Subarashiki Hibi - Full OST',
  channel: 'throwaway channel',
  views: '2.5K views',
);
const _kaikoku = CatalogSong(
  videoId: 'vvvvvvvvvv3',
  title: 'Kaikoku',
  artists: [ArtistRef('Cecelia IsAWeeb')],
  album: AlbumRef('SubaHibi OST'),
  durationMs: 135000,
);

class FakeCatalog implements Catalog {
  final queries = <String>[];
  @override
  Future<SearchResults> search(String query) async {
    queries.add(query);
    return const SearchResults(
      songs: [_lucky, _crush],
      albums: [
        CatalogAlbum(browseId: 'MPREb_x', title: 'Discovery', year: 2001),
      ],
      artists: [CatalogArtist(browseId: 'UC_dp', name: 'Daft Punk')],
      videos: [_himawari, _fullOst],
      playlists: [
        CatalogPlaylist(
            browseId: 'VLPLsuba',
            title: 'Subahibi OST',
            owner: 'Carno.39',
            views: '149K views'),
      ],
    );
  }

  @override
  Future<List<CatalogSong>> searchSongs(String query) async => [_lucky];
  @override
  Future<AlbumPage> album(String browseId) async => const AlbumPage(
      CatalogAlbum(browseId: 'MPREb_x', title: 'Discovery'), [_lucky]);
  @override
  Future<ArtistPage> artist(String browseId) async => const ArtistPage(
      artist: CatalogArtist(browseId: 'UC_dp', name: 'Daft Punk'));
  final playlists = <String>[];
  @override
  Future<PlaylistPage> playlist(String playlistId) async {
    playlists.add(playlistId);
    return const PlaylistPage('Subahibi OST', [_himawariSong, _kaikoku],
        owner: 'Carno.39', views: '149K views');
  }
}

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pump();
  // Lets sheets and dialogs finish opening.
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  late AppServices s;
  late FakeCatalog catalog;

  Future<void> setUpServices(WidgetTester tester) async {
    catalog = FakeCatalog();
    s = (await tester.runAsync(() async {
      final (base, _) = await buildTestServices();
      return withDownloads(
          base, Downloads(repo: base.repo, catalog: catalog, mobile: true));
    }))!;
  }

  testWidgets('search shows songs, albums and the top artist; "+" adds',
      (tester) async {
    await setUpServices(tester);
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SearchPage())));
    await tester.enterText(find.byType(TextField), 'daft punk');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);

    expect(catalog.queries, ['daft punk']);
    expect(find.text('Top result'), findsOneWidget);
    expect(find.text('Get Lucky'), findsOneWidget);
    expect(find.text('Discovery'), findsOneWidget);
    // The legal line is under the results.
    final page = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.textContaining('may be illegal'), 300,
        scrollable: page);
    expect(find.textContaining('may be illegal'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Top result'), -300,
        scrollable: page);
    await tester.pump();

    await tester.tap(find.byTooltip('Add').first);
    await settle(tester);
    expect(find.text('Library only'), findsOneWidget);
    expect(find.textContaining('Your PC downloads it'), findsOneWidget);
    await tester.tap(find.text('Library only'));
    await settle(tester);
    await settle(tester);

    final wanted = await tester.runAsync(() => s.repo.watchWanted().first);
    expect(wanted!.single.title, 'Get Lucky');
    expect(wanted.single.sourceKey, 'ytm:aaaaaaaaaaa');
    expect(wanted.single.artist, 'Daft Punk, Pharrell');
    expect(find.text('Waiting for a device'), findsOneWidget);

    await disposeTestServices(tester, s);
  });

  testWidgets('a song\'s artist and album open their page', (tester) async {
    await setUpServices(tester);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, _) => const SearchPage()),
      GoRoute(
          path: '/search/artist/:id',
          builder: (_, st) => Text('artist ${st.pathParameters['id']}')),
      GoRoute(
          path: '/search/album/:id',
          builder: (_, st) => Text('album ${st.pathParameters['id']}')),
    ]);
    await tester.pumpWidget(scoped(s, MaterialApp.router(routerConfig: router)));
    await tester.enterText(find.byType(TextField), 'daft punk');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);

    // Pharrell has no page: plain text, not a link.
    expect(find.widgetWithText(CreditLink, 'Pharrell'), findsNothing);
    expect(find.text('Pharrell'), findsOneWidget);

    await tester.tap(find.widgetWithText(CreditLink, 'Random Access Memories'));
    await settle(tester);
    expect(find.text('album MPREb_ram'), findsOneWidget);

    router.pop();
    await settle(tester);
    await tester.tap(find.widgetWithText(CreditLink, 'Daft Punk').first);
    await settle(tester);
    expect(find.text('artist UC_dp'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('a pasted link is offered to the import page', (tester) async {
    await setUpServices(tester);
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SearchPage())));
    await tester.enterText(
        find.byType(TextField), 'https://open.spotify.com/playlist/37i9dQ');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    expect(find.textContaining('This is a link'), findsOneWidget);
    expect(catalog.queries, isEmpty);
    await disposeTestServices(tester, s);
  });

  testWidgets('the little cross clears the search', (tester) async {
    await setUpServices(tester);
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SearchPage())));
    expect(find.byTooltip('Clear'), findsNothing);
    await tester.enterText(find.byType(TextField), 'daft punk');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    expect(find.text('Get Lucky'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty);
    expect(find.text('Get Lucky'), findsNothing);
    expect(find.byTooltip('Clear'), findsNothing);
    await disposeTestServices(tester, s);
  });

  testWidgets('the same "Search" asked again replaces what was typed',
      (tester) async {
    await setUpServices(tester);
    SearchPage ask(String nonce) =>
        SearchPage(initialQuery: 'daft punk', nonce: nonce);
    final page = ValueNotifier(ask('1'));
    addTearDown(page.dispose);
    await tester.pumpWidget(scoped(
        s,
        MaterialApp(
            home: ValueListenableBuilder<SearchPage>(
                valueListenable: page, builder: (_, p, _) => p))));
    await settle(tester);
    String typed() =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;
    expect(typed(), 'daft punk');

    await tester.enterText(find.byType(TextField), 'justice');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    expect(typed(), 'justice');

    // Downloads › Not found › Search, for the same song again.
    page.value = ask('2');
    await tester.pump();
    await settle(tester);
    expect(typed(), 'daft punk');

    // A rebuild without a new ask keeps what is typed.
    await tester.enterText(find.byType(TextField), 'justice');
    page.value = ask('2');
    await tester.pump();
    expect(typed(), 'justice');
    await disposeTestServices(tester, s);
  });

  testWidgets('a playlist that isn\'t there says so, with the way back',
      (tester) async {
    await setUpServices(tester);
    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: PlaylistDetailPage(playlistId: 'gone'))));
    await settle(tester);
    expect(find.text('This playlist isn’t here any more.'), findsOneWidget);
    expect(find.text('Playlists'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('a pending playlist item is greyed with its state',
      (tester) async {
    await setUpServices(tester);
    final pl = (await tester.runAsync(() async {
      final pl = await s.repo.createPlaylist('Mix');
      await s.downloads!.add(_lucky, playlistId: pl.id);
      return pl;
    }))!;
    await tester.pumpWidget(scoped(s,
        MaterialApp(home: PlaylistDetailPage(playlistId: pl.id))));
    await settle(tester);
    expect(find.text('Get Lucky'), findsOneWidget);
    expect(find.text('Daft Punk, Pharrell · Waiting for a device'), findsOneWidget);
    expect(find.textContaining('1 not downloaded yet'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('Downloads lists waiting and not-found songs', (tester) async {
    await setUpServices(tester);
    await tester.runAsync(() async {
      await s.downloads!.add(_lucky);
      final w = await s.downloads!.repo.addWanted(const NewWanted(
          sourceKey: 'ytm:bbbbbbbbbbb', title: 'Instant Crush'));
      await s.repo.setWantedState(w.id, WantedState.notFound);
    });
    await tester.pumpWidget(scoped(s, const MaterialApp(home: DownloadsPage())));
    await settle(tester);
    expect(find.text('Waiting for a device'), findsWidgets);
    expect(find.text('Get Lucky'), findsOneWidget);
    expect(find.text('Not found'), findsWidgets);
    expect(find.text('Instant Crush'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('the pause banner shows what yt-dlp actually said',
      (tester) async {
    await setUpServices(tester);
    Future<void> show(QueueState state) async {
      // A fresh scope each time: overrides are read once per container.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(ProviderScope(overrides: [
        servicesProvider.overrideWithValue(s),
        queueStateProvider.overrideWith((ref) => Stream.value(state)),
      ], child: const MaterialApp(home: DownloadsPage())));
      await settle(tester);
    }

    const bot = "ERROR: [youtube] khnokW3Mw24: Sign in to confirm you're "
        'not a bot.';
    await show(QueueState(
        pausedUntil: DateTime.now().add(const Duration(minutes: 2)),
        pausedFor: DownloadErrorKind.botCheck,
        reason: bot));
    expect(find.textContaining('YouTube asked SnyBy to slow down'),
        findsOneWidget);
    expect(find.text(bot), findsOneWidget);

    await show(QueueState(
        pausedUntil: DateTime.now().add(const Duration(minutes: 1)),
        pausedFor: DownloadErrorKind.network,
        reason: 'ERROR: Unable to download webpage: getaddrinfo failed'));
    expect(find.textContaining('slow down'), findsNothing);
    expect(find.textContaining('Could not reach YouTube'), findsOneWidget);
    expect(find.text('ERROR: Unable to download webpage: getaddrinfo failed'),
        findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('filters: videos and playlists, after songs under All',
      (tester) async {
    await setUpServices(tester);
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SearchPage())));
    await tester.enterText(find.byType(TextField), 'subarashiki hibi ost');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);

    for (final f in ['All', 'Songs', 'Videos', 'Playlists', 'Albums', 'Artists']) {
      expect(find.widgetWithText(ChoiceChip, f), findsOneWidget, reason: f);
    }
    // All: songs, then videos, then playlists.
    expect(find.text('Videos'), findsNWidgets(2)); // chip and section
    expect(find.text('YouTube uploads: soundtracks often live here'),
        findsOneWidget);
    expect(find.text('SubaHibi OST: Yoru no Himawari'), findsOneWidget);
    expect(find.text('Cecelia IsAWeeb · 1M views'), findsOneWidget);
    expect(find.text('Subahibi OST'), findsOneWidget);
    expect(find.text('Carno.39 · 149K views'), findsOneWidget);
    final y = tester.getTopLeft;
    expect(y(find.text('Get Lucky')).dy,
        lessThan(y(find.text('SubaHibi OST: Yoru no Himawari')).dy));
    expect(y(find.text('SubaHibi OST: Yoru no Himawari')).dy,
        lessThan(y(find.text('Subahibi OST')).dy));

    // Videos only: the long one is marked.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Videos'));
    await tester.pump();
    expect(find.text('Get Lucky'), findsNothing);
    expect(find.text('Subahibi OST'), findsNothing);
    expect(find.text('Subarashiki Hibi - Full OST'), findsOneWidget);
    expect(find.text('Whole album in one file'), findsOneWidget);

    // Downloaded like a song, with the tags cleaned from its title.
    await tester.tap(find.byTooltip('Download').first);
    await settle(tester);
    await tester.tap(find.text('Library only'));
    await settle(tester);
    await settle(tester);
    final wanted = await tester.runAsync(() => s.repo.watchWanted().first);
    expect(wanted!.single.sourceKey, 'ytm:vvvvvvvvvv1');
    expect(wanted.single.title, 'Yoru no Himawari');
    expect(wanted.single.album, 'SubaHibi OST');
    expect(wanted.single.artist, 'Cecelia IsAWeeb');

    // Playlists only.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Playlists'));
    await tester.pump();
    expect(find.text('Subahibi OST'), findsOneWidget);
    expect(find.text('SubaHibi OST: Yoru no Himawari'), findsNothing);
    await disposeTestServices(tester, s);
  });

  testWidgets('a playlist opens its page; "Save to library" makes a playlist',
      (tester) async {
    await setUpServices(tester);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, _) => const SearchPage(), routes: [
        GoRoute(
            path: 'search/playlist/:id',
            builder: (_, st) =>
                SearchPlaylistPage(browseId: st.pathParameters['id']!)),
      ]),
    ]);
    await tester.pumpWidget(scoped(s, MaterialApp.router(routerConfig: router)));
    await tester.enterText(find.byType(TextField), 'subarashiki hibi ost');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    await tester.ensureVisible(find.text('Subahibi OST'));
    await tester.pump();
    await tester.tap(find.text('Subahibi OST'));
    await settle(tester);
    await settle(tester);

    expect(catalog.playlists, ['VLPLsuba']);
    expect(find.text('YOUTUBE PLAYLIST'), findsOneWidget);
    expect(find.text('Carno.39 · 2 songs · 149K views'), findsOneWidget);
    expect(find.text('Download playlist'), findsOneWidget);
    expect(find.text('Yoru no Himawari'), findsOneWidget);
    expect(find.text('Kaikoku'), findsOneWidget);

    await tester.tap(find.text('Save to library'));
    for (var i = 0;
        i < 20 && find.textContaining('Saved "').evaluate().isEmpty;
        i++) {
      await settle(tester);
    }
    final (playlists, wanted) = (await tester.runAsync(() async => (
          await s.repo.watchPlaylists().first,
          await s.repo.watchWanted().first,
        )))!;
    expect(playlists.single.name, 'Subahibi OST');
    expect(wanted.map((w) => w.title),
        unorderedEquals(['Yoru no Himawari', 'Kaikoku']));
    expect(wanted.map((w) => w.album), everyElement('SubaHibi OST'));
    final rows = await tester
        .runAsync(() => s.repo.watchPlaylistRows(playlists.single.id).first);
    expect(rows, hasLength(2));
    // Like an import of its link: "Update from YouTube Music" works.
    final site = await tester
        .runAsync(() => s.downloads!.imports.sourceOf(playlists.single.id));
    expect(site?.name, 'youtubeMusic');
    expect(find.textContaining('Saved "Subahibi OST"'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  test('links are told apart from words', () {
    expect(looksLikeLink('https://open.spotify.com/playlist/x'), isTrue);
    expect(looksLikeLink('open.spotify.com/album/x'), isTrue);
    expect(looksLikeLink('artist.bandcamp.com/album/x'), isTrue);
    expect(looksLikeLink('daft punk'), isFalse);
    expect(looksLikeLink('spotify:playlist:x'), isTrue);
  });
}
