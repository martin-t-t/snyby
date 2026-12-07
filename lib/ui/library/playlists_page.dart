import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import '../widgets/track_list.dart';

class PlaylistsPage extends ConsumerWidget {
  const PlaylistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(repoProvider);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('New playlist'),
        onPressed: () async {
          final name = await promptText(context, 'New playlist', 'Name');
          if (name != null && name.isNotEmpty) await repo.createPlaylist(name);
        },
      ),
      body: ref.watch(playlistsProvider).when(
            data: (pls) => pls.isEmpty
                ? const Center(child: Text('No playlists yet'))
                : ListView.builder(
                    itemCount: pls.length,
                    itemBuilder: (context, i) {
                      final pl = pls[i];
                      return ListTile(
                        leading: const Icon(Icons.queue_music),
                        title: Text(pl.name),
                        onTap: () => context.go('/library/playlist/${pl.id}'),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'rename') {
                              final name = await promptText(context, 'Rename', 'Name',
                                  initial: pl.name);
                              if (name != null && name.isNotEmpty) {
                                await repo.renamePlaylist(pl.id, name);
                              }
                            } else if (v == 'delete') {
                              await repo.deletePlaylist(pl.id);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'rename', child: Text('Rename')),
                            PopupMenuItem(value: 'delete', child: Text('Delete')),
                          ],
                        ),
                      );
                    },
                  ),
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
          ),
    );
  }
}

class PlaylistDetailPage extends ConsumerWidget {
  const PlaylistDetailPage({super.key, required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(repoProvider);
    final player = ref.read(playerProvider);
    final entries = ref.watch(playlistTracksProvider(playlistId));
    final name = ref
            .watch(playlistsProvider)
            .value
            ?.where((p) => p.id == playlistId)
            .firstOrNull
            ?.name ??
        'Playlist';
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: entries.when(
        data: (list) => list.isEmpty
            ? const Center(child: Text('Long-press a track › Add to playlist'))
            : ReorderableListView.builder(
                itemCount: list.length,
                onReorderItem: (from, to) => repo.movePlaylistItem(
                    playlistId, list[from].item.id, to),
                itemBuilder: (context, i) {
                  final e = list[i];
                  return ListTile(
                    key: ValueKey(e.item.id),
                    title: Text(e.track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(e.track.artist, maxLines: 1),
                    onTap: () => player
                        .playTracks([for (final x in list) x.track.id], start: i),
                    trailing: IconButton(
                      tooltip: 'Remove from playlist',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => repo.removePlaylistItem(e.item.id),
                    ),
                  );
                },
              ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
    );
  }
}
