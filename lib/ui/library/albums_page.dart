import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import '../widgets/track_list.dart';

class AlbumsPage extends ConsumerWidget {
  const AlbumsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(albumsProvider).when(
          data: (albums) => albums.isEmpty
              ? const Center(child: Text('No albums'))
              : ListView.builder(
                  itemCount: albums.length,
                  itemExtent: 64,
                  itemBuilder: (context, i) {
                    final a = albums[i];
                    return ListTile(
                      leading: const Icon(Icons.album),
                      title: Text(a.album.isEmpty ? 'Unknown album' : a.album,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${a.albumArtist.isEmpty ? '' : '${a.albumArtist} · '}${a.trackCount} tracks'),
                      onTap: () => context.go(Uri(
                          path: '/library/album',
                          queryParameters: {'name': a.album, 'artist': a.albumArtist})
                          .toString()),
                    );
                  },
                ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error: $e')),
        );
  }
}

class AlbumDetailPage extends ConsumerWidget {
  const AlbumDetailPage({super.key, required this.album, required this.albumArtist});

  final String album;
  final String albumArtist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(albumTracksProvider((album, albumArtist)));
    return Scaffold(
      appBar: AppBar(
        title: Text(album.isEmpty ? 'Unknown album' : album),
        actions: [
          IconButton(
            tooltip: 'Shuffle album',
            icon: const Icon(Icons.shuffle),
            onPressed: () async {
              final list = tracks.value ?? [];
              if (list.isEmpty) return;
              final player = ref.read(playerProvider);
              await player.playTracks([for (final t in list) t.id]);
              await player.setShuffle(true);
            },
          ),
        ],
      ),
      body: tracks.when(
        data: (list) => TrackList(tracks: list, showAlbum: false),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
    );
  }
}
