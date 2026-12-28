import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/ui/library/unreadable_songs_row.dart';

import 'test_services.dart';

void main() {
  testWidgets('hidden without unreadable songs, else names them',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: UnreadableSongsRow(importer: s.importer))));
    await tester.pump();
    expect(find.text('Try again'), findsNothing);

    await tester.runAsync(
        () => s.importer.unreadable.failed('/music/02 Meaning.mp3', 5, 1));
    await tester.pump();
    expect(find.textContaining('02 Meaning.mp3'), findsOneWidget);
    expect(find.textContaining('1 file in'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await disposeTestServices(tester, s);
  });
}
