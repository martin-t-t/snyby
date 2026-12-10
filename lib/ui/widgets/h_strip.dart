import 'package:flutter/gestures.dart'
    show GestureBinding, PointerDeviceKind, PointerScrollEvent, PointerSignalEvent;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import 'uv_widgets.dart';

/// Is the desktop chrome (arrows, scrollbar) wanted here: a wide window or
/// a desktop platform.
bool _desktopChrome(BuildContext context) {
  if (isWide(context)) return true;
  return switch (Theme.of(context).platform) {
    TargetPlatform.windows ||
    TargetPlatform.linux ||
    TargetPlatform.macOS =>
      true,
    _ => false,
  };
}

/// Height of a strip of [CoverTile]s with covers of [coverSize]: the cover,
/// the gap and two lines of text, as large as the text is set.
double coverTileStripHeight(BuildContext context, double coverSize) {
  final scale = MediaQuery.textScalerOf(context);
  return coverSize + 8 + (scale.scale(14) + scale.scale(12)) * 1.45 + 6;
}

/// A horizontal row of tiles that can be scrolled with every input:
///
/// * touch keeps the native scrolling;
/// * the mouse can drag it, like a finger;
/// * the vertical mouse wheel scrolls it sideways while it can still move
///   that way, then the wheel goes back to scrolling the page, so the page
///   is never stuck under a strip (shift + wheel and trackpads scroll it
///   too);
/// * on desktop, round previous/next buttons appear while the pointer is
///   over the strip, each scrolling by about one width, and a thin
///   scrollbar shows the position.
class HStrip extends StatefulWidget {
  const HStrip({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.gap = 16,
    this.arrowCenter,
  });

  /// Height of the tiles (the scrollbar is added below it on desktop).
  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double gap;

  /// Vertical centre of the arrows, e.g. the middle of the covers; the
  /// middle of the strip when null.
  final double? arrowCenter;

  @override
  State<HStrip> createState() => _HStripState();
}

class _HStripState extends State<HStrip> {
  final _controller = ScrollController();
  var _hover = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canBack =>
      _controller.hasClients &&
      _controller.position.hasContentDimensions &&
      _controller.position.pixels > _controller.position.minScrollExtent + 0.5;

  bool get _canForward =>
      _controller.hasClients &&
      _controller.position.hasContentDimensions &&
      _controller.position.pixels < _controller.position.maxScrollExtent - 0.5;

  void _page(int direction) {
    if (!_controller.hasClients) return;
    final p = _controller.position;
    final target = (p.pixels + direction * p.viewportDimension * 0.85)
        .clamp(p.minScrollExtent, p.maxScrollExtent);
    _controller.animateTo(target,
        duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final d = event.scrollDelta;
    // Horizontal wheels and shift + wheel are handled by the list itself.
    if (d.dy == 0 || d.dx.abs() > d.dy.abs()) return;
    final p = _controller.position;
    final target =
        (p.pixels + d.dy).clamp(p.minScrollExtent, p.maxScrollExtent);
    // At the end (or past it, while overscrolled) the page scrolls.
    final moves = d.dy > 0 ? target > p.pixels + 0.5 : target < p.pixels - 0.5;
    if (!moves) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_controller.hasClients) _controller.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final desktop = _desktopChrome(context);
    final barSpace = desktop ? 12.0 : 0.0;
    Widget list = ListView.separated(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.only(bottom: barSpace),
      itemCount: widget.itemCount,
      separatorBuilder: (_, _) => SizedBox(width: widget.gap),
      itemBuilder: widget.itemBuilder,
    );
    if (desktop) {
      list = Scrollbar(
        controller: _controller,
        thickness: 4,
        radius: const Radius.circular(2),
        child: list,
      );
    }
    list = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        scrollbars: false,
        dragDevices: {
          ...ScrollConfiguration.of(context).dragDevices,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
        },
      ),
      child: Listener(onPointerSignal: _wheel, child: list),
    );
    final height = widget.height + barSpace;
    if (!desktop) return SizedBox(height: height, child: list);

    final top = (widget.arrowCenter ?? widget.height / 2) - 18;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: SizedBox(
        height: height,
        // Rebuilds the arrows as the list moves or its size changes.
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, child) =>
              NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) setState(() {});
              });
              return false;
            },
            child: Stack(children: [
              Positioned.fill(child: child!),
              Positioned(
                left: 6,
                top: top,
                child: _Arrow(
                    visible: _hover && _canBack,
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Previous',
                    onPressed: () => _page(-1)),
              ),
              Positioned(
                right: 6,
                top: top,
                child: _Arrow(
                    visible: _hover && _canForward,
                    icon: Icons.chevron_right_rounded,
                    tooltip: 'Next',
                    onPressed: () => _page(1)),
              ),
            ]),
          ),
          child: list,
        ),
      ),
    );
  }
}

/// A round previous/next button over the strip; hidden (and not
/// clickable) when the strip cannot move that way.
class _Arrow extends StatelessWidget {
  const _Arrow(
      {required this.visible,
      required this.icon,
      required this.tooltip,
      required this.onPressed});

  final bool visible;
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: Material(
            color: Uv.surface.withValues(alpha: 0.92),
            shape: const CircleBorder(side: BorderSide(color: Uv.border)),
            elevation: 3,
            child: SizedBox.square(
              dimension: 36,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 22,
                tooltip: visible ? tooltip : null,
                onPressed: visible ? onPressed : null,
                icon: Icon(icon, color: Uv.text),
              ),
            ),
          ),
        ),
      );
}

/// A section title with an optional action on the right ("See all").
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: SectionTitle(title)),
        ?action,
      ]);
}
