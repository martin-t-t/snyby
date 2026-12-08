import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/services.dart';
import 'data/db/database.dart';
import 'data/repo/library_repository.dart';
import 'player/player_service.dart';
import 'sync/clock_repair.dart';
import 'sync/merger.dart';
import 'sync/sync_service.dart';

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

// ------------------------------------------------------------------ sync

/// Null where sync is off (tests that don't need it).
final syncProvider =
    Provider<SyncService?>((ref) => ref.watch(servicesProvider).sync);

/// Live status per paired device id.
final peerStatusesProvider = StreamProvider<Map<String, PeerStatus>>((ref) async* {
  final sync = ref.watch(syncProvider);
  if (sync == null) return;
  yield sync.statuses;
  yield* sync.statusStream;
});

/// Paired devices, unpaired (revoked) ones left out.
final pairedPeersProvider = StreamProvider.autoDispose<List<Peer>>((ref) {
  final sync = ref.watch(syncProvider);
  if (sync == null) return Stream.value(const []);
  return sync.peers.watchPeers().map((ps) => [
        for (final p in ps)
          if (p.pausedReason != PauseReason.revoked) p,
      ]);
});

final syncLogProvider = StreamProvider.autoDispose<List<SyncLogEntry>>((ref) {
  final sync = ref.watch(syncProvider);
  if (sync == null) return Stream.value(const []);
  return sync.peers.watchLog(limit: 20);
});

final keepFullCopyProvider = FutureProvider.autoDispose<bool>((ref) async =>
    await ref.watch(syncProvider)?.optOut.keepFullCopy() ?? true);

final optedOutPlaylistsProvider = FutureProvider.autoDispose<Set<String>>(
    (ref) async => await ref.watch(syncProvider)?.optOut.optedOutPlaylists() ?? {});

final clockStateProvider = FutureProvider.autoDispose<ClockState?>(
    (ref) async => ref.watch(syncProvider)?.clockState());

/// Bytes of music in this device's store.
final librarySizeProvider = StreamProvider.autoDispose<int>((ref) {
  final db = ref.watch(servicesProvider).db;
  return db
      .customSelect(
          "SELECT COALESCE(SUM(size), 0) AS n FROM local_files "
          "WHERE source = 'store' AND missing = 0",
          readsFrom: {db.localFiles})
      .watchSingle()
      .map((r) => r.read<int>('n'));
});
