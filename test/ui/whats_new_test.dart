import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/changelog.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/core/version.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/whats_new.dart';

import 'test_services.dart';

void main() {
  const entries = [
    ChangelogEntry(appVersion, '1 January 2027', ['The newest thing.']),
    ChangelogEntry('0.0.1', '1 January 2020', ['An old thing.']),
  ];

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
    // Let a dialog or sheet finish opening or closing.
    await tester.pumpAndSettle();
  }

  Widget app(AppServices s, Widget home) => ProviderScope(
        overrides: [
          servicesProvider.overrideWithValue(s),
          changelogProvider.overrideWith((ref) async => entries),
        ],
        child: MaterialApp(home: home),
      );

  for (final (name, size) in [
    ('PC', const Size(1280, 800)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('opens with every version, newest marked ($name)',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, _) = (await tester.runAsync(buildTestServices))!;

      await tester.pumpWidget(app(
          s,
          Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => showWhatsNew(context),
                      child: const Text('open'))))));
      await tester.tap(find.text('open'));
      await settle(tester);

      expect(find.text('The newest thing.'), findsOneWidget);
      expect(find.text('An old thing.'), findsOneWidget);
      expect(find.text('YOU HAVE THIS'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.text('The newest thing.'), findsNothing);
      await disposeTestServices(tester, s);
    });
  }

  Future<bool> opensOnStart(WidgetTester tester, AppServices s) async {
    await tester.pumpWidget(app(
        s,
        Scaffold(body: Consumer(builder: (context, ref, _) {
          return TextButton(
              onPressed: () => showWhatsNewIfUpdated(context, ref),
              child: const Text('start'));
        }))));
    await tester.tap(find.text('start'));
    await settle(tester);
    final shown = find.text('The newest thing.').evaluate().isNotEmpty;
    if (shown) {
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      await settle(tester);
    }
    return shown;
  }

  testWidgets('a fresh install does not show it; an update shows it once',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    // Fresh install: empty library, nothing seen.
    expect(await opensOnStart(tester, s), isFalse);
    expect(await tester.runAsync(() => s.repo.pref(whatsNewSeenKey)),
        appVersion);

    // Updated from an older version: shown, then not again.
    await tester.runAsync(() => s.repo.setPref(whatsNewSeenKey, '0.0.1'));
    expect(await opensOnStart(tester, s), isTrue);
    expect(await opensOnStart(tester, s), isFalse);
    await disposeTestServices(tester, s);
  });

  testWidgets('updating from before 0.6.0 (a library, nothing seen) shows it',
      (tester) async {
    final (s, _) = (await tester.runAsync(() async {
      final r = await buildTestServices();
      await r.$1.repo.createTrack(NewTrack(
          contentHash: 'a' * 64,
          title: 'Song',
          artist: 'Artist',
          album: 'Album',
          fileExt: 'mp3',
          fileSize: 1000));
      return r;
    }))!;
    expect(await opensOnStart(tester, s), isTrue);
    await disposeTestServices(tester, s);
  });
}
