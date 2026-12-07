import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/services.dart';
import 'data/db/database.dart';
import 'data/repo/library_repository.dart';
import 'player/player_service.dart';

/// Overridden in main() (and in tests) with the real services.
final servicesProvider =
    Provider<AppServices>((ref) => throw UnimplementedError('servicesProvider'));

final repoProvider = Provider<LibraryRepository>((ref) => ref.watch(servicesProvider).repo);
final playerProvider = Provider<PlayerService>((ref) => ref.watch(servicesProvider).player);

final tracksProvider = StreamProvider.autoDispose.family<List<Track>, String>(
    (ref, search) => ref.watch(repoProvider).watchTracks(search: search));

final albumsProvider = StreamProvider.autoDispose<List<AlbumSummary>>(
    (ref) => ref.watch(repoProvider).watchAlbums());

final artistsProvider = StreamProvider.autoDispose<List<ArtistSummary>>(
    (ref) => ref.watch(repoProvider).watchArtists());

final albumTracksProvider =
    StreamProvider.autoDispose.family<List<Track>, (String, String)>((ref, key) =>
        ref.watch(repoProvider).watchAlbumTracks(key.$1, key.$2));

final artistTracksProvider = StreamProvider.autoDispose.family<List<Track>, String>(
    (ref, artist) => ref.watch(repoProvider).watchArtistTracks(artist));

final playlistsProvider = StreamProvider.autoDispose<List<Playlist>>(
    (ref) => ref.watch(repoProvider).watchPlaylists());

final playlistTracksProvider =
    StreamProvider.autoDispose.family<List<PlaylistEntry>, String>(
        (ref, id) => ref.watch(repoProvider).watchPlaylistTracks(id));

final playerStateProvider = StreamProvider<PlayerState>((ref) {
  final player = ref.watch(playerProvider);
  return player.states;
});
