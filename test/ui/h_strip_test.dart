import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/download/downloads.dart';
import 'package:snyby/ui/search/search_page.dart';
import 'package:snyby/ui/widgets/h_strip.dart';
import 'package:snyby/ui/widgets/uv_widgets.dart';

import 'test_services.dart';

const _desktop = Size(1264, 681);
const _phone = Size(375, 812);

final _albums = [
  for (var i = 1; i <= 12; i++)
    CatalogAlbum(
        browseId: 'MPREb_$i',
        title: i == 1
            ? 'Bakebake - Original Soundtrack, the complete collection'
            : 'Album $i',
        kind: i.isEven ? 'Single' : 'Album',
        year: 2000 + i),
];

const _song = CatalogSong(
  videoId: 'aaaaaaaaaaa',
  title: 'Get Lucky',
  artists: [ArtistRef('Daft Punk')],
  durationMs: 369000,
);

class _Catalog implements Catalog {
  @override
  Future<SearchResults> search(String query) async =>
      SearchResults(albums: _albums);
  @override
  Future<List<CatalogSong>> searchSongs(String query) async => [];
  @override
  Future<AlbumPage> album(String browseId) async => AlbumPage(
      const CatalogAlbum(
          browseId: 'MPREb_long',
          title: 'Bakebake - Original Soundtrack, the complete collection '
              'of the series and its films',
          artist: 'A composer with a rather long name',
          year: 2009),
      [for (var i = 0; i < 12; i++) _song]);
  @override
  Future<ArtistPage> artist(String browseId) async => ArtistPage(
      artist: const CatalogArtist(browseId: 'UC_x', name: 'Someone'),
      albums: _albums,
      singles: _albums);
  @override
  Future<PlaylistPage> playlist(String playlistId) async =>
      const PlaylistPage('Mix', []);
}

void setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget scaledApp(Widget home, double scale) => MaterialApp(
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: home);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump();
  }
}

/// A strip of 20 items, 150 px wide each.
Widget _strip() => MaterialApp(
    home: Scaffold(
        body: ListView(children: [
      const SizedBox(height: 40),
      HStrip(
        height: 100,
        itemCount: 20,
        itemBuilder: (_, i) =>
            SizedBox(width: 150, child: Text('Item $i')),
      ),
      const SizedBox(height: 2000),
    ])));

double _stripOffset(WidgetTester tester) => tester
    .state<ScrollableState>(find
        .descendant(of: find.byType(HStrip), matching: find.byType(Scrollable))
        .first)
    .position
    .pixels;

/// The page's vertical scrollable (not a strip's horizontal one).
final _page = find.byWidgetPredicate(
    (w) => w is Scrollable &&
        axisDirectionToAxis(w.axisDirection) == Axis.vertical).first;

double _pageOffset(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

void main() {
  testWidgets('desktop: arrows on hover, wheel and mouse drag scroll the strip',
      (tester) async {
    setSize(tester, _desktop);
    await tester.pumpWidget(_strip());
    await tester.pump();
    expect(find.byTooltip('Next'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final center = tester.getCenter(find.byType(HStrip));
    await mouse.moveTo(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    // At the start: only "Next".
    expect(find.byTooltip('Next'), findsOneWidget);
    expect(find.byTooltip('Previous'), findsNothing);

    // Clicks with the same mouse: another one leaving would end the hover.
    Future<void> click(Finder f) async {
      await mouse.moveTo(tester.getCenter(f));
      await mouse.down(tester.getCenter(f));
      await mouse.up();
    }

    await click(find.byTooltip('Next'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_stripOffset(tester), greaterThan(900));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byTooltip('Previous'), findsOneWidget);
    await click(find.byTooltip('Previous'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_stripOffset(tester), 0);

    // The vertical wheel scrolls the strip sideways, not the page.
    // A second mouse device: re-adding the hovering mouse's device asserts.
    final wheel = TestPointer(2, PointerDeviceKind.mouse, 2);
    await tester.sendEventToBinding(wheel.addPointer(location: center));
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 300)));
    await tester.pump();
    expect(_stripOffset(tester), 300);
    expect(_pageOffset(tester), 0);
    // Wheeling up at the start goes to the page (already at its top).
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, -300)));
    await tester.pump();
    expect(_stripOffset(tester), 0);

    // Dragging with the mouse scrolls it too.
    await tester.dragFrom(center, const Offset(-400, 0),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(_stripOffset(tester), greaterThan(300));

    // A big wheel turn stops at the strip's end; the page stays put.
    final strip = tester
        .state<ScrollableState>(find
            .descendant(
                of: find.byType(HStrip), matching: find.byType(Scrollable))
            .first)
        .position;
    final before = strip.pixels;
    await tester.sendEventToBinding(
        wheel.scroll(Offset(0, strip.maxScrollExtent + 100)));
    await tester.pump();
    expect(_stripOffset(tester), greaterThan(before));
    expect(_pageOffset(tester), 0);

    // At the very end the wheel scrolls the page again. The lazy list only
    // knows its real end once it gets there, so settle there first.
    for (var i = 0; i < 10 && (strip.maxScrollExtent - strip.pixels).abs() > 0.5; i++) {
      strip.jumpTo(strip.maxScrollExtent);
      await tester.pump();
    }
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 100)));
    await tester.pump();
    expect(_pageOffset(tester), 100);
    await tester.sendEventToBinding(wheel.removePointer());
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: no arrows, touch scrolls the strip', (tester) async {
    setSize(tester, _phone);
    await tester.pumpWidget(_strip());
    await tester.pump();
    await tester.drag(find.byType(HStrip), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(_stripOffset(tester), greaterThan(200));
    expect(find.byTooltip('Next'), findsNothing);
    expect(find.byTooltip('Previous'), findsNothing);
  });

  testWidgets('a cover tile darkens its cover on hover and press, no ink',
      (tester) async {
    setSize(tester, _desktop);
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 160,
                    child: CoverTile(
                      cover: const ColoredBox(
                          color: Colors.teal,
                          child: SizedBox.square(dimension: 160)),
                      title: 'Discovery',
                      subtitle: 'Album · 2001',
                      onTap: () => taps++,
                    ))))));
    Finder shade() => find.descendant(
        of: find.byType(CoverTile), matching: find.byType(ColorFiltered));
    expect(shade(), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(CoverTile)));
    await tester.pumpAndSettle();
    expect(shade(), findsOneWidget);
    // The pointer is a hand over the tile.
    final ink = tester.widget<InkWell>(find.descendant(
        of: find.byType(CoverTile), matching: find.byType(InkWell)));
    expect(ink.mouseCursor, SystemMouseCursors.click);
    expect(ink.overlayColor?.resolve({WidgetState.pressed}), Colors.transparent);

    await mouse.down(tester.getCenter(find.byType(CoverTile)));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<AnimatedScale>(find.descendant(
                of: find.byType(CoverTile),
                matching: find.byType(AnimatedScale)))
            .scale,
        0.97);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(taps, 1);

    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(shade(), findsNothing);
  });

  group('search', () {
    late AppServices s;

    Future<void> setUpServices(WidgetTester tester) async {
      s = (await tester.runAsync(() async {
        final (base, _) = await buildTestServices();
        return withDownloads(base,
            Downloads(repo: base.repo, catalog: _Catalog(), mobile: true));
      }))!;
    }

    for (final (name, size) in [('PC', _desktop), ('phone', _phone)]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('albums: strip, See all grid, Show less ($name, $scale)',
            (tester) async {
          setSize(tester, size);
          await setUpServices(tester);
          await tester.pumpWidget(scoped(s, scaledApp(const SearchPage(), scale)));
          await tester.enterText(find.byType(TextField), 'bakebake');
          await tester.pump(const Duration(milliseconds: 500));
          await settle(tester);

          expect(find.byType(HStrip), findsOneWidget);
          expect(find.textContaining('Bakebake'), findsOneWidget);
          // Off screen in the row: not built.
          expect(find.text('Album 12'), findsNothing);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('See all'));
          await settle(tester);
          expect(find.byType(HStrip), findsNothing);
          await tester.scrollUntilVisible(find.text('Album 12'), 300,
              scrollable: _page);
          expect(find.text('Album 12'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.scrollUntilVisible(find.text('Show less'), -300,
              scrollable: _page);

          await tester.tap(find.text('Show less'));
          await settle(tester);
          expect(find.byType(HStrip), findsOneWidget);
          // Back to the top, where the filters are.
          tester.state<ScrollableState>(_page).position.jumpTo(0);
          await tester.pump();

          // The Albums filter shows them all in the grid.
          await tester.tap(find.text('Albums').first);
          await settle(tester);
          expect(find.byType(HStrip), findsNothing);
          expect(find.text('Show less'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await disposeTestServices(tester, s);
        });

        testWidgets('a catalog album page fits ($name, $scale)',
            (tester) async {
          setSize(tester, size);
          await setUpServices(tester);
          await tester.pumpWidget(scoped(
              s, scaledApp(const SearchAlbumPage(browseId: 'MPREb_long'), scale)));
          await settle(tester);
          expect(find.textContaining('Bakebake'), findsOneWidget);
          expect(find.text('Download album'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await disposeTestServices(tester, s);
        });

        testWidgets('an artist page: two strips with See all ($name, $scale)',
            (tester) async {
          setSize(tester, size);
          await setUpServices(tester);
          await tester.pumpWidget(scoped(
              s, scaledApp(const SearchArtistPage(browseId: 'UC_x'), scale)));
          await settle(tester);
          expect(find.byType(HStrip), findsWidgets);
          expect(find.text('See all'), findsWidgets);
          expect(tester.takeException(), isNull);
          await disposeTestServices(tester, s);
        });
      }
    }
  });
}
