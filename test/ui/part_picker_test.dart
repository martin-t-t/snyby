import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/app.dart';
import 'package:snyby/app/part.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/parts/part_picker.dart';

import 'test_services.dart';

void main() {
  const prompt = 'choose a part · you can switch any time';

  Future<void> pumpApp(WidgetTester tester, AppServices s, AppPart? part) async {
    await tester.pumpWidget(ProviderScope(overrides: [
      servicesProvider.overrideWithValue(s),
      initialPartProvider.overrideWithValue(part),
    ], child: const SnyByApp()));
    await tester.pump();
  }

  testWidgets('the first start shows the picker; Anime opens and is kept',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await pumpApp(tester, s, null);
    expect(find.text(prompt), findsOneWidget);

    await tester.tap(find.text('anime'));
    await tester.pumpAndSettle();
    expect(find.text(prompt), findsNothing);
    expect(find.text('Watching'), findsWidgets);
    expect(find.text('Library'), findsNothing);
    final saved = await tester.runAsync(() => s.repo.pref(CurrentPart.key));
    expect(saved, 'anime');
    // Read back on the next start.
    expect(await tester.runAsync(() => loadPart(s.repo.pref)), AppPart.anime);
    await disposeTestServices(tester, s);
  });

  testWidgets('TV & Series is coming later and cannot be chosen',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await pumpApp(tester, s, null);
    expect(find.text('coming later'), findsOneWidget);
    await tester.tap(find.text('tv & series'));
    await tester.pumpAndSettle();
    expect(find.text(prompt), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('Music keeps its sections; Ctrl+2 and Ctrl+1 switch part',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await pumpApp(tester, s, AppPart.music);
    expect(find.text(prompt), findsNothing);
    expect(find.text('Library'), findsWidgets);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Watching'), findsWidgets);
    expect(find.text('Library'), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsWidgets);
    await disposeTestServices(tester, s);
  });

  test('a tap finds the circle under it, TV included', () {
    const d = 100.0;
    expect(PartCircles.hit(const Offset(25, 35), d), AppPart.music);
    expect(PartCircles.hit(const Offset(75, 35), d), AppPart.anime);
    expect(PartCircles.hit(const Offset(50, 80), d), AppPart.tv);
    expect(PartCircles.hit(const Offset(2, 98), d), isNull);
  });
}
