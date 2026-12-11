import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../providers.dart';
import '../ink/kit.dart';
import '../ink/page_header.dart';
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
            child: Consumer(builder: (context, ref, _) {
              // The whole library, as the Tracks tab with no search shows it.
              final tracks = ref.watch(tracksProvider('')).value?.length;
              return PageHeader(
            title: 'Library',
            subtitle: tracks == null ? null : plural(tracks, 'track'),
            padding: EdgeInsets.zero,
            actions: [
              if (wide)
                FilledButton.icon(
                  onPressed: () => goSection(context, '/import'),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Import'),
                )
              else ...[
                IconButton(
                  tooltip: 'Stats',
                  style: uvOutlinedIconStyle,
                  icon: const Icon(Icons.bar_chart_rounded),
                  onPressed: () => goSection(context, '/stats'),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Import',
                  style: uvOutlinedIconStyle,
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => goSection(context, '/import'),
                ),
              ],
            ]);
            }),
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
                    // The 8 px gap between pills is inside each tab (right
                    // side) but outside the pill: the indicator stops before
                    // it, so the label sits in the middle of its pill.
                    labelPadding: EdgeInsets.zero,
                    indicatorPadding: const EdgeInsets.only(right: 8),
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
                            padding: const EdgeInsets.only(left: 14, right: 22),
                            child: Text(t.text!),
                          ),
                        ),
                    ],
                  ),
          ),
          Expanded(
            child: Builder(builder: (context) {
              const view = TabBarView(children: [
                TracksPage(),
                AlbumsPage(),
                ArtistsPage(),
                PlaylistsPage(),
              ]);
              // On the PC a tab click wipes in ink; the phone keeps its swipe.
              if (!wide) return view;
              final tabs = DefaultTabController.of(context);
              return ListenableBuilder(
                  listenable: tabs,
                  builder: (context, child) =>
                      InkWipe(trigger: tabs.index, child: child!),
                  child: view);
            }),
          ),
        ]),
      ),
    );
  }
}
