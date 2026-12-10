import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/theme.dart';
import 'package:snyby/ui/ink/figures.dart';
import 'package:snyby/ui/widgets/uv_widgets.dart';

bool near(Color c, Color d) =>
    (c.r - d.r).abs() < 0.02 && (c.g - d.g).abs() < 0.02 && (c.b - d.b).abs() < 0.02;

void main() {
  test('two inks printed on each other give their multiply', () {
    expect(Inks.print(Inks.pink, Inks.blue).toARGB32(), 0xFF5344A8);
    expect(Inks.print(Inks.pink, const Color(0xFFFFFFFF)).toARGB32(),
        Inks.pink.toARGB32());
  });

  test('a cover is the same for the same album, everywhere', () {
    final a = FigureCoverPainter('Your Name.');
    final b = FigureCoverPainter('Your Name.');
    expect(a.inks, b.inks);
    expect(a.layout, b.layout);
  });

  test('albums get different covers', () {
    final seen = <String>{};
    for (final album in ['DAWN', 'Smile', 'veil', 'Your Name.',
        'Fantastic Magic', 'Great Days', 'Kaikai Kitan', 'This game']) {
      final p = FigureCoverPainter(album);
      seen.add('${p.inks}${p.layout}');
    }
    expect(seen.length, greaterThan(5));
  });

  test('the overlap colour is painted only where both figures are', () async {
    final painter = FigureCoverPainter('Your Name.', shadows: false);
    final rec = ui.PictureRecorder();
    painter.paint(Canvas(rec), const Size(100, 100));
    final img = await rec.endRecording().toImage(100, 100);
    final data = (await img.toByteData())!;
    Color at(int x, int y) {
      final i = (y * 100 + x) * 4;
      return Color.fromARGB(data.getUint8(i + 3), data.getUint8(i),
          data.getUint8(i + 1), data.getUint8(i + 2));
    }

    final ((x1, w1, _), (x2, w2, _)) = painter.layout;
    final (_, a, b) = painter.inks;
    final printed = Inks.print(Inks.dim(a, 0.92), Inks.dim(b, 0.92));
    // Near the foot: inside both figures, then inside the first only.
    final both = ((x2 + (x1 + w1)) / 2).round();
    expect(both > x2 && both < x1 + w1, isTrue);
    expect(near(at(both, 95), printed), isTrue);
    final onlyFirst = ((x1 + x2) / 2).round();
    expect(near(at(onlyFirst, 95), Inks.dim(a, 0.92)), isTrue);
    expect(x2 + w2, greaterThan(x1 + w1));
  });

  testWidgets('the placeholder paints a figure cover', (tester) async {
    await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: CoverPlaceholder(size: 64, seed: 'veil'))));
    final paint = tester.widget<CustomPaint>(find.descendant(
        of: find.byType(CoverPlaceholder), matching: find.byType(CustomPaint)));
    expect(paint.painter, isA<FigureCoverPainter>());
  });
}
