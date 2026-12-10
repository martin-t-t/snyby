import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/ui/ink/kit.dart';
import 'package:snyby/ui/ink/motion.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/ink/trio.dart';

import 'test_services.dart';

/// Motion off (Settings switch): nothing ticks.
class _Off extends AnimationsSetting {
  @override
  bool build() => false;
}

void main() {
  const pieces = [
    Gather(),
    Meet(),
    Waiting('nothing yet'),
    PlayingBars(),
    FigureTrio(width: 160, height: 100),
  ];

  late AppServices s;
  Widget scope(Widget child, {bool settingOn = true}) => ProviderScope(
        overrides: [
          servicesProvider.overrideWithValue(s),
          if (!settingOn) animationsSettingProvider.overrideWith(_Off.new),
        ],
        child: child,
      );

  Widget app({required bool reduce, bool settingOn = true}) => scope(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduce),
          child: const Scaffold(body: Wrap(children: pieces)),
        ),
      ),
      settingOn: settingOn);

  testWidgets('with less motion asked for, no ticker runs', (tester) async {
    s = (await tester.runAsync(buildTestServices))!.$1;
    await tester.pumpWidget(app(reduce: true));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.text('nothing yet'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('with Animations off in Settings, no ticker runs',
      (tester) async {
    s = (await tester.runAsync(buildTestServices))!.$1;
    await tester.pumpWidget(app(reduce: false, settingOn: false));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    await disposeTestServices(tester, s);
  });

  testWidgets('allowed: the waits move; music-bound pieces stay still',
      (tester) async {
    s = (await tester.runAsync(buildTestServices))!.$1;
    await tester.pumpWidget(scope(MaterialApp(
          home: MediaQuery(
              data: const MediaQueryData(),
              child: const Scaffold(
                  body: Wrap(children: [
                PlayingBars(),
                FigureTrio(width: 160, height: 100),
              ]))))));
    await tester.pump();
    // Nothing is playing: the bars and the figures don't tick.
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(scope(MaterialApp(
          home: MediaQuery(
              data: const MediaQueryData(),
              child: const Scaffold(body: Gather())))));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await disposeTestServices(tester, s);
  });
}
