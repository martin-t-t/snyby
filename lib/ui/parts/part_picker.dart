import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/part.dart';
import '../../app/theme.dart';

/// The icon's three circles, one per part: Music top left, Anime top
/// right, TV & Series below. Where two overlap their inks print a third
/// colour, as on the icon. TV is dimmed: it isn't built yet.
///
/// With [active] and [outline], only the active part is filled and the
/// others are drawn as rings (the small switcher in the sidebar).
class PartCircles extends StatelessWidget {
  const PartCircles(
      {super.key, required this.size, this.active, this.outline = false});

  final double size;
  final AppPart? active;
  final bool outline;

  /// Centre of each circle and the radius, as shares of [size] (the icon's
  /// geometry, lib/ui/widgets/app_logo.dart).
  static const centres = {
    AppPart.music: Offset(.37, .41),
    AppPart.anime: Offset(.63, .41),
    AppPart.tv: Offset(.50, .63),
  };
  static const radius = .23;

  /// The part whose circle holds [p] (in a box of [size]), the nearest
  /// centre when circles overlap; null outside them.
  static AppPart? hit(Offset p, double size) {
    AppPart? best;
    var bestD = double.infinity;
    for (final MapEntry(key: part, value: c) in centres.entries) {
      final d = (p - c * size).distance;
      if (d <= radius * size && d < bestD) {
        best = part;
        bestD = d;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size.square(size),
      painter: _CirclesPainter(active: active, outline: outline));
}

class _CirclesPainter extends CustomPainter {
  const _CirclesPainter({required this.active, required this.outline});

  final AppPart? active;
  final bool outline;

  /// TV's ink, dimmed while it's "coming later".
  static Color ink(AppPart p) => p.available ? p.ink : Inks.dim(p.ink, .45);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    Path circle(AppPart p) => Path()
      ..addOval(Rect.fromCircle(
          center: PartCircles.centres[p]! * s,
          radius: PartCircles.radius * s));
    if (outline) {
      for (final p in AppPart.values) {
        final filled = p == active;
        canvas.drawPath(
            circle(p),
            Paint()
              ..color = filled ? ink(p) : ink(p).withValues(alpha: .8)
              ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
              ..strokeWidth = (s * .035).clamp(1.0, 3.0));
      }
      return;
    }
    const parts = AppPart.values;
    for (final p in parts) {
      canvas.drawPath(circle(p), Paint()..color = ink(p));
    }
    // Overlaps, printed: each pair, then the middle where all three meet.
    for (var i = 0; i < parts.length; i++) {
      for (var j = i + 1; j < parts.length; j++) {
        canvas
          ..save()
          ..clipPath(circle(parts[i]))
          ..drawPath(circle(parts[j]),
              Paint()..color = Inks.print(ink(parts[i]), ink(parts[j])))
          ..restore();
      }
    }
    canvas
      ..save()
      ..clipPath(circle(parts[0]))
      ..clipPath(circle(parts[1]))
      ..drawPath(
          circle(parts[2]),
          Paint()
            ..color = Inks.print(
                Inks.print(ink(parts[0]), ink(parts[1])), ink(parts[2])))
      ..restore();
  }

  @override
  bool shouldRepaint(_CirclesPainter old) =>
      old.active != active || old.outline != outline;
}

/// Shows [part] and opens its first section.
void choosePart(BuildContext context, WidgetRef ref, AppPart part) {
  if (!part.available) return;
  ref.read(partProvider.notifier).choose(part);
  context.go(part.home);
}

/// First start: "choose a part", the three circles, each one a button.
class PartPickerPage extends ConsumerWidget {
  const PartPickerPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = MediaQuery.sizeOf(context);
    final d = (size.shortestSide * .62).clamp(220.0, 420.0);
    void pick(AppPart p) => choosePart(context, ref, p);
    const labelW = 150.0;
    final beside = size.width >= d + 2 * labelW + 48;
    final circles = GestureDetector(
      onTapUp: (t) {
        final p = PartCircles.hit(t.localPosition, d);
        if (p != null) pick(p);
      },
      child: ExcludeSemantics(child: PartCircles(size: d)),
    );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('SnyBy', style: serifTitle(44, spacing: 0.3)),
              const SizedBox(height: 6),
              Text('choose a part · you can switch any time',
                  textAlign: TextAlign.center, style: serifSub(17)),
              const SizedBox(height: 28),
              if (beside)
                // As on the design: each label next to its circle.
                SizedBox(
                  width: d + 2 * labelW,
                  height: d * .86 + 70,
                  child: Stack(children: [
                    Positioned(left: labelW, top: 0, child: circles),
                    Positioned(
                        left: 0,
                        width: labelW,
                        top: d * .41 - 24,
                        child: Align(
                            alignment: Alignment.centerRight,
                            child: _PartLabel(AppPart.music, onTap: pick))),
                    Positioned(
                        right: 0,
                        width: labelW,
                        top: d * .41 - 24,
                        child: Align(
                            alignment: Alignment.centerLeft,
                            child: _PartLabel(AppPart.anime, onTap: pick))),
                    Positioned(
                        left: 0,
                        right: 0,
                        top: d * .86 + 4,
                        child: Center(
                            child: _PartLabel(AppPart.tv, onTap: pick))),
                  ]),
                )
              else ...[
                circles,
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final p in AppPart.values)
                      _PartLabel(p, onTap: pick),
                  ],
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _PartLabel extends StatelessWidget {
  const _PartLabel(this.part, {required this.onTap});

  final AppPart part;
  final ValueChanged<AppPart> onTap;

  @override
  Widget build(BuildContext context) {
    final on = part.available;
    return TextButton(
      onPressed: on ? () => onTap(part) : null,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(part.label.toLowerCase(),
            style: serifTitle(24,
                weight: FontWeight.w400, color: on ? Uv.text : Uv.muted)),
        if (!on) Text('coming later', style: serifSub(14)),
      ]),
    );
  }
}

/// The brand in the sidebar (and a small button on the phone): the
/// circles, the current part filled. Opens a menu to switch part.
class PartSwitcher extends ConsumerWidget {
  const PartSwitcher({super.key, this.compact = false});

  /// Circles only (the phone's page headers).
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final part = ref.watch(partProvider) ?? AppPart.music;
    return PopupMenuButton<AppPart>(
      tooltip: 'Switch part',
      position: PopupMenuPosition.under,
      onSelected: (p) => choosePart(context, ref, p),
      itemBuilder: (_) => [
        for (final p in AppPart.values)
          PopupMenuItem(
            value: p,
            enabled: p.available,
            child: Row(children: [
              Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                      color: p.available ? p.ink : Inks.dim(p.ink, .45),
                      shape: BoxShape.circle)),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(p.label,
                      style: TextStyle(
                          fontWeight:
                              p == part ? FontWeight.w600 : FontWeight.w400))),
              const SizedBox(width: 16),
              Text(
                  switch (p) {
                    AppPart.music => 'Ctrl+1',
                    AppPart.anime => 'Ctrl+2',
                    AppPart.tv => 'coming later',
                  },
                  style: const TextStyle(fontSize: 12, color: Uv.muted)),
            ]),
          ),
      ],
      child: Padding(
        padding: EdgeInsets.all(compact ? 6 : 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          PartCircles(size: compact ? 30 : 34, active: part, outline: true),
          if (!compact) ...[
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('SnyBy',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: serifTitle(22,
                            weight: FontWeight.w500, spacing: 0.2)),
                    Text(part.label.toLowerCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: serifSub(14)),
                  ]),
            ),
          ],
        ]),
      ),
    );
  }
}
