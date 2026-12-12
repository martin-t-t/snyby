import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../providers.dart';
import '../widgets/h_strip.dart';
import '../widgets/track_list.dart';
import '../widgets/uv_widgets.dart';

String _artistName(String a) => a.isEmpty ? 'Unknown artist' : a;

/// The artist's picture from the catalog once fetched, else the initial.
class LibraryArtistAvatar extends ConsumerWidget {
  const LibraryArtistAvatar({super.key, required this.name, required this.size});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final initial = ArtistAvatar(name: name, size: size);
    final file = ref.watch(artistPictureProvider(name)).value;
    if (file == null) return initial;
    return ClipOval(
      child: Image.file(file,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (_, _, _) => initial),
    );
  }
}

class ArtistsPage extends ConsumerWidget {
  const ArtistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pad = pagePadding(context);
    return ref.watch(artistsProvider).when(
          data: (artists) => artists.isEmpty
              ? const Center(child: MutedText('No artists', size: 14))
              : ListView.builder(
                  padding:
                      EdgeInsets.fromLTRB(pad.left, 16, pad.right, pad.bottom),
                  itemCount: artists.length,
                  itemExtent: 58,
                  itemBuilder: (context, i) {
                    final a = artists[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(Uv.radiusRow),
                        onTap: () => context.push(Uri(
                            path: '/library/artist',
                            queryParameters: {'name': a.artist}).toString()),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(children: [
                            LibraryArtistAvatar(name: a.artist, size: 40),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(_artistName(a.artist),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600)),
                                    MutedText(plural(a.trackCount, 'track'),
                                        size: 12),
                                  ]),
                            ),
                            const Icon(Icons.chevron_right_rounded,
                                color: Uv.muted, size: 20),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error: $e')),
        );
  }
}

class ArtistDetailPage extends ConsumerWidget {
  const ArtistDetailPage(
      {super.key, required this.artist, this.base = '/library'});

  final String artist;

  /// The section it is open in: `/library`, or `/stats` (opened from
  /// Stats, so its albums open there too).
  final String base;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(artistTracksProvider(artist));
    final list = tracks.value ?? const [];
    final player = ref.read(playerProvider);
    // Albums in first-seen order, with the album artist used for the link.
    final albums = <String, String>{};
    for (final t in list) {
      if (t.album.isNotEmpty) albums.putIfAbsent(t.album, () => t.albumArtist);
    }
    final wide = isWide(context);
    final header = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackLink('Artists', onTap: () => backTo(context, '/library')),
          const SizedBox(height: 12),
          DetailHero(
            cover: (size) => LibraryArtistAvatar(name: artist, size: size * 0.85),
            kind: 'Artist',
            title: _artistName(artist),
            meta: [
              if (albums.isNotEmpty) plural(albums.length, 'album'),
              plural(list.length, 'track'),
            ].join(' · '),
            actions: playShuffleActions(
              onPlay: list.isEmpty
                  ? null
                  : () => player.playTracks([for (final t in list) t.id],
                      shuffle: false),
              onShuffle: list.isEmpty
                  ? null
                  : () => player.playTracks([for (final t in list) t.id],
                      shuffle: true),
            ),
          ),
          if (albums.isNotEmpty) ...[
            const SizedBox(height: 28),
            const SectionTitle('Albums'),
            const SizedBox(height: 12),
            HStrip(
                height: coverTileStripHeight(context, wide ? 140 : 120),
                arrowCenter: (wide ? 140 : 120) / 2,
                gap: 18,
                itemCount: albums.length,
                itemBuilder: (context, i) {
                  final name = albums.keys.elementAt(i);
                  final size = wide ? 140.0 : 120.0;
                  return SizedBox(
                    width: size,
                    child: CoverTile(
                      cover: AlbumCover(
                          album: name,
                          albumArtist: albums[name]!,
                          size: size,
                          radius: 12),
                      title: name,
                      subtitle: '',
                      onTap: () => context.push(Uri(
                          path: '$base/album',
                          queryParameters: {
                            'name': name,
                            'artist': albums[name]!,
                          }).toString()),
                    ),
                  );
                },
            ),
          ],
          const SizedBox(height: 28),
          const SectionTitle('Tracks'),
        ]);
    return Scaffold(
      body: tracks.when(
        data: (list) => TrackList(tracks: list, header: header),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
    );
  }
}
