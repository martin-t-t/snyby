import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../widgets/uv_widgets.dart';
import 'albums_page.dart';
import 'artists_page.dart';
import 'playlists_page.dart';
import 'tracks_page.dart';

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final pad = pagePadding(context);
    const tabs = [
      Tab(text: 'Tracks'),
      Tab(text: 'Albums'),
      Tab(text: 'Artists'),
      Tab(text: 'Playlists'),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(pad.left, pad.top, pad.right, 12),
            child: Row(children: [
              Expanded(child: PageTitle('Library', size: wide ? 28 : 30)),
              if (wide)
                FilledButton.icon(
                  onPressed: () => context.go('/import'),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Import'),
                )
              else
                IconButton(
                  tooltip: 'Import',
                  style: uvOutlinedIconStyle,
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => context.go('/import'),
                ),
            ]),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad.left),
            child: wide
                ? const TabBar(
                    isScrollable: true,
                    labelPadding: EdgeInsets.only(right: 24),
                    // The hover box would cover the label and the gap
                    // after it, lopsided: the underline is enough.
                    overlayColor: WidgetStatePropertyAll(Colors.transparent),
                    tabs: tabs)
                : TabBar(
                    isScrollable: true,
                    dividerHeight: 0,
                    labelPadding: const EdgeInsets.only(right: 8),
                    indicatorSize: TabBarIndicatorSize.tab,
                    indicator: BoxDecoration(
                      color: Uv.tint,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    labelColor: Uv.accentText,
                    labelStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                    unselectedLabelStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                    splashBorderRadius: BorderRadius.circular(999),
                    tabs: [
                      for (final t in tabs)
                        Tab(
                          height: 36,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Text(t.text!),
                          ),
                        ),
                    ],
                  ),
          ),
          const Expanded(
            child: TabBarView(children: [
              TracksPage(),
              AlbumsPage(),
              ArtistsPage(),
              PlaylistsPage(),
            ]),
          ),
        ]),
      ),
    );
  }
}
