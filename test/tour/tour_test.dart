// Screenshot tour: renders every screen at PC and iPhone sizes with sample
// data and writes PNGs to test/tour/goldens/, for a design review.
// Skipped unless SNYBY_TOUR is set. Run with:
//   SNYBY_TOUR=1 flutter test --update-goldens test/tour
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/anime_providers.dart';
import 'package:snyby/anime/anime_service.dart';
import 'package:snyby/anime/anime_themes.dart';
import 'package:snyby/app/app.dart';
import 'package:snyby/app/part.dart';
import 'package:snyby/app/router.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/app/theme.dart';
import 'package:snyby/core/device_kind.dart';
import 'package:snyby/core/library_location.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/downloads.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/second_screen/remote_app.dart';
import 'package:snyby/second_screen/remote_state.dart';
import 'package:snyby/ui/parts/part_picker.dart';
import 'package:snyby/ui/setup/library_setup.dart';
import 'package:snyby/ui/shell.dart';

import '../second_screen/remote_app_test.dart' show FakeLink;
import '../ui/search_page_test.dart' show FakeCatalog;
import '../ui/sync_page_test.dart' show FakeSync;
import '../ui/test_services.dart';

final _enabled = Platform.environment['SNYBY_TOUR'] != null;

Future<void> _loadFonts() async {
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      final bytes = File(f).readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await family('Inter', [
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold'])
      'assets/fonts/Inter-$w.ttf',
  ]);
  await family('Cormorant Garamond', [
    for (final w in ['Light', 'LightItalic', 'Regular', 'Italic', 'Medium'])
      'assets/fonts/CormorantGaramond-$w.ttf',
  ]);
  // Material icons come with the Flutter SDK.
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final icons = '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) await family('MaterialIcons', [icons]);
}

String _hash(int i) => i.toRadixString(16).padLeft(64, '0');

Future<void> _seed(AppServices s) async {
  final r = s.repo;
  final ids = <String>[];
  var n = 0;
  Future<String> add(String title, String artist, String album,
      {int? no, int? year, int ms = 215000, String albumArtist = ''}) async {
    final t = await r.createTrack(NewTrack(
        contentHash: _hash(++n),
        title: title,
        artist: artist,
        album: album,
        albumArtist: albumArtist,
        trackNo: no,
        year: year,
        fileExt: 'mp3',
        fileSize: 5000000,
        durationMs: ms));
    ids.add(t.id);
    return t.id;
  }

  await add('Get Lucky', 'Daft Punk, Pharrell Williams', 'Random Access Memories',
      no: 8, year: 2013, ms: 369000, albumArtist: 'Daft Punk');
  await add('Instant Crush', 'Daft Punk, Julian Casablancas',
      'Random Access Memories', no: 5, year: 2013, ms: 337000,
      albumArtist: 'Daft Punk');
  await add('Giorgio by Moroder', 'Daft Punk', 'Random Access Memories',
      no: 3, year: 2013, ms: 544000, albumArtist: 'Daft Punk');
  await add('One More Time', 'Daft Punk', 'Discovery', no: 1, year: 2001);
  await add('Digital Love', 'Daft Punk', 'Discovery', no: 3, year: 2001);
  await add('Midnight City', 'M83', "Hurry Up, We're Dreaming", no: 2, year: 2011);
  await add('Wait', 'M83', "Hurry Up, We're Dreaming", no: 4, year: 2011);
  await add(
      'A Really Long Song Title That Goes On And On (Extended Club Mix) [Remastered 2024]',
      'An Artist With A Very Long Name feat. Somebody Else',
      'An Album Title That Is Also Far Too Long For Most Screens',
      no: 1, year: 2024);
  await add('Untitled recording 03', '', '');
  await add('tagged', '', '', ms: 0);
  await add('Teardrop', 'Massive Attack', 'Mezzanine', no: 3, year: 1998);
  await add('Angel', 'Massive Attack', 'Mezzanine', no: 1, year: 1998);

  await r.setFavorite(ids[0], true);
  await r.setFavorite(ids[5], true);
  for (var i = 0; i < 7; i++) {
    await r.incrementPlayCount(ids[0]);
  }
  await r.incrementPlayCount(ids[5]);
  // Play history for the Stats page: this week, on two devices.
  final now = DateTime.now().millisecondsSinceEpoch;
  for (final (k, i) in [0, 5, 0, 3, 10, 0, 5, 1, 4, 6].indexed) {
    await r.incrementPlayCount(ids[i]);
    await r.recordPlay(ids[i],
        playedAt: now - (k + 1) * 7 * 60000, listenedMs: 200000 + k * 9000);
  }

  final road = await r.createPlaylist('Road trip');
  for (final i in [0, 3, 5, 10, 7]) {
    await r.addToPlaylist(road.id, ids[i]);
  }
  final pending = await r.addWanted(const NewWanted(
      sourceKey: 'ytm:ccccccccccc',
      title: 'Around the World',
      artist: 'Daft Punk',
      album: 'Homework',
      durationMs: 429000));
  await r.addWantedToPlaylist(road.id, pending.id);
  await r.createPlaylist('Chill evening');
  await r.createPlaylist('Empty playlist');

  final busy = await r.addWanted(const NewWanted(
      sourceKey: 'ytm:ddddddddddd',
      title: 'Harder, Better, Faster, Stronger',
      artist: 'Daft Punk',
      album: 'Discovery',
      durationMs: 224000));
  await r.setWantedState(busy.id, WantedState.downloading);
  final lost = await r.addWanted(const NewWanted(
      sourceKey: 'ytm:eeeeeeeeeee',
      title: 'Some Obscure B-Side',
      artist: 'Unknown Band',
      durationMs: 180000));
  await r.setWantedState(lost.id, WantedState.notFound);

  // Something is playing, so the player bar shows.
  await s.player.playTracks([ids[0], ids[1], ids[5]]);
}

const _sizes = {
  'pc': Size(1280, 800),
  'pcnarrow': Size(900, 680),
  'phone': Size(390, 844),
  // The AYN Thor's top screen (0.9.2).
  'thor': Size(731, 411),
};

const _routes = {
  'library_tracks': '/library',
  'album': '/library/album?name=Random%20Access%20Memories&artist=Daft%20Punk',
  'artist': '/library/artist?name=Daft%20Punk',
  'search': '/search?q=daft%20punk',
  'search_album': '/search/album/MPREb_x',
  'search_artist': '/search/artist/UC_dp',
  'search_playlist': '/search/playlist/VLPLsuba',
  'import': '/import',
  'import_link': '/import/link',
  'downloads': '/downloads',
  'sync': '/sync',
  'settings': '/settings',
  'stats': '/stats',
  'now_playing': '/now-playing',
};

/// Fictional shows for the Anime pages (as on the design canvas).
List<AniListEntry> _tourShows() {
  final now = DateTime.now().toUtc();
  AniListEntry e(int id, String en, String romaji, int progress, int? eps,
          {int? next, int inDays = 0, int ago = 0}) =>
      AniListEntry(
        mediaId: id,
        titleEnglish: en,
        titleRomaji: romaji,
        progress: progress,
        episodes: eps,
        nextEpisode: next,
        nextAiringAt: next == null ? null : now.add(Duration(days: inDays)),
        mediaStatus: next == null ? 'FINISHED' : 'RELEASING',
        listStatus: 'CURRENT',
        format: 'TV',
        season: 'FALL',
        seasonYear: 2026,
        updatedAt: now.subtract(Duration(hours: ago)),
      );
  return [
    e(900001, 'Tidewater Signal', 'Shiosai no Shingou', 5, 12,
        next: 8, inDays: 2, ago: 1),
    e(900002, 'Paper Moon Club', 'Kami no Tsuki-bu', 9, 24,
        next: 12, inDays: 5, ago: 2),
    e(900003, 'The Ninth Lantern', 'Kokonotsume no Tourou', 2, 13, ago: 3),
    e(900004, 'Saltwind Academy', 'Shiokaze Gakuen', 0, 25,
        next: 4, inDays: 6, ago: 4),
    e(900005, 'A Garden of Glass', 'Garasu no Niwa', 20, 22, ago: 5),
    e(900006, 'Orbit Bakery', 'Kidou Bakery', 11, 12,
        next: 12, inDays: 1, ago: 6),
  ];
}

void main() {
  if (!_enabled) return;

  setUpAll(_loadFonts);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  for (final MapEntry(key: sizeName, value: size) in _sizes.entries) {
    testWidgets('tour $sizeName', (tester) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      if (sizeName == 'thor') DeviceKind.debugOs = DeviceOs.android;
      addTearDown(() => DeviceKind.debugOs = null);

      final (s, sync) = (await tester.runAsync(() async {
        final (base, _) = await buildTestServices();
        final withDl = withDownloads(
            base, Downloads(repo: base.repo, catalog: FakeCatalog(),
                mobile: sizeName == 'phone'));
        final sync = FakeSync(withDl);
        await sync.peers.savePeer(
            deviceId: 'peer-iphone',
            name: "Martin's iPhone",
            certDer: Uint8List.fromList([1]),
            certFingerprint: 'a' * 64);
        final all = withSync(withDl, sync);
        await _seed(all);
        // Anime (0.7.0): fictional shows, read 3 min ago.
        final anime = AnimeRepository(all.repo);
        await anime.setUserName('kaito');
        await anime.saveWatching(_tourShows());
        await all.repo.setPref(
            AnimeService.updatedKey,
            '${DateTime.now().subtract(const Duration(minutes: 3)).millisecondsSinceEpoch}');
        // Episodes (0.7.1): one on the PC, one downloading there, one
        // waiting, one failed, and a feed.
        final eps = EpisodeRepository(all.repo);
        await eps.addEpisodeFile(
            mediaId: 900001,
            episode: 6,
            path: '/anime/Tidewater Signal - 06.mkv',
            size: 1450000000,
            source: EpisodeSource.feed);
        Future<void> req(int id, int ep, String title, RequestState st,
            {int? size, int done = 0, String? error}) async {
          final r = await eps.addRequest(
              kind: RequestKind.magnet,
              link: 'magnet:?xt=urn:btih:${'$ep' * 40}'.substring(0, 60),
              title: title,
              mediaId: id,
              episodes: [ep]);
          await eps.updateRequest(r.id,
              state: st,
              sizeBytes: size,
              doneBytes: done,
              error: error,
              runBy: st == RequestState.waiting ? null : 'peer-pc');
        }
        await req(900002, 10, '[Lanterns] Kami no Tsuki-bu - 10 (1080p).mkv',
            RequestState.downloading,
            size: 1400000000, done: 560000000);
        await req(900006, 12, '[Lanterns] Kidou Bakery - 12 (1080p).mkv',
            RequestState.waiting);
        await req(900004, 1, '[Other] Shiokaze Gakuen - 01 (720p).mkv',
            RequestState.failed,
            error: 'No peers after 10 minutes.');
        final feed = await eps.addFeed('Lanterns', 'https://example.org/rss');
        await eps.feedChecked(feed.id, matches: 3);
        return (all, sync);
      }))!;

      final router = buildRouter();
      await tester.pumpWidget(ProviderScope(overrides: [
        servicesProvider.overrideWithValue(s),
        // Openings and endings: a saved answer, no network.
        animeThemesReaderProvider.overrideWithValue(AnimeThemesReader(
            post: (_) async =>
                File('test/fixtures/anime_themes/demon_slayer.json')
                    .readAsStringSync())),
      ], child: SnyByApp(router: router)));
      await settle(tester);

      Future<void> shot(String name) async {
        await settle(tester);
        await expectLater(find.byType(SnyByApp),
            matchesGoldenFile('goldens/${sizeName}_$name.png'));
      }

      for (final MapEntry(key: name, value: route) in _routes.entries) {
        router.go(route);
        await shot(name);
      }

      // Library tabs.
      router.go('/library');
      await settle(tester);
      for (final tab in ['Albums', 'Artists', 'Playlists']) {
        final f = find.text(tab);
        if (f.evaluate().isEmpty) continue;
        await tester.tap(f.first);
        await shot('library_${tab.toLowerCase()}');
      }
      // The song menu ("⋯") on the Tracks tab.
      await tester.tap(find.text('Tracks').first);
      await settle(tester);
      final more = find.byTooltip('More actions');
      if (more.evaluate().isNotEmpty) {
        await tester.tap(more.first);
        await shot('track_menu');
        await tester.tapAt(const Offset(5, 5));
        await settle(tester);
      }

      // A playlist with a song still downloading.
      final road = (await tester.runAsync(() => s.repo.watchPlaylists().first))!
          .firstWhere((p) => p.name == 'Road trip');
      router.go('/library/playlist/${road.id}');
      await shot('playlist');

      // Search with nothing typed yet.
      router.go('/search');
      await shot('search_empty');

      // Anime (0.7.0): the shows were saved with the rest; no network.
      ProviderScope.containerOf(tester.element(find.byType(Shell)))
          .read(partProvider.notifier)
          .choose(AppPart.anime);
      router.go('/anime');
      await shot('anime_watching');
      router.go('/anime/show/900001');
      await shot('anime_show');
      router.go('/anime/show/900001/music');
      await shot('anime_music');
      // Episodes (0.7.1).
      router.go('/anime/show/900002');
      await shot('anime_show_downloading');
      router.go('/anime/downloads');
      await shot('anime_downloads');
      router.go('/settings');
      await shot('anime_settings');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() async {
        await sync.close();
        await s.player.dispose();
        await s.db.close();
      });
    });
  }

  testWidgets('tour second screen', (tester) async {
    tester.view.physicalSize = const Size(1240, 1080);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final cover = File('ios/Runner/Assets.xcassets/AppIcon.appiconset/'
            'Icon-App-1024x1024@1x.png')
        .absolute
        .path;
    final states = {
      'music': RemoteState(
        mode: RemoteMode.music,
        title: 'Harbour Lights at Dawn',
        subtitle: 'The Lanterns · Tidewater',
        coverPath: cover,
        position: const Duration(minutes: 1, seconds: 12),
        duration: const Duration(minutes: 4, seconds: 5),
        volume: .6,
        shuffle: true,
        upNext: const ['Paper Moon', 'Saltwind', 'Glass Garden', 'Orbit', 'Nine'],
      ),
      'episode': RemoteState(
        mode: RemoteMode.episode,
        title: 'Episode 7',
        subtitle: 'Tidewater Signal',
        coverPath: cover,
        position: const Duration(minutes: 8),
        duration: const Duration(minutes: 24),
        audio: const [
          RemoteOption('1', 'Japanese', selected: true),
          RemoteOption('2', 'English'),
        ],
        subtitles: const [
          RemoteOption('no', 'Off'),
          RemoteOption('3', 'English', selected: true),
          RemoteOption('4', 'French'),
        ],
        hasNext: true,
      ),
      'idle': const RemoteState(),
    };
    for (final MapEntry(key: name, value: state) in states.entries) {
      for (var dim = 0; dim < 3; dim++) {
        if (dim > 0 && name != 'episode') continue;
        final link = FakeLink()..dimmed = dim;
        await tester.pumpWidget(
            SecondScreenApp(key: ValueKey('$name$dim'), link: link));
        link.controller.add(state);
        await settle(tester);
        await expectLater(find.byType(SecondScreenApp),
            matchesGoldenFile('goldens/second_${name}_$dim.png'));
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tour first start', (tester) async {
    for (final MapEntry(key: sizeName, value: size) in _sizes.entries) {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      final tmp = Directory.systemTemp.createTempSync('snyby_tour_');
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildUltravioletTheme(),
        home: LibrarySetupPage(
          location: LibraryLocation(tmp.path),
          initial: const LibrarySetting(),
          onDone: () {},
        ),
      ));
      await settle(tester);
      await expectLater(find.byType(LibrarySetupPage),
          matchesGoldenFile('goldens/${sizeName}_first_start.png'));

      // Then the part picker (0.7.0).
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildUltravioletTheme(),
          home: const PartPickerPage(),
        ),
      ));
      await settle(tester);
      await expectLater(find.byType(PartPickerPage),
          matchesGoldenFile('goldens/${sizeName}_parts.png'));

      // Pointing at Anime lifts its circle and lights its name.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('anime')));
      await settle(tester);
      await expectLater(find.byType(PartPickerPage),
          matchesGoldenFile('goldens/${sizeName}_parts_hover.png'));
      await mouse.removePointer();
      await settle(tester);
    }
    tester.view.reset();
  });
}
