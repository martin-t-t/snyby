import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/changelog.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/core/version.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/update/update_banner.dart';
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

  testWidgets('the version number in Settings opens it', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(
        app(s, Scaffold(body: ListView(children: const [UpdateSettingsRows()]))));
    await settle(tester);
    expect(find.textContaining('what’s new'), findsNothing);

    await tester.tap(find.text(appVersion));
    await settle(tester);
    expect(find.text('The newest thing.'), findsOneWidget);
    await disposeTestServices(tester, s);
  });
}
