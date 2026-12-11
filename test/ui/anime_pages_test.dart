import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/anime_providers.dart';
import 'package:snyby/app/app.dart';
import 'package:snyby/app/part.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/anime/anime_widgets.dart';
import 'package:snyby/ui/anime/show_page.dart';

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
    await tester.scrollUntilVisible(find.text('Episode 6'), 100,
        scrollable: list);
    expect(find.text('up next'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Episode 8'), 100,
        scrollable: list);
    expect(find.text('not aired yet'), findsOneWidget);
    await disposeTestServices(tester, s);
  });
}
