import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/ui/widgets/playlist_cover.dart';

void main() {
  test('a playlist keeps its colours: its choice, else from its id', () {
    expect(playlistCoverStyles.length, greaterThanOrEqualTo(20));
    final auto = playlistCoverStyle('pl-1', null);
    expect(playlistCoverStyle('pl-1', null), auto);
    expect(auto, inInclusiveRange(0, playlistCoverStyles.length - 1));
    expect(playlistCoverStyle('pl-1', 5), 5);
    // An index from a newer SnyBy with more presets falls back.
    expect(playlistCoverStyle('pl-1', 999), auto);
  });

  testWidgets('the cover shows the name, or its initials when small',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Column(children: [
      PlaylistCover(name: 'Road trip', style: 0, size: 180),
      PlaylistCover(name: 'Road trip', style: 0, size: 40),
    ])));
    expect(find.text('Road trip'), findsOneWidget);
    expect(find.text('RT'), findsOneWidget);
  });

  testWidgets('the picker returns the chosen colours', (tester) async {
    int? picked = -1;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () async =>
                    picked = await pickPlaylistCoverStyle(context, 'Mix', 2),
                child: const Text('open')))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Cover colours'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Colours 4'));
    await tester.pumpAndSettle();
    expect(picked, 3);
  });
}
