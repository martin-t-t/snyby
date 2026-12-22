import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/device_kind.dart';

/// The shell's own focus, which holds the app-wide shortcuts. It covers the
/// whole window, so a D-pad press there moves into the page (0.9).
final shellFocusNode =
    FocusNode(debugLabel: 'shell', onKeyEvent: shellIntoThePage);

final _moves = {
  LogicalKeyboardKey.arrowUp: TraversalDirection.up,
  LogicalKeyboardKey.arrowDown: TraversalDirection.down,
  LogicalKeyboardKey.arrowLeft: TraversalDirection.left,
  LogicalKeyboardKey.arrowRight: TraversalDirection.right,
};

/// The arrows and D-pad inside the shell.
///
/// Flutter moves the focus inside one scope only, and each page is its own
/// scope, apart from the sidebar and the player bar: on its own, the D-pad
/// could never leave the page. So the page is tried first, then the nearest
/// control on that side in the rest of the shell. From the shell itself
/// (nothing has the focus yet) an arrow goes to the page's first control.
KeyEventResult shellIntoThePage(FocusNode node, KeyEvent e) {
  final direction = _moves[e.logicalKey];
  final keys = HardwareKeyboard.instance;
  if (direction == null ||
      e is KeyUpEvent ||
      keys.isControlPressed ||
      keys.isShiftPressed ||
      keys.isAltPressed ||
      keys.isMetaPressed) {
    return KeyEventResult.ignored;
  }
  final from = FocusManager.instance.primaryFocus;
  if (from == null) return KeyEventResult.ignored;
  final scope = node.nearestScope;
  if (from == node) {
    final shown = node.traversalDescendants
        .where((n) => n is! FocusScopeNode && _isShown(n));
    final first = shown.where((n) => n.nearestScope != scope).firstOrNull ??
        shown.firstOrNull;
    if (first == null) return KeyEventResult.ignored;
    _focus(first);
    return KeyEventResult.handled;
  }
  // A text field keeps its arrows; on a handheld, up and down leave a
  // one-line field (the D-pad would be stuck in it).
  final field = from.context?.findAncestorWidgetOfExactType<EditableText>();
  if (field != null) {
    final leaves = DeviceKind.isPhone &&
        field.maxLines == 1 &&
        (direction == TraversalDirection.up ||
            direction == TraversalDirection.down);
    if (!leaves) return KeyEventResult.ignored;
  }
  final inPage = from.nearestScope != scope;
  if (inPage && from.focusInDirection(direction)) {
    return KeyEventResult.handled;
  }
  final to = _nearest(node, from, direction, otherScope: inPage);
  if (to != null) _focus(to);
  return KeyEventResult.handled;
}

void _focus(FocusNode n) =>
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(n);

/// The closest control of the shell on the [direction] side of [from], in
/// line with it first.
FocusNode? _nearest(
    FocusNode shell, FocusNode from, TraversalDirection direction,
    {required bool otherScope}) {
  final Rect a, window;
  try {
    a = from.rect;
    window = shell.rect;
  } on Object {
    return null; // not laid out
  }
  FocusNode? best;
  var bestScore = double.infinity;
  for (final n in shell.traversalDescendants) {
    if (n == from || n is FocusScopeNode) continue;
    if (otherScope && n.nearestScope == from.nearestScope) continue;
    if (n.context?.findRenderObject() case final RenderBox box
        when box.attached && box.hasSize) {
      final b = n.rect;
      if (b.isEmpty || !b.overlaps(window) || b.contains(a.center)) continue;
      final c = b.center;
      final (beyond, gap) = switch (direction) {
        TraversalDirection.left => (c.dx < a.left, a.left - b.right),
        TraversalDirection.right => (c.dx > a.right, b.left - a.right),
        TraversalDirection.up => (c.dy < a.top, a.top - b.bottom),
        TraversalDirection.down => (c.dy > a.bottom, b.top - a.bottom),
      };
      if (!beyond) continue;
      final sideways = direction == TraversalDirection.left ||
          direction == TraversalDirection.right;
      final apart = sideways
          ? math.max(b.top - a.bottom, a.top - b.bottom)
          : math.max(b.left - a.right, a.left - b.right);
      final off = sideways ? (c.dy - a.center.dy) : (c.dx - a.center.dx);
      final score =
          math.max(gap, 0) + 2 * math.max(apart, 0) + 0.1 * off.abs();
      if (score < bestScore && _isShown(n)) {
        best = n;
        bestScore = score;
      }
    }
  }
  return best;
}

/// Whether [n] is on the screen: the other sections' pages, and the pages
/// under this one, stay in the tree but are not.
bool _isShown(FocusNode n) {
  final context = n.context;
  if (context == null || !context.mounted) return false;
  var shown = true;
  context.visitAncestorElements((e) {
    final w = e.widget;
    if ((w is TickerMode && !w.enabled) || (w is Offstage && w.offstage)) {
      shown = false;
    }
    return shown;
  });
  return shown;
}

/// Shows where the focus is while the app is driven with keys: a D-pad and
/// buttons (the AYN Thor, a game controller) or a keyboard (0.9).
///
/// A pink ring is drawn over the focused control after a key press, and
/// hidden again on the next tap or click, so touch and mouse look as they
/// did. Controls as big as a page (the shell, the episode player) get none.
class FocusRing extends StatefulWidget {
  const FocusRing({super.key, required this.child});

  final Widget child;

  /// A focused control above this share of the window is a page, not a
  /// control: no ring.
  static const maxShare = 0.4;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  final _key = GlobalKey();
  bool _keyed = false;
  bool _watching = false;
  Rect? _rect;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    FocusManager.instance.addListener(_changed);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    FocusManager.instance.removeListener(_changed);
    _watching = false;
    super.dispose();
  }

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    if (!_keyed) {
      _keyed = true;
      _changed();
    }
    return false;
  }

  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent && _keyed) {
      _keyed = false;
      _changed();
    }
  }

  void _changed() {
    if (!mounted) return;
    final show = _keyed && FocusManager.instance.primaryFocus != null;
    if (show && !_watching) {
      _watching = true;
      SchedulerBinding.instance
        ..addPostFrameCallback(_watch)
        ..ensureVisualUpdate();
    } else if (!show) {
      _watching = false;
      if (_rect != null) setState(() => _rect = null);
    }
  }

  /// After each frame the app draws anyway (a list scrolls, a page
  /// animates), the ring follows its control. It never asks for frames by
  /// itself, only when the control moved.
  void _watch(Duration _) {
    if (!mounted || !_watching) return;
    final rect = _focusedRect();
    if (rect != _rect) setState(() => _rect = rect);
    SchedulerBinding.instance.addPostFrameCallback(_watch);
  }

  Rect? _focusedRect() {
    final node = FocusManager.instance.primaryFocus;
    if (node == null || node is FocusScopeNode || node == shellFocusNode) {
      return null;
    }
    final box = node.context?.findRenderObject();
    final mine = _key.currentContext?.findRenderObject();
    if (box is! RenderBox ||
        mine is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        !mine.hasSize) {
      return null;
    }
    final Rect r;
    try {
      r = MatrixUtils.transformRect(
          box.getTransformTo(mine), Offset.zero & box.size);
    } on Object {
      return null; // not under this widget (another window, a route away)
    }
    final area = mine.size.width * mine.size.height;
    if (r.isEmpty || r.width * r.height > area * FocusRing.maxShare) {
      return null;
    }
    return r;
  }

  @override
  Widget build(BuildContext context) => Stack(key: _key, children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: _RingPainter(_rect)),
          ),
        ),
      ]);
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.rect);

  final Rect? rect;

  @override
  void paint(Canvas canvas, Size size) {
    final r = rect;
    if (r == null) return;
    final rr = RRect.fromRectAndRadius(
        r.inflate(2), const Radius.circular(Uv.radiusRow));
    canvas
      ..drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = Colors.black.withValues(alpha: .6))
      ..drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = Uv.pink);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.rect != rect;
}
