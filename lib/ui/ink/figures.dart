import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// A standing figure: a pill with a round head at [top] and a flat foot at
/// [bottom], [width] wide from [x]. The abstract shape of the 0.6.0 look.
Path figurePath(double x, double width, double top, double bottom) {
  final r = width / 2;
  return Path()
    ..moveTo(x, bottom)
    ..lineTo(x, top + r)
    ..arcToPoint(Offset(x + width, top + r), radius: Radius.circular(r))
    ..lineTo(x + width, bottom)
    ..close();
}

/// Fills [a] and [b] with their inks, and their overlap with the two inks
/// printed on each other ([Inks.print]).
void paintPrinted(Canvas canvas, Path a, Color inkA, Path b, Color inkB) {
  canvas.drawPath(a, Paint()..color = inkA);
  canvas.drawPath(b, Paint()..color = inkB);
  canvas.drawPath(Path.combine(PathOperation.intersect, a, b),
      Paint()..color = Inks.print(inkA, inkB));
}

/// Stable hash of a name: the same album gets the same cover everywhere.
int seedHash(String seed) {
  var h = 0;
  for (final c in seed.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h;
}

/// The ink sets of generated covers: (ground, first figure, second figure).
const coverInkSets = [
  (Inks.blue, Inks.orange, Inks.pink),
  (Inks.orange, Inks.blue, Inks.pink),
  (Inks.pink, Inks.blue, Inks.orange),
  (Inks.blue, Inks.pink, Inks.orange),
  (Inks.orange, Inks.pink, Inks.blue),
  (Inks.pink, Inks.orange, Inks.blue),
  (Color(0xFF4FB3A9), Inks.pink, Inks.orange),
];

/// Cover for music without artwork: an ink ground, two figures whose
/// overlap prints a third colour, and two darker shadow figures behind.
/// Everything comes from [seed].
class FigureCoverPainter extends CustomPainter {
  FigureCoverPainter(this.seed, {this.shadows = true});

  final String seed;

  /// Shadow figures; left out on very small covers.
  final bool shadows;

  /// Positions in a 100 × 100 box: figure 1 and 2 as (x, width, top).
  late final ((double, double, double), (double, double, double)) layout =
      () {
    final r = math.Random(seedHash(seed));
    double between(int lo, int hi) => (lo + r.nextInt(hi - lo + 1)).toDouble();
    final x1 = 22 + between(-6, 6);
    final f1 = (x1, 30 + between(-4, 6), 26 + between(-6, 8));
    final f2 = (x1 + 20 + between(-4, 8), 28 + between(-4, 6), 34 + between(-6, 8));
    return (f1, f2);
  }();

  (Color, Color, Color) get inks =>
      coverInkSets[seedHash(seed) % coverInkSets.length];

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    // A taller box (a show's poster) makes the figures taller; their round
    // tops keep the width's scale.
    final h = size.height / s < 100 ? 100.0 : size.height / s;
    double top(double t) => t * h / 100;
    final (g, a, b) = inks;
    canvas.save();
    canvas.scale(s);
    canvas.drawRect(
        Rect.fromLTWH(0, 0, 100, h), Paint()..color = Inks.dim(g, 0.38));
    if (shadows) {
      final shade = Paint()..color = Inks.dim(g, 0.38 * 0.72);
      canvas.drawPath(figurePath(2, 22, top(14), h), shade);
      canvas.drawPath(figurePath(76, 24, top(20), h), shade);
    }
    final ((x1, w1, t1), (x2, w2, t2)) = layout;
    paintPrinted(canvas, figurePath(x1, w1, top(t1), h), Inks.dim(a, 0.92),
        figurePath(x2, w2, top(t2), h), Inks.dim(b, 0.92));
    canvas.restore();
  }

  @override
  bool shouldRepaint(FigureCoverPainter old) =>
      old.seed != seed || old.shadows != shadows;
}
