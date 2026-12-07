import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../providers.dart';

/// Adaptive scaffold: NavigationRail on wide screens, NavigationBar otherwise,
/// with a persistent mini player.
class Shell extends StatelessWidget {
  const Shell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  static const _tabs = ['/library', '/import', '/settings'];

  int get _index {
    final i = _tabs.indexWhere((t) => location.startsWith(t));
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    void go(int i) => context.go(_tabs[i]);
    const destinations = [
      (Icons.library_music_outlined, Icons.library_music, 'Library'),
      (Icons.download_outlined, Icons.download, 'Import'),
      (Icons.settings_outlined, Icons.settings, 'Settings'),
    ];
    final body = Column(children: [
      Expanded(child: child),
      const MiniPlayer(),
    ]);
    if (wide) {
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: go,
            labelType: NavigationRailLabelType.all,
            destinations: [
              for (final d in destinations)
                NavigationRailDestination(
                    icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      body: SafeArea(bottom: false, child: body),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: go,
        destinations: [
          for (final d in destinations)
            NavigationDestination(
                icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3),
        ],
      ),
    );
  }
}

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider).value;
    final t = state?.nowPlaying;
    if (state == null || t == null) return const SizedBox.shrink();
    final player = ref.read(playerProvider);
    final total = state.duration.inMilliseconds;
    return Material(
      elevation: 3,
      child: InkWell(
        onTap: () => context.push('/now-playing'),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(
              value: total > 0 ? state.position.inMilliseconds / total : 0,
              minHeight: 2),
          ListTile(
            leading: const Icon(Icons.music_note),
            title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                  tooltip: 'Previous',
                  icon: const Icon(Icons.skip_previous),
                  onPressed: player.previous),
              IconButton(
                  tooltip: state.playing ? 'Pause' : 'Play',
                  icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
                  onPressed: player.togglePlay),
              IconButton(
                  tooltip: 'Next',
                  icon: const Icon(Icons.skip_next),
                  onPressed: player.next),
            ]),
          ),
        ]),
      ),
    );
  }
}
