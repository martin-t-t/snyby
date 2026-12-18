import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// The shell's own focus, which holds the app-wide shortcuts. It covers the
/// whole window, so a D-pad press there moves into the page (0.9).
final shellFocusNode =
    FocusNode(debugLabel: 'shell', onKeyEvent: shellIntoThePage);

final _moves = {
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
};

/// The shell itself has the focus (nothing in the page has it yet): an
/// arrow goes to the first control, as there is no "next in a direction"
/// from a node that covers everything.
KeyEventResult shellIntoThePage(FocusNode node, KeyEvent e) {
  if (e is! KeyDownEvent ||
      !_moves.contains(e.logicalKey) ||
      FocusManager.instance.primaryFocus != node) {
    return KeyEventResult.ignored;
  }
  final first =
      node.traversalDescendants.where((n) => n.context != null).firstOrNull;
  if (first == null) return KeyEventResult.ignored;
  first.requestFocus();
  return KeyEventResult.handled;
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
