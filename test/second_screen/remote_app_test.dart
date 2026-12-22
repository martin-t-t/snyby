import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/second_screen/remote_app.dart';
import 'package:snyby/second_screen/remote_state.dart';

class FakeLink implements RemoteLink {
  final controller = StreamController<RemoteState>.broadcast();
  final sent = <RemoteCommand>[];
  var readies = 0;

  @override
  Stream<RemoteState> get states => controller.stream;

  @override
  Future<void> send(RemoteCommand c) async => sent.add(c);

  @override
  Future<void> ready() async => readies++;

  var dimmed = 0;

  @override
  Future<int> dim() async => dimmed;

  @override
  Future<void> setDim(int level) async => dimmed = level;
}

void main() {
  late FakeLink link;

  setUp(() => link = FakeLink());

  Future<void> show(WidgetTester tester, RemoteState s) async {
    await tester.binding.setSurfaceSize(const Size(480, 416));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(SecondScreenApp(link: link));
    link.controller.add(s);
    await tester.pump();
  }

  testWidgets('waits for the app, and asks for the state', (tester) async {
    await tester.pumpWidget(SecondScreenApp(link: link));
    expect(find.text('Waiting for SnyBy…'), findsOneWidget);
    expect(link.readies, 1);
  });

  testWidgets('music: the song, up next, and the buttons', (tester) async {
    await show(
        tester,
        const RemoteState(
          mode: RemoteMode.music,
          title: 'Alpha',
          subtitle: 'Band · Album',
          duration: Duration(minutes: 4),
          upNext: ['Beta', 'Gamma'],
        ));
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Band · Album'), findsOneWidget);
    expect(find.text('Gamma'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.tap(find.text('Gamma'));
    expect([for (final c in link.sent) c.action], [
      RemoteAction.playPause,
      RemoteAction.next,
      RemoteAction.jump,
    ]);
    expect(link.sent.last.value, 1);
  });

  testWidgets('an episode: ±10 s, tracks and the next episode',
      (tester) async {
    await show(
        tester,
        const RemoteState(
          mode: RemoteMode.episode,
          title: 'Episode 7',
          subtitle: 'A show',
          playing: true,
          duration: Duration(minutes: 24),
          audio: [RemoteOption('1', 'Japanese', selected: true)],
          subtitles: [
            RemoteOption('no', 'Off'),
            RemoteOption('2', 'English', selected: true),
          ],
          hasNext: true,
        ));
    expect(find.text('Episode 7'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.bySemanticsLabel('Back 10 seconds'));
    await tester.tap(find.text('Off'));
    await tester.tap(find.text('Next episode'));
    expect([for (final c in link.sent) c.action], [
      RemoteAction.seekBy,
      RemoteAction.subtitle,
      RemoteAction.nextEpisode,
    ]);
    expect(link.sent[0].value, -10);
    expect(link.sent[1].option, 'no');
  });

  testWidgets('the dim button: darker, nearly out, light again; kept',
      (tester) async {
    double veil() => (tester
            .widget<AnimatedContainer>(find.byType(AnimatedContainer))
            .decoration! as BoxDecoration)
        .color!
        .a;
    link.dimmed = 1;
    await show(tester,
        const RemoteState(mode: RemoteMode.music, title: 'Alpha'));
    expect(veil(), closeTo(RemoteScreen.veils[1], .01));

    final button = find.bySemanticsLabel('Dim this screen');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(veil(), closeTo(RemoteScreen.veils[2], .01));
    expect(link.dimmed, 2);
    // The controls still work under the veil.
    await tester.tap(find.bySemanticsLabel('Play'));
    expect(link.sent.single.action, RemoteAction.playPause);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(veil(), 0);
    expect(link.dimmed, 0);
  });
}
