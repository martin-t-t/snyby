import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/app.dart';

void main() {
  testWidgets('app boots', (tester) async {
    await tester.pumpWidget(const SnyByApp());
    expect(find.text('SnyBy'), findsWidgets);
  });
}
