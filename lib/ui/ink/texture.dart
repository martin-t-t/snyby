import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// The covers' texture of tiny text, very faint, behind [child]. Only for
/// headers, Now playing and What's new: never behind lists.
class InkTexture extends StatelessWidget {
  const InkTexture({super.key, required this.child, this.opacity = 0.05});

  final Widget child;
  final double opacity;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _TexturePainter(opacity),
        child: child,
      );
}

const _words = [
  'sonny', 'boy', 'snyby', 'night', 'ink', 'paper', 'drift', 'sparkle',
  'veil', 'unravel', 'days', 'shine', 'game', 'dawn', 'smile', 'magic',
  'dream', 'sky', 'hole', 'school', 'summer', 'island', 'light', 'tide',
];

class _TexturePainter extends CustomPainter {
  _TexturePainter(this.opacity);

  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final r = math.Random(7);
    final style = TextStyle(
        fontFamily: Uv.titleFont,
        fontSize: 6,
        height: 1,
        letterSpacing: 0.4,
        color: Uv.text.withValues(alpha: opacity));
    for (var y = 2.0; y < size.height; y += 7.5) {
      final line = StringBuffer();
      while (line.length * 2.6 < size.width + 60) {
        line
          ..write(_words[r.nextInt(_words.length)])
          ..write(' ');
      }
      final tp = TextPainter(
          text: TextSpan(text: line.toString(), style: style),
          textDirection: TextDirection.ltr,
          maxLines: 1)
        ..layout();
      tp.paint(canvas, Offset(-r.nextInt(40).toDouble(), y));
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(_TexturePainter old) => old.opacity != opacity;
}
