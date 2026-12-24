import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/ui/stats/stats_page.dart';
import 'package:snyby/ui/widgets/uv_widgets.dart' show UvCard;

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

      await tester.tap(find.text('All time').first);
      await tester.pump();
      // The numbers shown stay until the new ones are there.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Top songs'), findsOneWidget);
      await settle(tester);
      expect(find.text('4'), findsWidgets);

      await tester.tap(find.text('Digital Love').first);
      await settle(tester);
      expect(engine.paths, isNotEmpty);

      await disposeTestServices(tester, s);
    });
  }

  testWidgets('large text: the top albums fit; no link to an empty artist',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (s, _) = (await tester.runAsync(() async {
      final r = await buildTestServices();
      final repo = r.$1.repo;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final (i, title, artist, albumArtist) in [
        (1, 'Midnight City', 'M83', ''),
        (2, 'One Hit', 'Someone', 'Various Artists'),
      ]) {
        final t = await repo.createTrack(NewTrack(
            contentHash: '$i' * 64,
            title: title,
            artist: artist,
            album: '$title album',
            albumArtist: albumArtist,
            fileExt: 'mp3',
            fileSize: 1000));
        await repo.incrementPlayCount(t.id);
        await repo.recordPlay(t.id, playedAt: now - 60000, listenedMs: 200000);
      }
      return r;
    }))!;

    await tester.pumpWidget(scoped(
        s,
        MaterialApp(
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2.5)),
                child: child!),
            home: const StatsPage())));
    await settle(tester);

    expect(find.text('Top albums'), findsOneWidget);
    expect(find.text('Midnight City album'), findsOneWidget);
    expect(tester.takeException(), isNull);

    InkWell row(String name) => tester.widget<InkWell>(find
        .ancestor(of: find.text(name), matching: find.byType(InkWell))
        .first);
    expect(row('M83').onTap, isNotNull);
    expect(row('Various Artists').onTap, isNull);

    await disposeTestServices(tester, s);
  });

  testWidgets('an artist opens over Stats; back returns to Stats',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (s, _) = (await tester.runAsync(() async {
      final r = await buildTestServices();
      final repo = r.$1.repo;
      final t = await repo.createTrack(NewTrack(
          contentHash: '1' * 64,
          title: 'Midnight City',
          artist: 'M83',
          album: 'Hurry Up',
          fileExt: 'mp3',
          fileSize: 1000));
      await repo.incrementPlayCount(t.id);
      await repo.recordPlay(t.id,
          playedAt: DateTime.now().millisecondsSinceEpoch - 60000,
          listenedMs: 200000);
      return r;
    }))!;

    final router = GoRouter(initialLocation: '/stats', routes: [
      GoRoute(
        path: '/stats',
        builder: (_, _) => const StatsPage(),
        routes: [
          GoRoute(
              path: 'artist',
              builder: (_, st) =>
                  Text('artist ${st.uri.queryParameters['name']}')),
          GoRoute(
              path: 'album',
              builder: (_, st) =>
                  Text('album ${st.uri.queryParameters['name']}')),
        ],
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(
        scoped(s, MaterialApp.router(routerConfig: router)));
    await settle(tester);

    // M83 in Top artists (it is also under its song in Top songs).
    final artists = find
        .ancestor(of: find.text('Top artists'), matching: find.byType(UvCard))
        .first;
    final link = tester.widget<InkWell>(find
        .ancestor(
            of: find.descendant(of: artists, matching: find.text('M83')),
            matching: find.byType(InkWell))
        .first);
    link.onTap!();
    await settle(tester);
    expect(find.text('artist M83'), findsOneWidget);
    expect(router.canPop(), isTrue);

    router.pop();
    await settle(tester);
    expect(find.text('Top artists'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('a song tapped plays inside the queue; a deleted one is no link',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (s, ids) = (await tester.runAsync(() async {
      final r = await buildTestServices();
      final repo = r.$1.repo;
      final now = DateTime.now().millisecondsSinceEpoch;
      final ids = <String>[];
      for (final (i, title) in ['One', 'Two', 'Gone'].indexed) {
        final t = await repo.createTrack(NewTrack(
            contentHash: '${i + 1}' * 64,
            title: title,
            artist: 'Artist $i',
            fileExt: 'mp3',
            fileSize: 1000));
        ids.add(t.id);
        await repo.incrementPlayCount(t.id);
        await repo.recordPlay(t.id, playedAt: now - 1000, listenedMs: 200000);
      }
      await repo.deleteTrack(ids[2]);
      await r.$1.player.playTracks([ids[0]], shuffle: false);
      return (r.$1, ids);
    }))!;

    await tester.pumpWidget(scoped(s, const MaterialApp(home: StatsPage())));
    await settle(tester);

    InkWell row(String card, String title) {
      final inCard = find
          .ancestor(of: find.text(card), matching: find.byType(UvCard))
          .first;
      return tester.widget<InkWell>(find
          .ancestor(
              of: find.descendant(of: inCard, matching: find.text(title)),
              matching: find.byType(InkWell))
          .first);
    }

    expect(row('Top songs', 'Gone').onTap, isNull);
    row('Recently played', 'Two').onTap!();
    await settle(tester);
    expect(s.player.state.queue.order, [ids[0], ids[1]]);

    await disposeTestServices(tester, s);
  });

  testWidgets('nothing played yet', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(scoped(s, const MaterialApp(home: StatsPage())));
    await settle(tester);
    expect(find.text('Nothing played yet'), findsOneWidget);
    await disposeTestServices(tester, s);
  });
}
