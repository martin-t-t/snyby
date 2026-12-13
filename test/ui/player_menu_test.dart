import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/ui/anime/player_menu.dart';

/// The player's menu over a stand-in video, with a gear in "controls" that
/// can hide, as media_kit's do when the pointer leaves them.
class _Harness extends StatefulWidget {
  const _Harness({required this.hostKey, required this.controller});
  final GlobalKey<PlayerMenuHostState> hostKey;
  final MenuController controller;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  bool controls = true;
  final first = FocusNode();
  final page = FocusNode();
  int played = 0;
  int builds = 0;
  int menuBuilds = 0;

  /// Subtitle tracks, as the player finds them after the page is built.
  final subs = ValueNotifier<List<String>>(['English']);

  void hideControls() => setState(() => controls = false);

  @override
  void dispose() {
    first.dispose();
    page.dispose();
    subs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    builds++;
    return Focus(
        focusNode: page,
        autofocus: true,
        child: PlayerMenuHost(
          key: widget.hostKey,
          controller: widget.controller,
          firstItemFocus: first,
          onClose: page.requestFocus,
          refresh: subs,
          menuBuilder: (context) {
            menuBuilds++;
            return [
              MenuItemButton(
                focusNode: first,
                onPressed: () => played++,
                child: const Text('Play'),
              ),
              SubmenuButton(
                menuChildren: [
                  MenuItemButton(onPressed: () {}, child: const Text('Off')),
                  for (final s in subs.value)
                    MenuItemButton(onPressed: () {}, child: Text(s)),
                ],
                child: const Text('Subtitles'),
              ),
              MenuItemButton(
                  onPressed: () {}, child: const Text('Screenshot')),
            ];
          },
          child: Listener(
            onPointerDown: (e) {
              if (e.buttons == kSecondaryMouseButton) {
                widget.hostKey.currentState?.openAt(e.localPosition);
              }
            },
            child: ColoredBox(
              color: Colors.black,
              child: Stack(children: [
                if (controls)
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: PlayerMenuButton(
                      builder: (context, onPressed) => IconButton(
                        key: const Key('gear'),
                        icon: const Icon(Icons.settings),
                        onPressed: onPressed,
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      );
  }
}

void main() {
  late GlobalKey<PlayerMenuHostState> hostKey;
  late MenuController controller;

  Future<_HarnessState> pump(WidgetTester tester) async {
    hostKey = GlobalKey<PlayerMenuHostState>();
    controller = MenuController();
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: _Harness(hostKey: hostKey, controller: controller)),
    ));
    return tester.state<_HarnessState>(find.byType(_Harness));
  }

  testWidgets('the gear opens the menu above it, and closes it',
      (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('gear')));
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);
    final gear = tester.getRect(find.byKey(const Key('gear')));
    expect(tester.getRect(find.text('Screenshot')).bottom,
        lessThanOrEqualTo(gear.top));

    await tester.tap(find.byKey(const Key('gear')));
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsNothing);
  });

  testWidgets('the menu stays open when the controls hide', (tester) async {
    final h = await pump(tester);
    await tester.tap(find.byKey(const Key('gear')));
    await tester.pumpAndSettle();
    h.hideControls();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gear')), findsNothing);
    expect(find.text('Play'), findsOneWidget);

    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(h.played, 1);
    expect(find.text('Play'), findsNothing);
  });

  testWidgets('a right click opens the same menu where you click',
      (tester) async {
    await pump(tester);
    const at = Offset(300, 200);
    await tester.tapAt(at,
        buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Subtitles'), findsOneWidget);
    final play = tester.getRect(find.text('Play'));
    expect(play.left, greaterThan(at.dx));
    expect(play.top, greaterThan(at.dy));
    expect(play.top, lessThan(at.dy + 40));

    // A click on the video closes it.
    await tester.tapAt(const Offset(800, 600));
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsNothing);
  });

  testWidgets('a submenu opens on hover and stays while you move into it',
      (tester) async {
    await pump(tester);
    // One mouse for the right click and the hover.
    final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(300, 200));
    await mouse.down(const Offset(300, 200));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);

    await mouse.moveTo(tester.getCenter(find.text('Play')));
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(find.text('Subtitles')));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    await mouse.moveTo(tester.getCenter(find.text('English')));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
  });

  testWidgets('keyboard: the first item has the focus, Esc closes',
      (tester) async {
    final h = await pump(tester);
    await tester.tap(find.byKey(const Key('gear')));
    await tester.pumpAndSettle();
    expect(h.first.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(h.played, 1);

    await tester.tap(find.byKey(const Key('gear')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsNothing);
    expect(h.page.hasFocus, isTrue);
  });

  testWidgets('an open menu follows the player without rebuilding the page',
      (tester) async {
    final h = await pump(tester);
    final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(300, 200));
    await mouse.down(const Offset(300, 200));
    await mouse.up();
    await tester.pumpAndSettle();
    final pageBuilds = h.builds;
    final menuBuilds = h.menuBuilds;

    // The tracks mpv found once the file was read.
    h.subs.value = ['English', 'Français'];
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(find.text('Subtitles')));
    await tester.pumpAndSettle();
    expect(find.text('Français'), findsOneWidget);
    expect(h.menuBuilds, greaterThan(menuBuilds));
    expect(h.builds, pageBuilds);
  });
}
