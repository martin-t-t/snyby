import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import '../widgets/track_list.dart';
import '../widgets/uv_widgets.dart';

String _albumName(String a) => a.isEmpty ? 'Unknown album' : a;

void _openAlbum(BuildContext context, String album, String albumArtist) =>
    context.go(Uri(
        path: '/library/album',
        queryParameters: {'name': album, 'artist': albumArtist}).toString());

class AlbumsPage extends ConsumerWidget {
  const AlbumsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pad = pagePadding(context);
    return ref.watch(albumsProvider).when(
          data: (albums) => albums.isEmpty
              ? const Center(child: MutedText('No albums', size: 14))
              : CoverGrid(
                  padding: EdgeInsets.fromLTRB(pad.left, 20, pad.right, pad.bottom),
                  itemCount: albums.length,
                  itemBuilder: (context, i, size) {
                    final a = albums[i];
                    return CoverTile(
                      cover: CoverPlaceholder(
                          size: size, radius: 12, seed: a.album),
                      title: _albumName(a.album),
                      subtitle: a.albumArtist,
                      onTap: () => _openAlbum(context, a.album, a.albumArtist),
                    );
                  },
                ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error: $e')),
        );
  }
}

class AlbumDetailPage extends ConsumerWidget {
  const AlbumDetailPage(
      {super.key, required this.album, required this.albumArtist});

  final String album;
  final String albumArtist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(albumTracksProvider((album, albumArtist)));
    final list = tracks.value ?? const [];
    final player = ref.read(playerProvider);
    final years = {
      for (final t in list)
        if (t.year != null) t.year!
    };
    final meta = [
      if (albumArtist.isNotEmpty) albumArtist,
      if (years.length == 1) '${years.first}',
      plural(list.length, 'track'),
      if (list.isNotEmpty) formatTotal(list.map((t) => t.durationMs)),
    ].join(' · ');
    final pad = pagePadding(context);
    final header = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackLink('Albums', onTap: () => backTo(context, '/library')),
          const SizedBox(height: 12),
          DetailHero(
            cover: (size) => Artwork(
                contentHash: list.isEmpty ? null : list.first.contentHash,
                seed: album,
                size: size,
                radius: 16),
            kind: 'Album',
            title: _albumName(album),
            meta: meta,
            actions: playShuffleActions(
              onPlay: list.isEmpty
                  ? null
                  : () => player.playTracks([for (final t in list) t.id]),
              onShuffle: list.isEmpty
                  ? null
                  : () async {
                      await player.playTracks([for (final t in list) t.id]);
                      await player.setShuffle(true);
                    },
            ),
          ),
        ]);
    return Scaffold(
      body: tracks.when(
        data: (list) => TrackList(
          tracks: list,
          showAlbum: false,
          showCovers: false,
          numbering: TrackNumbering.trackNo,
          header: header,
          padding: pad,
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
    );
  }
}
