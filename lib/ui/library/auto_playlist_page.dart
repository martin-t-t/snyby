import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repo/auto_playlists.dart';
import '../../providers.dart';
import '../widgets/playlist_cover.dart';
import '../widgets/track_list.dart';
import '../widgets/uv_widgets.dart';

/// A playlist SnyBy fills by itself: played like the others, not edited.
class AutoPlaylistPage extends ConsumerWidget {
  const AutoPlaylistPage({super.key, required this.list});

  /// Null for a link to one that does not exist.
  final AutoPlaylist? list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auto = list;
    void back() => backTo(context, '/library');
    if (auto == null) {
      return Scaffold(
        body: NotFoundView('This playlist isn’t here any more.',
            back: 'Playlists', onBack: back),
      );
    }
    final player = ref.read(playerProvider);
    return Scaffold(
      body: ref.watch(autoPlaylistProvider(auto)).when(
            data: (tracks) {
              final ids = [for (final t in tracks) t.id];
              return TrackList(
                tracks: tracks,
                showAdded: auto == AutoPlaylist.recent,
                header: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      BackLink('Playlists', onTap: back),
                      const SizedBox(height: 12),
                      DetailHero(
                        cover: (size) => PlaylistCover(
                            name: auto.title,
                            style: auto.coverStyle,
                            size: size,
                            radius: 16),
                        kind: 'Automatic playlist',
                        title: auto.title,
                        meta: [
                          plural(tracks.length, 'track'),
                          if (tracks.isNotEmpty)
                            formatTotal(tracks.map((t) => t.durationMs)),
                        ].join(' · '),
                        actions: playShuffleActions(
                          onPlay: ids.isEmpty
                              ? null
                              : () => player.playTracks(ids, shuffle: false),
                          onShuffle: ids.isEmpty
                              ? null
                              : () => player.playTracks(ids, shuffle: true),
                        ),
                      ),
                      if (tracks.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Center(child: MutedText(auto.empty, size: 14)),
                        ),
                    ]),
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
          ),
    );
  }
}
