import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import 'figures.dart';
import 'motion.dart';

/// Three standing figures in the three inks, overlapping, their overlaps
/// printed (the full soundtrack cover). With [drift] they sway a few pixels,
/// never in step, while music plays and motion is allowed.
class FigureTrio extends ConsumerStatefulWidget {
  const FigureTrio(
      {super.key,
      required this.width,
      required this.height,
      this.brightness = 0.75,
      this.drift = true});

  final double width;
  final double height;

  /// How bright the inks are (1 = full ink).
  final double brightness;
  final bool drift;

  @override
  ConsumerState<FigureTrio> createState() => _FigureTrioState();
}

class _FigureTrioState extends ConsumerState<FigureTrio>
    with SingleTickerProviderStateMixin {
  // One slow clock; each figure has its own period, so they never line up.
  late final AnimationController _clock = AnimationController(
      vsync: this, duration: const Duration(seconds: 60));

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final move =
        widget.drift && motionAllowed(context, ref) && musicPlaying(ref);
    if (move && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!move && _clock.isAnimating) {
      _clock.stop();
    }
    return RepaintBoundary(
      child: CustomPaint(
        size: Size(widget.width, widget.height),
        painter: TrioPainter(_clock, widget.brightness),
      ),
    );
  }
}

class TrioPainter extends CustomPainter {
  TrioPainter(this.clock, this.brightness) : super(repaint: clock);

  final Animation<double> clock;
  final double brightness;

  /// Horizontal sway of each figure, as a share of the width, at clock
  /// value [t] (one turn = 60 s). Periods 15, 20 and 12 s.
  static List<double> sway(double t) => [
        0.05 * math.sin(2 * math.pi * t * 4) / 2,
        -0.04 * math.sin(2 * math.pi * t * 3) / 2,
        0.03 * math.sin(2 * math.pi * t * 5) / 2,
      ];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final d = sway(clock.value);
    final p = figurePath(w * (.06 + d[0]), w * .34, h * .22, h);
    final b = figurePath(w * (.28 + d[1]), w * .34, h * .06, h);
    final o = figurePath(w * (.52 + d[2]), w * .36, h * .16, h);
    final ip = Inks.dim(Inks.pink, brightness);
    final ib = Inks.dim(Inks.blue, brightness);
    final io = Inks.dim(Inks.orange, brightness);
    canvas.drawPath(p, Paint()..color = ip);
    canvas.drawPath(b, Paint()..color = ib);
    canvas.drawPath(o, Paint()..color = io);
    canvas.drawPath(Path.combine(PathOperation.intersect, p, b),
        Paint()..color = Inks.print(ip, ib));
    canvas.drawPath(Path.combine(PathOperation.intersect, b, o),
        Paint()..color = Inks.print(ib, io));
  }

  @override
  bool shouldRepaint(TrioPainter old) => old.brightness != brightness;
}
