import 'package:material_ui/material_ui.dart';

/// SnyBy's logo ("Overprint · night"): three circles of pink, blue and
/// orange light overlapping on deep navy, brighter where they meet. The
/// same drawing as the app icon (tool/icon/render_icon.py).
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'SnyBy',
        child: CustomPaint(
            size: Size.square(size), painter: const _AppLogoPainter()),
      );
}

class _AppLogoPainter extends CustomPainter {
  const _AppLogoPainter();

  static const navy = Color(0xFF1A1838);
  static const circles = [
    (37.0, 41.0, Color(0xFFEC9CC6)),
    (63.0, 41.0, Color(0xFF5A6FD8)),
    (50.0, 63.0, Color(0xFFF28C3B)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 100;
    final box = RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(22.5 * k));
    canvas
      ..save()
      ..clipRRect(box)
      ..saveLayer(Offset.zero & size, Paint());
    canvas.drawRect(Offset.zero & size, Paint()..color = navy);
    for (final (x, y, c) in circles) {
      canvas.drawCircle(
          Offset(x * k, y * k),
          23 * k,
          Paint()
            ..color = c.withValues(alpha: 0.9)
            ..blendMode = BlendMode.screen);
    }
    canvas
      ..restore()
      ..restore();
  }

  @override
  bool shouldRepaint(_AppLogoPainter oldDelegate) => false;
}
