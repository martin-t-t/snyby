import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/db/database.dart';
import '../../providers.dart';
import 'edit_tags_page.dart';
import '../widgets/track_list.dart';
import '../ink/kit.dart';
import '../widgets/uv_widgets.dart';

String _albumName(String a) => a.isEmpty ? 'Unknown album' : a;

/// Edits every song of an album at once; follows the album if renamed.
Future<void> _editAlbum(BuildContext context, WidgetRef ref, List<Track> list,
    {String base = '/library'}) async {
  if (!await showTagEditor(context, list) || !context.mounted) return;
  final t = await ref.read(repoProvider).trackById(list.first.id);
  if (t == null || !context.mounted) return;
  if (t.album != list.first.album || t.albumArtist != list.first.albumArtist) {
    context.replace(Uri(
        path: '$base/album',
        queryParameters: {'name': t.album, 'artist': t.albumArtist}).toString());
  }
}

void _openAlbum(BuildContext context, String album, String albumArtist) =>
    context.push(Uri(
        path: '/library/album',
        queryParameters: {'name': album, 'artist': albumArtist}).toString());

class AlbumsPage extends ConsumerWidget {
  const AlbumsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pad = pagePadding(context);
    return ref.watch(albumsProvider).when(
          data: (albums) => albums.isEmpty
              ? const Center(child: Waiting('no albums yet'))
              : CoverGrid(
                  padding: EdgeInsets.fromLTRB(pad.left, 20, pad.right, pad.bottom),
                  itemCount: albums.length,
                  itemBuilder: (context, i, size) {
                    final a = albums[i];
                    return CoverTile(
                      cover: AlbumCover(
                          album: a.album,
                          albumArtist: a.albumArtist,
                          size: size,
                          radius: 12),
                      title: _albumName(a.album),
                      subtitle: a.artist,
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
      {super.key,
      required this.album,
      required this.albumArtist,
      this.base = '/library'});

  final String album;
  final String albumArtist;

  /// The section it is open in: `/library`, or `/stats` (opened from
  /// Stats, so back returns there).
  final String base;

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
                albumKey: list.isEmpty ? null : trackAlbumKey(list.first),
                seed: album,
                size: size,
                radius: 16),
            kind: 'Album',
            title: _albumName(album),
            meta: meta,
            actions: [
              ...playShuffleActions(
                onPlay: list.isEmpty
                    ? null
                    : () => player.playTracks([for (final t in list) t.id],
                        shuffle: false),
                onShuffle: list.isEmpty
                    ? null
                    : () => player.playTracks([for (final t in list) t.id],
                        shuffle: true),
              ),
              IconButton(
                tooltip: 'Edit album',
                style: uvOutlinedIconStyle,
                icon: const Icon(Icons.edit_outlined),
                onPressed: list.isEmpty
                    ? null
                    : () => _editAlbum(context, ref, list, base: base),
              ),
            ],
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
