import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/player/player_service.dart';
import 'package:snyby/ui/shell.dart';

void main() {
  Future<List<Duration>> pumpBar(WidgetTester tester,
      {Duration duration = const Duration(minutes: 4)}) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            child: SeekBar(
              state: PlayerState(
                  position: const Duration(seconds: 30), duration: duration),
              onSeek: seeks.add,
            ),
          ),
        ),
      ),
    ));
    return seeks;
  }

  testWidgets('a click jumps to that point of the song', (tester) async {
    final seeks = await pumpBar(tester);
    final bar = tester.getRect(find.byType(SeekBar));
    await tester.tapAt(Offset(bar.left + bar.width * 0.75, bar.center.dy));
    expect(seeks, hasLength(1));
    expect(seeks.single.inSeconds, closeTo(180, 1));
  });

  testWidgets('dragging seeks once, where it is released', (tester) async {
    final seeks = await pumpBar(tester);
    final bar = tester.getRect(find.byType(SeekBar));
    final g = await tester
        .startGesture(Offset(bar.left + bar.width * 0.1, bar.center.dy));
    await g.moveBy(const Offset(40, 0));
    await g.moveBy(const Offset(120, 0));
    await tester.pump();
    expect(seeks, isEmpty);
    await g.up();
    await tester.pump();
    expect(seeks, hasLength(1));
    // 10% + 160 px of 400 = 50%.
    expect(seeks.single.inSeconds, closeTo(120, 2));
  });

  testWidgets('nothing playing: no seek', (tester) async {
    final seeks = await pumpBar(tester, duration: Duration.zero);
    await tester.tap(find.byType(SeekBar));
    expect(seeks, isEmpty);
  });
}
