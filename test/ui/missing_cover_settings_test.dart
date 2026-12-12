import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/library/device_library.dart';
import 'package:snyby/ui/settings_page.dart';

import '../library/fake_device_music_library.dart';
import 'test_services.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  testWidgets(
      'iPhone: Settings offers to find missing covers, Music library first',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = (await tester.runAsync(() async {
      final (base, _) = await buildTestServices();
      return withDeviceLibrary(
          base,
          DeviceLibrary(
              db: base.db, repo: base.repo, music: FakeDeviceMusicLibrary()));
    }))!;
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SettingsPage())));
    await settle(tester);

    expect(find.text('Find missing covers'), findsOneWidget);
    expect(find.textContaining('the Music library first'), findsOneWidget);
    // HD covers are written into files: the PC only.
    expect(find.text('Get HD covers for downloaded songs'), findsNothing);

    // An empty library: nothing to look up.
    await tester.tap(find.widgetWithText(OutlinedButton, 'Find'));
    await settle(tester);
    expect(find.text('No new cover found.'), findsOneWidget);

    await disposeTestServices(tester, s);
  });

  testWidgets('elsewhere: online only', (tester) async {
    tester.view.physicalSize = const Size(1280, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SettingsPage())));
    await settle(tester);

    expect(find.text('Find missing covers'), findsOneWidget);
    expect(find.textContaining('Music library'), findsNothing);

    await disposeTestServices(tester, s);
  });
}
