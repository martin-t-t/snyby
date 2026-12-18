import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/ui/widgets/focus_ring.dart';

void main() {
  Widget app(Widget home) => MaterialApp(
        builder: (context, child) => FocusRing(child: child!),
        home: home,
      );

  Rect? ring(WidgetTester tester) {
    final paints = tester.widgetList<CustomPaint>(find.descendant(
        of: find.byType(FocusRing), matching: find.byType(CustomPaint)));
    for (final p in paints) {
      final painter = p.painter;
      if (painter != null && painter.runtimeType.toString() == '_RingPainter') {
        return (painter as dynamic).rect as Rect?;
      }
    }
    return null;
  }

  testWidgets('a key press shows the ring, a tap hides it', (tester) async {
    await tester.pumpWidget(app(Scaffold(
      body: Column(children: [
        TextButton(onPressed: () {}, child: const Text('One')),
        TextButton(onPressed: () {}, child: const Text('Two')),
      ]),
    )));
    expect(ring(tester), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.pump();
    final r = ring(tester);
    expect(r, isNotNull);
    expect(r!.center, tester.getRect(find.byType(TextButton).first).center);

    await tester.tap(find.text('Two'));
    await tester.pump();
    expect(ring(tester), isNull);
  });

  testWidgets('from the shell, the D-pad goes into the page', (tester) async {
    await tester.pumpWidget(app(Scaffold(
      body: Focus(
        focusNode: shellFocusNode,
        onKeyEvent: shellIntoThePage,
        autofocus: true,
        child: Column(children: [
          TextButton(onPressed: () {}, child: const Text('First')),
        ]),
      ),
    )));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, shellFocusNode);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNot(shellFocusNode));
    expect(FocusManager.instance.primaryFocus?.context?.widget, isNotNull);
  });
}
