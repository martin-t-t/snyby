import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/ui/widgets/uv_widgets.dart';

void main() {
  Future<OverprintPainter> painterFor(WidgetTester tester, String seed) async {
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: CoverPlaceholder(size: 64, seed: seed))));
    final paint = tester.widget<CustomPaint>(find.descendant(
        of: find.byType(CoverPlaceholder), matching: find.byType(CustomPaint)));
    return paint.painter! as OverprintPainter;
  }

  testWidgets('a cover is the same for the same album, everywhere',
      (tester) async {
    final a = await painterFor(tester, 'Your Name.');
    final b = await painterFor(tester, 'Your Name.');
    expect(a.inks, b.inks);
    expect(a.layout, b.layout);
  });

  testWidgets('albums get different covers', (tester) async {
    final seen = <String>{};
    for (final album in ['DAWN', 'Smile', 'veil', 'Your Name.', 'Fantastic Magic',
        'Great Days', 'Kaikai Kitan', 'This game']) {
      final p = await painterFor(tester, album);
      seen.add('${p.inks}${p.layout}');
    }
    expect(seen.length, greaterThan(4));
  });
}
