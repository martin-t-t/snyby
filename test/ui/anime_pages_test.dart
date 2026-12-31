import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show FilledButton, MaterialApp;
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/anime_providers.dart';
import 'package:snyby/anime/episode_views.dart';
import 'package:snyby/app/app.dart';
import 'package:snyby/app/part.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/core/device_kind.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/anime/anime_widgets.dart';
import 'package:snyby/ui/anime/show_page.dart';
import 'package:snyby/ui/anime/watching_page.dart';
import 'package:snyby/ui/widgets/uv_widgets.dart' show kRailWidth;

import '../anime/anilist_test.dart' show FakeTransport, ok;
import 'test_services.dart';

final _watching =
    File('test/fixtures/anilist/watching.json').readAsStringSync();

AnimeShow show(
        {int id = 1,
        int progress = 0,
        int? episodes = 12,
        int? next,
        String status = 'RELEASING'}) =>
    AnimeShow(
      id: '$id',
      hlc: '',
      deleted: false,
      mediaId: id,
      titleRomaji: 'Show $id',
      synonyms: '[]',
      episodes: episodes,
      mediaStatus: status,
      nextEpisode: next,
      progress: progress,
      listStatus: 'CURRENT',
      updatedAt: 0,
      onList: true,
    );

Future<void> pumpAnime(WidgetTester tester, AppServices s,
    {List<Object> answers = const []}) async {
  await tester.pumpWidget(ProviderScope(overrides: [
    servicesProvider.overrideWithValue(s),
    initialPartProvider.overrideWithValue(AppPart.anime),
    aniListClientProvider.overrideWithValue(AniListClient(
        transport: FakeTransport([...answers]), wait: (_) async {})),
  ], child: const SnyByApp()));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('without a username: connect, then the list shows',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await pumpAnime(tester, s, answers: [ok(_watching)]);
    expect(find.text('Add your AniList username'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'kaito');
    await tester.tap(find.text('Connect'));
    await tester.runAsync(() => Future<void>.delayed(
        const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text('Tidewater Signal'), findsOneWidget);
    expect(find.text('Garasu no Niwa'), findsOneWidget);
    expect(find.text('2 to watch'), findsNWidgets(2));
    await disposeTestServices(tester, s);
  });

  testWidgets('on the AYN Thor: icons at the side, covers in rows',
      (tester) async {
    DeviceKind.debugOs = DeviceOs.android;
    addTearDown(() => DeviceKind.debugOs = null);
    await tester.binding.setSurfaceSize(const Size(731, 411));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.runAsync(() => AnimeRepository(s.repo).setUserName('kaito'));
    await pumpAnime(tester, s, answers: [ok(_watching)]);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final tiles = find.byType(AnimePosterTile);
    expect(tiles, findsAtLeastNWidgets(2));
    expect(tester.getTopLeft(tiles.at(0)).dy, tester.getTopLeft(tiles.at(1)).dy);
    expect(find.text('Downloads'), findsNothing);
    expect(find.byTooltip('Downloads'), findsOneWidget);

    // The D-pad: into the list, then left to the icons, and one opens.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
    }
    final focused = FocusManager.instance.primaryFocus!.rect;
    expect(focused.right, lessThanOrEqualTo(kRailWidth));
    await disposeTestServices(tester, s);
  });

  testWidgets('a private list says so', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.runAsync(
        () => AnimeRepository(s.repo).setUserName('hidden'));
    await pumpAnime(tester, s, answers: [
      (status: 404,
          body: '{"errors":[{"message":"Private User"}]}',
          retryAfter: null)
    ]);
    await tester.runAsync(() => Future<void>.delayed(
        const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text(AniListPrivateOrUnknown.message), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  test('shows with episodes to watch come first', () {
    final caughtUp = show(id: 1, progress: 7, next: 8);
    final behind = show(id: 2, progress: 2, next: 8);
    final done = show(id: 3, progress: 12, status: 'FINISHED');
    expect(watchOrder([caughtUp, done, behind]).map((s) => s.mediaId),
        [2, 1, 3]);
    expect(AnimeStateChip.of(caughtUp).$1, 'caught up');
    expect(AnimeStateChip.of(behind).$1, '5 to watch');
    expect(AnimeStateChip.of(done).$1, 'finished');
    expect(progressLine(behind), 'ep 2 / 12 · 7 aired');
    expect(progressLine(done), 'ep 12 / 12');
  });

  test('episode states: 5 of 12 watched, 8 aired', () {
    final states = episodeStates(show(progress: 5, next: 9));
    expect(states.length, 9);
    expect(states.take(5).map((e) => e.$2).toSet(), {EpisodeState.watched});
    expect(states[5].$2, EpisodeState.next);
    expect(states[6].$2, EpisodeState.aired);
    expect(states[7].$2, EpisodeState.aired);
    expect(states[8].$2, EpisodeState.notAired);
  });

  test('episode states: a finished show', () {
    final states =
        episodeStates(show(progress: 20, episodes: 22, status: 'FINISHED'));
    expect(states.length, 22);
    expect(states[19].$2, EpisodeState.watched);
    expect(states[20].$2, EpisodeState.next);
    expect(states[21].$2, EpisodeState.aired);
  });

  testWidgets('a show page lists its episodes', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.runAsync(() async {
      final a = AnimeRepository(s.repo);
      await a.setUserName('kaito');
      await a.saveWatching(
          await AniListClient(transport: FakeTransport([ok(_watching)]))
              .watching('kaito'));
    });
    await pumpAnime(tester, s, answers: [ok(_watching)]);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text('Tidewater Signal'), findsOneWidget);
    await tester.tap(find.text('Tidewater Signal'));
    await tester.pumpAndSettle();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text('Episodes'), findsOneWidget);
    final list = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.text('Ep 6'), 100,
        scrollable: list);
    expect(find.text('up next'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Ep 8'), 100,
        scrollable: list);
    expect(find.text('not aired yet'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  for (final (name, size, os) in [
    ('PC', const Size(1280, 900), DeviceOs.windows),
    ('phone', const Size(390, 844), DeviceOs.android),
    ('AYN Thor', const Size(731, 411), DeviceOs.android),
  ]) {
    testWidgets('a long list and a long show build only what shows ($name)',
        (tester) async {
      DeviceKind.debugOs = os;
      addTearDown(() => DeviceKind.debugOs = null);
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, _) = (await tester.runAsync(buildTestServices))!;
      await tester.runAsync(() => AnimeRepository(s.repo).saveWatching([
            for (var i = 1; i <= 90; i++)
              AniListEntry(
                  mediaId: i,
                  titleRomaji: 'Long $i',
                  progress: 0,
                  listStatus: 'CURRENT',
                  updatedAt: DateTime(2026).subtract(Duration(days: i)),
                  episodes: 1000,
                  mediaStatus: 'FINISHED'),
          ]));
      await tester.runAsync(() => AnimeRepository(s.repo).setUserName('kaito'));
      await pumpAnime(tester, s,
          answers: [const SocketException('no network')]);
      Future<void> settle() async {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pumpAndSettle();
      }

      await settle();
      final cards = find.byWidgetPredicate(
          (w) => w is AnimeShowCard || w is AnimePosterTile,
          skipOffstage: false);
      expect(cards.evaluate().length, inInclusiveRange(3, 45));
      expect(find.text('Long 1'), findsOneWidget);
      expect(find.text('Long 90', skipOffstage: false), findsNothing);
      await tester.scrollUntilVisible(find.text('Long 90'), 300,
          scrollable: find.byType(Scrollable).last, maxScrolls: 200);
      expect(cards.evaluate().length, lessThan(46));
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Long 90'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Long 90'));
      await tester.pumpAndSettle();
      await settle();
      final rows = find.byType(EpisodeRow, skipOffstage: false);
      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('Ep 40'), 200,
          scrollable: list);
      expect(rows.evaluate().length, inInclusiveRange(3, 60));
      expect(tester.takeException(), isNull);
      await disposeTestServices(tester, s);
    });
  }

  testWidgets('its sections fold, and stay so on the other shows',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.runAsync(() async {
      final a = AnimeRepository(s.repo);
      await a.setUserName('kaito');
      await a.saveWatching(
          await AniListClient(transport: FakeTransport([ok(_watching)]))
              .watching('kaito'));
    });
    Future<void> settle() async {
      await tester.pumpAndSettle();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
    }

    Future<void> openShow(String title) async {
      await tester.pumpWidget(const SizedBox());
      await pumpAnime(tester, s, answers: [ok(_watching)]);
      await settle();
      await tester.tap(find.text(title));
      await settle();
    }

    await openShow('Tidewater Signal');
    expect(find.text('Ep 1'), findsOneWidget);
    await tester.tap(find.text('Episodes'));
    await settle();
    expect(find.text('Ep 1'), findsNothing);
    // The other section is still open, until it is folded too.
    expect(find.text('Add a link'), findsOneWidget);
    await tester.ensureVisible(find.text('Getting episodes'));
    await tester.tap(find.text('Getting episodes'));
    await settle();
    expect(find.text('Add a link'), findsNothing);
    expect(tester.takeException(), isNull);

    // SnyBy opened again, on another show.
    await openShow('Garasu no Niwa');
    expect(find.text('Episodes'), findsOneWidget);
    expect(find.text('Ep 1'), findsNothing);
    expect(find.text('Add a link'), findsNothing);
    await tester.tap(find.text('Episodes'));
    await settle();
    expect(find.text('Ep 1'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('a show that isn\'t there says so, with the way back',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: const MaterialApp(home: AnimeShowPage(mediaId: 424242)),
    ));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(find.text('This show isn’t in your list any more.'), findsOneWidget);
    expect(find.text('Watching'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  test('the status icon marks watched in SnyBy only', () {
    EpisodeView view(int e, {bool watchedHere = false}) => episodeViews(
          show: show(progress: 2, next: 6),
          deviceId: 'pc',
          positions: [
            if (watchedHere)
              AnimeWatchData(
                  id: '1|$e',
                  hlc: '',
                  deleted: false,
                  mediaId: 1,
                  episode: e,
                  positionMs: 0,
                  durationMs: 0,
                  watchedHere: true,
                  playedAt: 0),
          ],
        )[e - 1];
    // Watched on AniList: SnyBy can't undo it.
    expect(watchedToggle(view(1)), WatchedToggle.none);
    expect(watchedToggle(view(4)), WatchedToggle.mark);
    expect(watchedToggle(view(4, watchedHere: true)), WatchedToggle.unmark);
    // Not aired yet.
    expect(watchedToggle(view(6)), WatchedToggle.none);
  });

  testWidgets('an episode is marked watched, then not', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.runAsync(() async {
      final a = AnimeRepository(s.repo);
      await a.setUserName('kaito');
      await a.saveWatching(
          await AniListClient(transport: FakeTransport([ok(_watching)]))
              .watching('kaito'));
    });
    await pumpAnime(tester, s, answers: [ok(_watching)]);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tidewater Signal'));
    await tester.pumpAndSettle();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    final list = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.text('Ep 6'), 100, scrollable: list);
    const mark = 'Mark as watched (in SnyBy only)';
    expect(find.byTooltip(mark), findsAtLeastNWidgets(1));
    expect(find.byTooltip('Mark as not watched'), findsNothing);

    final ep6 = find.ancestor(
        of: find.text('Ep 6'), matching: find.byType(EpisodeRow));
    final toggle = find.descendant(of: ep6, matching: find.byTooltip(mark));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mark as not watched'), findsOneWidget);
    final eps = EpisodeRepository(s.repo);
    final marked = (await tester.runAsync(
        () => eps.watchAllPositions().first))!;
    expect(marked.single.watchedHere, isTrue);

    await tester.ensureVisible(find.byTooltip('Mark as not watched'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mark as not watched'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mark as not watched'), findsNothing);
    expect(toggle, findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('Downloaded lists the files here and removes one',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    final dir = Directory.systemTemp.createTempSync('snyby_dl_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final eps = EpisodeRepository(s.repo);
    final paths = [
      for (final e in [1, 2])
        (File('${dir.path}/ep$e.mkv')..writeAsBytesSync(List.filled(2048, 0)))
            .path,
    ];
    await tester.runAsync(() async {
      for (var i = 0; i < paths.length; i++) {
        await eps.addEpisodeFile(
            mediaId: 4242, episode: i + 1, path: paths[i], size: 2048,
            source: EpisodeSource.feed, releaseName: '[G] Thing - 0${i + 1}');
      }
    });
    await pumpAnime(tester, s);
    await tester.tap(find.text('Downloaded').first);
    await tester.pumpAndSettle();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text('Show 4242'), findsOneWidget);
    expect(find.text('[G] Thing - 01'), findsOneWidget);
    expect(find.text('[G] Thing - 02'), findsOneWidget);
    expect(find.text('Remove all'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove').first);
    await tester.pumpAndSettle();
    expect(find.text('Remove episode 1 of Show 4242?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 20 && File(paths[0]).existsSync(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(File(paths[0]).existsSync(), isFalse);
    expect(File(paths[1]).existsSync(), isTrue);
    expect(find.text('[G] Thing - 01'), findsNothing);
    expect(find.text('[G] Thing - 02'), findsOneWidget);
    final left = (await tester.runAsync(() => eps.filesHere()))!;
    expect([for (final f in left) f.episode], [2]);
    await disposeTestServices(tester, s);
  });
}
