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

  testWidgets('the D-pad goes from a page to the sidebar and back',
      (tester) async {
    final side = FocusNode(), page = FocusNode(), hidden = FocusNode();
    for (final n in [side, page, hidden]) {
      addTearDown(n.dispose);
    }
    Widget button(FocusNode n, String t) => TextButton(
        focusNode: n, onPressed: () {}, child: Text(t));
    Widget route(Widget child) => Navigator(
        onGenerateRoute: (_) =>
            MaterialPageRoute<void>(builder: (_) => Center(child: child)));
    await tester.pumpWidget(app(Scaffold(
      body: Focus(
        focusNode: shellFocusNode,
        onKeyEvent: shellIntoThePage,
        autofocus: true,
        child: Row(children: [
          button(side, 'Side'),
          Expanded(
            child: Stack(children: [
              // Another section, kept in the tree but not shown.
              Offstage(
                  child: TickerMode(
                      enabled: false, child: route(button(hidden, 'Hidden')))),
              route(button(page, 'Page')),
            ]),
          ),
        ]),
      ),
    )));
    await tester.pumpAndSettle();
    page.requestFocus();
    await tester.pump();
    expect(page.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(side.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(page.hasPrimaryFocus, isTrue);
  });
}
