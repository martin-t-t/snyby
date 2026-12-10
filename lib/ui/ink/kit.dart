import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import 'figures.dart';
import 'motion.dart';

/// The 0.6.0 motion kit (D8): small abstract ink shapes, one controller and
/// one painter each. Every piece stands still, drawn at rest, when motion
/// isn't allowed ([motionAllowed]); then no ticker runs.

/// Paints [paths] in [inks] and prints each overlap of neighbours.
void _printAll(Canvas canvas, List<Path> paths, List<Color> inks) {
  for (final (i, p) in paths.indexed) {
    canvas.drawPath(p, Paint()..color = inks[i]);
  }
  for (var i = 0; i + 1 < paths.length; i++) {
    canvas.drawPath(
        Path.combine(PathOperation.intersect, paths[i], paths[i + 1]),
        Paint()..color = Inks.print(inks[i], inks[i + 1]));
  }
}

/// Runs [clock] on repeat while [shouldMove] says so, stops it otherwise.
mixin _Clocked<W extends ConsumerStatefulWidget> on ConsumerState<W>,
        SingleTickerProviderStateMixin<W> {
  Duration get period;
  late final AnimationController clock =
      AnimationController(vsync: this, duration: period);

  /// Whether this piece moves now; [motionAllowed] is checked as well.
  bool shouldMove() => true;

  void sync() {
    final move = motionAllowed(context, ref) && shouldMove();
    if (move && !clock.isAnimating) {
      clock.repeat();
    } else if (!move && clock.isAnimating) {
      clock.stop();
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }
}

/// Three little bars that rise and fall while music plays, on the row of
/// the song playing. Still (three steps) when paused or motion is off.
class PlayingBars extends ConsumerStatefulWidget {
  const PlayingBars({super.key, this.size = 16, this.color = Uv.accentText});

  final double size;
  final Color color;

  @override
  ConsumerState<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends ConsumerState<PlayingBars>
    with SingleTickerProviderStateMixin, _Clocked {
  @override
  Duration get period => const Duration(milliseconds: 2400);

  @override
  bool shouldMove() => musicPlaying(ref);

  @override
  Widget build(BuildContext context) {
    sync();
    return Semantics(
      label: 'Playing',
      child: RepaintBoundary(
        child: CustomPaint(
            size: Size.square(widget.size),
            painter: _BarsPainter(clock, widget.color,
                moving: clock.isAnimating)),
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.clock, this.color, {required this.moving})
      : super(repaint: clock);

  final Animation<double> clock;
  final Color color;
  final bool moving;

  /// Bar heights (0..1) at clock value [t]: three waves out of step.
  static List<double> heights(double t, {required bool moving}) {
    if (!moving) return const [0.45, 0.8, 0.6];
    return [
      for (final (k, phase) in [(3, 0.0), (4, 1.7), (5, 3.1)])
        0.35 + 0.65 * (0.5 + 0.5 * math.sin(2 * math.pi * t * k + phase)),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / 5;
    final paint = Paint()..color = color;
    for (final (i, h) in heights(clock.value, moving: moving).indexed) {
      final bh = size.height * h;
      canvas.drawRRect(
          RRect.fromRectAndCorners(
              Rect.fromLTWH(i * 2 * w, size.height - bh, w, bh),
              topLeft: Radius.circular(w / 2),
              topRight: Radius.circular(w / 2)),
          paint);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.color != color || old.moving != moving;
}

/// A long wait (library scan, first sync, a big batch of downloads): three
/// figures step together until they overlap, then apart again. Still: the
/// three standing side by side, just touching.
class Gather extends ConsumerStatefulWidget {
  const Gather({super.key, this.width = 96, this.label});

  final double width;

  /// Read by screen readers instead of the shapes.
  final String? label;

  @override
  ConsumerState<Gather> createState() => _GatherState();
}

class _GatherState extends ConsumerState<Gather>
    with SingleTickerProviderStateMixin, _Clocked {
  @override
  Duration get period => const Duration(milliseconds: 2800);

  @override
  Widget build(BuildContext context) {
    sync();
    return Semantics(
      label: widget.label ?? 'Working',
      child: RepaintBoundary(
        child: CustomPaint(
            size: Size(widget.width, widget.width * 0.62),
            painter: _GatherPainter(clock)),
      ),
    );
  }
}

class _GatherPainter extends CustomPainter {
  _GatherPainter(this.clock) : super(repaint: clock);

  final Animation<double> clock;

  /// How close the figures are (0 apart, 1 together), eased both ways.
  static double together(double t) =>
      Curves.easeInOutSine.transform(0.5 - 0.5 * math.cos(2 * math.pi * t));

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fw = w * .3;
    final g = together(clock.value) * fw * .45;
    final paths = [
      figurePath(w * .05 + g, fw, h * .16, h),
      figurePath(w * .35, fw, h * .02, h),
      figurePath(w * .65 - g, fw, h * .12, h),
    ];
    _printAll(canvas, paths, Inks.all);
  }

  @override
  bool shouldRepaint(_GatherPainter old) => false;
}

/// Two figures, one per device, that lean in until they overlap: the Sync
/// page and pairing. [joined] holds them together (paired, syncing done).
class Meet extends ConsumerStatefulWidget {
  const Meet({super.key, this.width = 120, this.joined = false});

  final double width;
  final bool joined;

  @override
  ConsumerState<Meet> createState() => _MeetState();
}

class _MeetState extends ConsumerState<Meet>
    with SingleTickerProviderStateMixin, _Clocked {
  @override
  Duration get period => const Duration(milliseconds: 4200);

  @override
  bool shouldMove() => !widget.joined;

  @override
  Widget build(BuildContext context) {
    sync();
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
            size: Size(widget.width, widget.width * 0.7),
            painter: _MeetPainter(clock, joined: widget.joined)),
      ),
    );
  }
}

class _MeetPainter extends CustomPainter {
  _MeetPainter(this.clock, {required this.joined}) : super(repaint: clock);

  final Animation<double> clock;
  final bool joined;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fw = w * .4;
    final near = joined
        ? 1.0
        : Curves.easeInOutSine
            .transform(0.5 - 0.5 * math.cos(2 * math.pi * clock.value));
    final d = near * fw * .35;
    _printAll(canvas, [
      figurePath(w * .08 + d, fw, h * .1, h),
      figurePath(w * .52 - d, fw, h * .04, h),
    ], [
      Inks.pink,
      Inks.blue
    ]);
  }

  @override
  bool shouldRepaint(_MeetPainter old) => old.joined != joined;
}

/// An empty page: one figure waiting beside a smaller one, breathing very
/// slowly, over a line of italic text.
class Waiting extends ConsumerStatefulWidget {
  const Waiting(this.message, {super.key, this.size = 72});

  final String message;
  final double size;

  @override
  ConsumerState<Waiting> createState() => _WaitingState();
}

class _WaitingState extends ConsumerState<Waiting>
    with SingleTickerProviderStateMixin, _Clocked {
  @override
  Duration get period => const Duration(seconds: 9);

  @override
  Widget build(BuildContext context) {
    sync();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
              size: Size(widget.size, widget.size),
              painter: _WaitingPainter(clock)),
        ),
      ),
      const SizedBox(height: 14),
      Text(widget.message,
          textAlign: TextAlign.center, style: serifSub(18)),
    ]);
  }
}

class _WaitingPainter extends CustomPainter {
  _WaitingPainter(this.clock) : super(repaint: clock);

  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final breathe = 0.5 - 0.5 * math.cos(2 * math.pi * clock.value);
    _printAll(canvas, [
      figurePath(w * .16, w * .42, h * (.08 + .04 * breathe), h),
      figurePath(w * .5, w * .3, h * .42, h),
    ], [
      Inks.dim(Inks.blue, .8),
      Inks.dim(Inks.orange, .8)
    ]);
  }

  @override
  bool shouldRepaint(_WaitingPainter old) => false;
}

/// Plays once each time [trigger] changes: a band of ink sweeps across and
/// uncovers the new content (Library tabs on the PC). Without motion, it
/// just switches.
class InkWipe extends ConsumerStatefulWidget {
  const InkWipe({super.key, required this.trigger, required this.child});

  final Object trigger;
  final Widget child;

  @override
  ConsumerState<InkWipe> createState() => _InkWipeState();
}

class _InkWipeState extends ConsumerState<InkWipe>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 420), value: 1);

  @override
  void didUpdateWidget(InkWipe old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger && motionAllowed(context, ref)) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(animationsSettingProvider);
    return Stack(children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) => _c.value >= 1
                ? const SizedBox.shrink()
                : CustomPaint(painter: _WipePainter(_c.value)),
          ),
        ),
      ),
    ]);
  }
}

class _WipePainter extends CustomPainter {
  _WipePainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final e = Curves.easeInOutCubic.transform(t);
    // The band's leading and trailing edges, left to right.
    final right = size.width * math.min(1, e * 1.6);
    final left = size.width * math.max(0, e * 1.6 - 0.6);
    final band = Rect.fromLTRB(left, 0, right, size.height);
    canvas.drawRect(band, Paint()..color = Uv.background);
    final edge = (right - left).clamp(0, 6).toDouble();
    canvas.drawRect(
        Rect.fromLTWH(right - edge, 0, edge, size.height),
        Paint()..color = Inks.dim(Inks.pink, .7));
  }

  @override
  bool shouldRepaint(_WipePainter old) => old.t != t;
}
