import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/db/database.dart';
import '../../library/cover_cache.dart';
import '../../providers.dart';
import 'uv_widgets.dart';

/// The library's cover thumbnails (kept under the app's support folder).
/// iPhone: songs playing from the Music library, or whose file has no
/// cover, take the Music library's artwork; songs just found there get it
/// at once.
final coverCacheProvider = Provider<CoverCache>((ref) {
  final s = ref.watch(servicesProvider);
  final device = s.deviceLibrary;
  final cache = CoverCache(
    dir: Directory(p.join(s.paths.appSupport, 'cover_cache')),
    locate: (hash) => locateCoverSource(s.db, s.store, hash),
    fallback: device == null
        ? null
        : (hash, size) => device.artwork(hash, maxSize: size),
  );
  if (device != null) {
    device.onMatched = (hashes) => unawaited(cache.fill(hashes).then((n) {
          if (n > 0 && ref.mounted) {
            ref.read(coverEpochProvider.notifier).bump();
          }
        }));
    ref.onDispose(() => device.onMatched = null);
  }
  return cache;
});

/// Bumped when covers were written into files: covers load again.
class CoverEpoch extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final coverEpochProvider = NotifierProvider<CoverEpoch, int>(CoverEpoch.new);

/// After covers were written into files: lists and the player show the new
/// ones (album sharing is forgotten; thumbnails are keyed by file hash).
void refreshCovers(WidgetRef ref) {
  ref.read(coverCacheProvider).clearMemory();
  ref.read(coverEpochProvider.notifier).bump();
}

/// Thumbnail of a song (content hash, album key), or null.
final coverThumbProvider = FutureProvider.autoDispose
    .family<File?, (String, String?)>((ref, key) {
  ref.watch(coverEpochProvider);
  return ref.watch(coverCacheProvider).thumb(key.$1, albumKey: key.$2);
});

/// Thumbnail of an album (album, album artist), from its first songs.
final albumCoverProvider = FutureProvider.autoDispose
    .family<File?, (String, String)>((ref, key) async {
  ref.watch(coverEpochProvider);
  final s = ref.watch(servicesProvider);
  final cache = ref.watch(coverCacheProvider);
  return cache.albumThumb(await albumCoverCandidates(s.db, key.$1, key.$2));
});

/// Full-size cover of a song, for the player.
final coverFullProvider =
    FutureProvider.autoDispose.family<Uint8List?, String>((ref, hash) {
  ref.watch(coverEpochProvider);
  return ref.watch(coverCacheProvider).full(hash);
});

/// Key under which [t] shares its album's cover.
String? trackAlbumKey(Track t) =>
    CoverCache.albumKey(t.album, t.albumArtist, t.artist);

/// A song's cover thumbnail (its album's when it has none), else a
/// placeholder. Reads nothing until shown: fine in long lists.
class TrackCover extends StatelessWidget {
  const TrackCover(
      {super.key, required this.track, required this.size, this.radius = 8});

  final Track? track;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = track;
    if (t == null) return CoverPlaceholder(size: size, radius: radius);
    return CoverThumb(
        contentHash: t.contentHash,
        albumKey: trackAlbumKey(t),
        seed: t.album,
        size: size,
        radius: radius);
  }
}

/// Thumbnail of [contentHash] (shared by [albumKey]'s songs), else a
/// placeholder seeded with [seed].
class CoverThumb extends ConsumerWidget {
  const CoverThumb(
      {super.key,
      required this.contentHash,
      required this.seed,
      required this.size,
      this.albumKey,
      this.radius = 8});

  final String contentHash;
  final String? albumKey;
  final String seed;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(coverEpochProvider);
    final (known, peeked) = ref
        .watch(coverCacheProvider)
        .peek(contentHash, albumKey: albumKey);
    final file = known
        ? peeked
        : ref.watch(coverThumbProvider((contentHash, albumKey))).value;
    return CoverFileImage(
        file: file, seed: seed, size: size, radius: radius, fade: !known);
  }
}

/// An album's cover thumbnail, else a placeholder.
class AlbumCover extends ConsumerWidget {
  const AlbumCover(
      {super.key,
      required this.album,
      required this.albumArtist,
      required this.size,
      this.radius = 12});

  final String album;
  final String albumArtist;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file = album.isEmpty
        ? null
        : ref.watch(albumCoverProvider((album, albumArtist))).value;
    return CoverFileImage(
        file: file, seed: album, size: size, radius: radius, fade: true);
  }
}

/// A cover image file over its placeholder, fading in once decoded.
class CoverFileImage extends StatelessWidget {
  const CoverFileImage(
      {super.key,
      required this.file,
      required this.seed,
      required this.size,
      this.radius = 8,
      this.fade = true});

  final File? file;
  final String seed;
  final double size;
  final double radius;
  final bool fade;

  @override
  Widget build(BuildContext context) {
    final placeholder =
        CoverPlaceholder(size: size, radius: radius, seed: seed);
    final f = file;
    if (f == null) return placeholder;
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return SizedBox.square(
      dimension: size,
      child: Stack(children: [
        placeholder,
        ClipRRect(
          borderRadius:
              BorderRadius.circular(radius.clamp(0, size / 4).toDouble()),
          child: Image.file(f,
              width: size,
              height: size,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: px,
              errorBuilder: (_, _, _) => placeholder,
              frameBuilder: (context, child, frame, sync) => sync || !fade
                  ? child
                  : AnimatedOpacity(
                      opacity: frame == null ? 0 : 1,
                      duration: const Duration(milliseconds: 180),
                      child: child)),
        ),
      ]),
    );
  }
}
