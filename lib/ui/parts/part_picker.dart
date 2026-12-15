import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/part.dart';
import '../../app/theme.dart';
import '../../providers.dart';

/// The icon's three circles, one per part: Music top left, Anime top
/// right, TV & Series below. Where two overlap their inks print a third
/// colour, as on the icon. TV is dimmed: it isn't built yet.
///
/// With [active] and [outline], only the active part is filled and the
/// others are drawn as rings (the small switcher in the sidebar).
class PartCircles extends StatelessWidget {
  const PartCircles(
      {super.key,
      required this.size,
      this.active,
      this.outline = false,
      this.lift = const {}});

  final double size;
  final AppPart? active;
  final bool outline;

  /// Hover, per part, from 0 to 1: that circle swells and moves out a
  /// little, its ink lightens, and the other two dim (the part picker).
  final Map<AppPart, double> lift;

  /// Centre of each circle and the radius, as shares of [size] (the icon's
  /// geometry, lib/ui/widgets/app_logo.dart).
  static const centres = {
    AppPart.music: Offset(.37, .41),
    AppPart.anime: Offset(.63, .41),
    AppPart.tv: Offset(.50, .63),
  };
  static const radius = .23;

  /// The middle of the three centres: a lifted circle moves away from it.
  static const _mid = Offset(.5, .4833);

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
      painter:
          _CirclesPainter(active: active, outline: outline, lift: lift));
}

class _CirclesPainter extends CustomPainter {
  const _CirclesPainter(
      {required this.active, required this.outline, required this.lift});

  final AppPart? active;
  final bool outline;
  final Map<AppPart, double> lift;

  /// TV's ink, dimmed while it's "coming later".
  static Color baseInk(AppPart p) =>
      p.available ? p.ink : Inks.dim(p.ink, .45);

  double _t(AppPart p) => lift[p] ?? 0;

  /// The ink as hovered: lighter when lifted, dimmer when another is.
  Color ink(AppPart p) {
    var others = 0.0;
    for (final q in AppPart.values) {
      if (q != p && _t(q) > others) others = _t(q);
    }
    final c = Color.lerp(baseInk(p), const Color(0xFFFFFFFF), .14 * _t(p))!;
    return Inks.dim(c, 1 - .22 * others);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    Path circle(AppPart p) {
      final t = _t(p);
      final c = PartCircles.centres[p]!;
      return Path()
        ..addOval(Rect.fromCircle(
            center: (c + (c - PartCircles._mid) * (.10 * t)) * s,
            radius: PartCircles.radius * s * (1 + .05 * t)));
    }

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
      old.active != active ||
      old.outline != outline ||
      AppPart.values.any((p) => old._t(p) != _t(p));
}

/// Shows [part] and opens its first section.
void choosePart(BuildContext context, WidgetRef ref, AppPart part) {
  if (!part.available) return;
  // Each part is apart (0.7.8): Anime has no music bar, so a song
  // pauses, and goes on from Music's bar on the way back.
  if (part != AppPart.music) {
    final music = ref.read(playerProvider);
    if (music.state.playing) unawaited(music.pause());
  }
  ref.read(partProvider.notifier).choose(part);
  context.go(part.home);
}

/// First start: "choose a part", the three circles, each one a button.
/// Pointing at a circle or its name lifts that circle and lights its name.
class PartPickerPage extends ConsumerStatefulWidget {
  const PartPickerPage({super.key});

  @override
  ConsumerState<PartPickerPage> createState() => _PartPickerPageState();
}

class _PartPickerPageState extends ConsumerState<PartPickerPage>
    with TickerProviderStateMixin {
  late final _lift = {
    for (final p in AppPart.values)
      p: AnimationController(
          vsync: this, duration: const Duration(milliseconds: 280)),
  };
  late final _anim = Listenable.merge(_lift.values.toList());
  AppPart? _hover;

  /// Lifts [p] (null: none) and lowers the others.
  void _setHover(AppPart? p) {
    if (p == _hover) return;
    setState(() => _hover = p);
    final still = MediaQuery.of(context).disableAnimations;
    for (final MapEntry(key: q, value: c) in _lift.entries) {
      final to = q == p ? 1.0 : 0.0;
      if (still) {
        c.value = to;
      } else {
        unawaited(c.animateTo(to, curve: Curves.easeOutCubic));
      }
    }
  }

  /// A label's pointer or focus: lifts its part, or lets it go.
  void _labelHover(AppPart p, bool on) {
    if (on) {
      _setHover(p);
    } else if (_hover == p) {
      _setHover(null);
    }
  }

  @override
  void dispose() {
    for (final c in _lift.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _anim,
      builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final d = (size.shortestSide * .62).clamp(220.0, 420.0);
    void pick(AppPart p) => choosePart(context, ref, p);
    const labelW = 150.0;
    final beside = size.width >= d + 2 * labelW + 48;
    final lift = {for (final e in _lift.entries) e.key: e.value.value};
    Widget label(AppPart p, Offset toward) => _PartLabel(p,
        lift: lift[p]!,
        toward: toward,
        onTap: pick,
        onHover: (on) => _labelHover(p, on));
    final circles = MouseRegion(
      cursor: _hover?.available ?? false
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      onHover: (e) => _setHover(PartCircles.hit(e.localPosition, d)),
      onExit: (_) => _setHover(null),
      child: GestureDetector(
        onTapUp: (t) {
          final p = PartCircles.hit(t.localPosition, d);
          if (p != null) pick(p);
        },
        child: ExcludeSemantics(child: PartCircles(size: d, lift: lift)),
      ),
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
                            child: label(AppPart.music, const Offset(1, 0)))),
                    Positioned(
                        right: 0,
                        width: labelW,
                        top: d * .41 - 24,
                        child: Align(
                            alignment: Alignment.centerLeft,
                            child: label(AppPart.anime, const Offset(-1, 0)))),
                    Positioned(
                        left: 0,
                        right: 0,
                        top: d * .86 + 4,
                        child: Center(
                            child: label(AppPart.tv, const Offset(0, -1)))),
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
                    for (final p in AppPart.values) label(p, Offset.zero),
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
  const _PartLabel(this.part,
      {required this.onTap,
      required this.onHover,
      this.lift = 0,
      this.toward = Offset.zero});

  final AppPart part;
  final ValueChanged<AppPart> onTap;
  final ValueChanged<bool> onHover;

  /// 0 to 1, with its circle: the name takes the part's ink, opens up and
  /// leans toward its circle ([toward], a direction).
  final double lift;
  final Offset toward;

  @override
  Widget build(BuildContext context) {
    final on = part.available;
    final lit = Color.lerp(part.ink, const Color(0xFFFFFFFF), .3)!;
    final color = on
        ? Color.lerp(Uv.text, lit, lift)!
        : Color.lerp(Uv.muted, Uv.text, .5 * lift)!;
    return MouseRegion(
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: Transform.translate(
        offset: toward * (8 * lift),
        child: TextButton(
          style: TextButton.styleFrom(overlayColor: Colors.transparent),
          onPressed: on ? () => onTap(part) : null,
          onFocusChange: onHover,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(part.label.toLowerCase(),
                style: serifTitle(24,
                    weight: FontWeight.w400,
                    spacing: .12 + .05 * lift,
                    color: color)),
            if (!on) Text('coming later', style: serifSub(14)),
          ]),
        ),
      ),
    );
  }
}

/// The brand in the sidebar (and a small button on the phone): the
/// circles, the current part filled. Opens a menu to switch part.
class PartSwitcher extends ConsumerWidget {
  const PartSwitcher({super.key, this.compact = false});

  /// Circles only (the phone, at the top right of every page).
  final bool compact;

  /// The width the phone's pages keep free on their header's right for
  /// the switcher drawn over them (with its gap).
  static const phoneSlot = 46.0;

  /// Where the phone's switcher sits, from the top right of the page area:
  /// lined up with the page padding (20) less its own padding (6).
  static const phoneTop = 4.0, phoneRight = 14.0;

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
              if (!p.available) ...[
                const SizedBox(width: 16),
                const Text('coming later',
                    style: TextStyle(fontSize: 12, color: Uv.muted)),
              ],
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
