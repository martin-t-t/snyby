import 'package:material_ui/material_ui.dart';

/// The episode player's one settings menu, for the gear button and the
/// right click (VLC-like).
///
/// The menu lives over the whole video, outside the player's controls:
/// those hide when the pointer leaves them (onto the menu), and a menu
/// built inside them closed with them. Here it stays open until an item
/// is chosen, a click lands outside it, or Esc. It opens at a small anchor
/// placed where it was asked for: above the gear, or at the pointer.
class PlayerMenuHost extends StatefulWidget {
  const PlayerMenuHost({
    super.key,
    required this.controller,
    required this.menuBuilder,
    required this.child,
    this.refresh,
    this.style,
    this.firstItemFocus,
    this.onClose,
  });

  final MenuController controller;

  /// The menu's items, built when it opens and again on [refresh] (so an
  /// open menu follows the player), never with the page around it.
  final List<Widget> Function(BuildContext context) menuBuilder;

  /// Tells that what the menu shows changed (tracks, play or pause…).
  final Listenable? refresh;
  final MenuStyle? style;

  /// The first item's focus node: it gets the focus when the menu opens,
  /// so the arrows, Enter and Esc work at once.
  final FocusNode? firstItemFocus;

  /// After the menu closed (to give the focus back to the player).
  final VoidCallback? onClose;

  /// The video and its controls.
  final Widget child;

  static PlayerMenuHostState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<PlayerMenuHostState>();

  @override
  State<PlayerMenuHost> createState() => PlayerMenuHostState();
}

class PlayerMenuHostState extends State<PlayerMenuHost> {
  /// Where the menu hangs, in this widget's coordinates.
  Rect _anchor = Rect.zero;

  bool get isOpen => widget.controller.isOpen;

  /// Opens the menu at [local] (a right click), or moves it there.
  void openAt(Offset local) => _openAt(Rect.fromLTWH(local.dx, local.dy, 0, 0));

  /// Opens the menu above the button whose context is [button], its right
  /// edge on the button's (or below it when there is no room above).
  void openFrom(BuildContext button) {
    final box = button.findRenderObject();
    final host = context.findRenderObject();
    if (box is! RenderBox || host is! RenderBox || !box.attached) {
      _openAt(Rect.fromLTWH(host is RenderBox ? host.size.width / 2 : 0,
          host is RenderBox ? host.size.height / 2 : 0, 0, 0));
      return;
    }
    final r = host.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
    _openAt(Rect.fromLTRB(r.right, r.top, r.right, r.bottom));
  }

  void close() {
    if (widget.controller.isOpen) widget.controller.close();
  }

  void _openAt(Rect anchor) {
    // Moved: closed first, so it opens again at the new place.
    if (widget.controller.isOpen) widget.controller.close();
    setState(() => _anchor = anchor);
    // Once the anchor is laid out where it now is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.open();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.controller.isOpen) {
          widget.firstItemFocus?.requestFocus();
        }
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(child: widget.child),
        Positioned.fromRect(
          rect: _anchor,
          child: widget.refresh == null
              ? _anchorMenu(context)
              : ListenableBuilder(
                  listenable: widget.refresh!,
                  builder: (context, _) => _anchorMenu(context),
                ),
        ),
      ]);

  Widget _anchorMenu(BuildContext context) => MenuAnchor(
        controller: widget.controller,
        style: widget.style,
        onClose: widget.onClose,
        menuChildren: widget.menuBuilder(context),
        child: const SizedBox.shrink(),
      );
}

/// A button that opens and closes the player's menu (the gear). [builder]
/// makes the button from the press callback.
class PlayerMenuButton extends StatefulWidget {
  const PlayerMenuButton({super.key, required this.builder});

  final Widget Function(BuildContext context, VoidCallback onPressed) builder;

  @override
  State<PlayerMenuButton> createState() => _PlayerMenuButtonState();
}

class _PlayerMenuButtonState extends State<PlayerMenuButton> {
  /// Whether the menu was open when the button was pressed: the press
  /// itself closes it (a click outside the menu), and must not reopen it.
  bool _wasOpen = false;

  void _pressed() {
    final host = PlayerMenuHost.maybeOf(context);
    if (host == null) return;
    final wasOpen = _wasOpen || host.isOpen;
    _wasOpen = false;
    if (wasOpen) {
      host.close();
    } else {
      host.openFrom(context);
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) =>
            _wasOpen = PlayerMenuHost.maybeOf(context)?.isOpen ?? false,
        child: widget.builder(context, _pressed),
      );
}
