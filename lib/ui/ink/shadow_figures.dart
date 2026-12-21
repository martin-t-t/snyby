import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'cover_colors.dart';
import 'figures.dart';
import 'motion.dart';

/// The figures rest (no repaint every frame) while a sheet covers them,
/// such as the queue.
class FiguresPaused extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool paused) => state = paused;
}

final figuresPausedProvider =
    NotifierProvider<FiguresPaused, bool>(FiguresPaused.new);

/// Two dark figures standing behind the cover on Now playing, like the
/// other characters' shadows on the soundtrack covers. Coloured from the
/// cover (D5); they sway slowly while music plays.
class ShadowFigures extends ConsumerStatefulWidget {
  const ShadowFigures(
      {super.key,
      required this.contentHash,
      required this.albumKey,
      required this.seed});

  final String? contentHash;
  final String? albumKey;
  final String seed;

  @override
  ConsumerState<ShadowFigures> createState() => _ShadowFiguresState();
}

class _ShadowFiguresState extends ConsumerState<ShadowFigures>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
      vsync: this, duration: const Duration(seconds: 76));

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ref
        .watch(coverShadowColorsProvider(
            (widget.contentHash, widget.albumKey, widget.seed)))
        .value;
    final move = motionAllowed(context, ref) &&
        musicPlaying(ref) &&
        !ref.watch(figuresPausedProvider);
    if (move && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!move && _clock.isAnimating) {
      _clock.stop();
    }
    if (colors == null) return const SizedBox.expand();
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
            size: Size.infinite, painter: _ShadowPainter(_clock, colors)),
      ),
    );
  }
}

class _ShadowPainter extends CustomPainter {
  _ShadowPainter(this.clock, this.colors) : super(repaint: clock);

  final Animation<double> clock;
  final (Color, Color) colors;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final t = clock.value * 2 * math.pi;
    final d1 = 8 * math.sin(t * 4.75); // ~16 s
    final d2 = -10 * math.sin(t * 4); // 19 s
    // Fade towards the foot, so the figures melt into the page.
    final fade = Paint()
      ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.white, Colors.white, Colors.transparent],
              stops: [0, 0.55, 0.95])
          .createShader(Offset.zero & size)
      ..blendMode = BlendMode.dstIn;
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawPath(figurePath(-w * .03 + d1, w * .31, h * .05, h),
        Paint()..color = colors.$1);
    canvas.drawPath(figurePath(w * .70 + d2, w * .33, 0, h),
        Paint()..color = colors.$2);
    canvas.drawRect(Offset.zero & size, fade);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShadowPainter old) => old.colors != colors;
}
