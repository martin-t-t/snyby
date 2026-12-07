import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/app.dart';

import 'ui/test_services.dart';

void main() {
  testWidgets('app boots into the library', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(scoped(s, const SnyByApp()));
    await tester.pump();
    expect(find.text('Tracks'), findsWidgets);
    expect(find.text('Library'), findsWidgets);
    await disposeTestServices(tester, s);
  });
}
