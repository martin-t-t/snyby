import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/core/device_kind.dart';
import 'package:snyby/data/repo/anime_repository.dart';

import '../anime/anilist_test.dart' show FakeTransport, ok;
import 'anime_pages_test.dart' show pumpAnime;
import 'test_services.dart';

final _watching =
    File('test/fixtures/anilist/watching.json').readAsStringSync();

/// A search's answer: one show of the list above, one that is not on it.
const _found = '{"data":{"Page":{"media":['
    '{"id":900001,"title":{"romaji":"Shiosai no Shingou",'
    '"english":"Tidewater Signal"},"episodes":12,"status":"RELEASING"},'
    '{"id":5,"title":{"romaji":"Tide Runner"},"episodes":3,'
    '"status":"FINISHED"}]}}}';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  for (final (name, size, os) in [
    ('PC', const Size(1280, 900), DeviceOs.windows),
    ('phone', const Size(390, 844), DeviceOs.android),
    ('AYN Thor', const Size(731, 411), DeviceOs.android),
  ]) {
    testWidgets('finds shows on the list and any other, and opens one ($name)',
        (tester) async {
      DeviceKind.debugOs = os;
      addTearDown(() => DeviceKind.debugOs = null);
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, _) = (await tester.runAsync(buildTestServices))!;
      final anime = AnimeRepository(s.repo);
      await tester.runAsync(() async => anime.saveWatching(
          await AniListClient(transport: FakeTransport([ok(_watching)]))
              .watching('kaito')));
      await pumpAnime(tester, s, answers: [
        ok(_found),
        const SocketException('no network'),
      ]);
      await settle(tester);

      final button = find.text('Search');
      await tester.tap(button.evaluate().isEmpty
          ? find.byTooltip('Search')
          : button.last);
      await settle(tester);
      expect(find.textContaining('does not have to be on'), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'tide');
      await tester.pump();
      expect(find.text('On your list'), findsOneWidget);
      expect(find.text('Tidewater Signal'), findsOneWidget);
      await settle(tester);
      expect(find.text('Tidewater Signal'), findsOneWidget,
          reason: 'not a second time under AniList');
      expect(find.text('Garasu no Niwa'), findsNothing);
      expect(tester.takeException(), isNull);

      final other = find.text('Tide Runner', skipOffstage: false).first;
      await tester.ensureVisible(other);
      await tester.pump();
      await tester.tap(other);
      await settle(tester);
      final kept = await tester.runAsync(() => anime.watchShow(5).first);
      expect(kept!.onList, isFalse);
      expect(find.text('Episodes', skipOffstage: false), findsOneWidget);

      // Back to the search, as it was; then AniList is out of reach.
      await tester.tap(find.text('Search').last);
      await settle(tester);
      await tester.enterText(find.byType(EditableText), 'runner');
      await settle(tester);
      expect(find.text('Retry', skipOffstage: false), findsOneWidget);
      expect(find.text('Tide Runner', skipOffstage: false), findsWidgets);
      await disposeTestServices(tester, s);
    });
  }
}
