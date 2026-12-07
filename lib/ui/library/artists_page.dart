import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import '../widgets/track_list.dart';

class ArtistsPage extends ConsumerWidget {
  const ArtistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(artistsProvider).when(
          data: (artists) => artists.isEmpty
              ? const Center(child: Text('No artists'))
              : ListView.builder(
                  itemCount: artists.length,
                  itemExtent: 56,
                  itemBuilder: (context, i) {
                    final a = artists[i];
                    return ListTile(
                      leading: const Icon(Icons.person),
                      title: Text(a.artist.isEmpty ? 'Unknown artist' : a.artist,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Text('${a.trackCount}'),
                      onTap: () => context.go(Uri(
                          path: '/library/artist',
                          queryParameters: {'name': a.artist}).toString()),
                    );
                  },
                ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error: $e')),
        );
  }
}

class ArtistDetailPage extends ConsumerWidget {
  const ArtistDetailPage({super.key, required this.artist});

  final String artist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: Text(artist.isEmpty ? 'Unknown artist' : artist)),
      body: ref.watch(artistTracksProvider(artist)).when(
            data: (list) => TrackList(tracks: list),
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
          ),
    );
  }
}
