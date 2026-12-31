import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'app/services.dart';
import 'app/updates.dart';
import 'app/tray.dart';
import 'catalog/ytmusic.dart';
import 'data/db/database.dart';
import 'data/repo/auto_playlists.dart';
import 'data/repo/library_repository.dart';
import 'data/repo/stats_repository.dart';
import 'download/download_queue.dart';
import 'download/downloads.dart';
import 'download/fetcher.dart';
import 'download/soulseek.dart';
import 'download/tool_manager.dart';
import 'download/upgrade.dart';
import 'import/sources.dart';
import 'library/artist_pictures.dart';
import 'library/device_library.dart';
import 'library/device_music_library.dart';
import 'library/musicbrainz.dart';
import 'player/crossfade.dart';
import 'player/equalizer.dart';
import 'player/player_service.dart';
import 'sync/clock_repair.dart';
import 'sync/merger.dart';
import 'sync/pairing.dart';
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

/// Library artist pictures, from the catalog (null without downloads).
final artistPicturesProvider = Provider<ArtistPictures?>((ref) {
  final s = ref.watch(servicesProvider);
  final d = s.downloads;
  if (d == null) return null;
  final c = d.catalog;
  return ArtistPictures(
    dir: Directory(p.join(s.paths.appSupport, 'artist_pictures')),
    lookup: c is YtMusicCatalog
        ? c.searchArtists
        : (name) async => (await c.search(name)).artists,
    fetcher: d.fetcher,
  );
});

/// One artist's picture file, or null: the initial is shown instead.
/// A found picture is kept; none (offline, a failed lookup) is asked again
/// the next time the artist shows.
final artistPictureProvider =
    FutureProvider.autoDispose.family<File?, String>((ref, name) async {
  final file = await ref.watch(artistPicturesProvider)?.picture(name);
  if (file != null && ref.mounted) ref.keepAlive();
  return file;
});

/// Bytes of every track in the library, and of the files on this device.
final libraryBytesProvider = StreamProvider.autoDispose<LibrarySize>(
    (ref) => ref.watch(repoProvider).watchLibrarySize());

final albumTracksProvider =
    StreamProvider.autoDispose.family<List<Track>, (String, String)>((ref, key) =>
        ref.watch(repoProvider).watchAlbumTracks(key.$1, key.$2));

final artistTracksProvider = StreamProvider.autoDispose.family<List<Track>, String>(
    (ref, artist) => ref.watch(repoProvider).watchArtistTracks(artist));

final playlistsProvider = StreamProvider.autoDispose<List<Playlist>>(
    (ref) => ref.watch(repoProvider).watchPlaylists());

/// The songs of a playlist SnyBy fills by itself.
final autoPlaylistProvider =
    StreamProvider.autoDispose.family<List<Track>, AutoPlaylist>((ref, list) =>
        AutoPlaylists(ref.watch(servicesProvider).db).watch(list));

final playlistTracksProvider =
    StreamProvider.autoDispose.family<List<PlaylistEntry>, String>(
        (ref, id) => ref.watch(repoProvider).watchPlaylistTracks(id));

/// Items with their track, or the wanted song they wait for (M3).
final playlistRowsProvider =
    StreamProvider.autoDispose.family<List<PlaylistRow>, String>(
        (ref, id) => ref.watch(repoProvider).watchPlaylistRows(id));

final favoriteProvider = StreamProvider.autoDispose.family<bool, String>(
    (ref, trackId) => ref.watch(repoProvider).watchFavorite(trackId));

/// Listening stats for one period, updated as songs are played (M4).
final statsProvider =
    StreamProvider.autoDispose.family<StatsSummary, StatsPeriod>(
        (ref, period) =>
            StatsRepository(ref.watch(servicesProvider).db).watch(period));

/// The music play history, newest first, from every device (0.8.14).
final playHistoryProvider = StreamProvider.autoDispose<List<RecentPlay>>(
    (ref) => StatsRepository(ref.watch(servicesProvider).db).watchHistory());

/// This device's name as the user set it (Sync › This device), shown
/// everywhere; the name from first start until renamed.
final deviceNameProvider = FutureProvider.autoDispose<String>((ref) async {
  final s = ref.watch(servicesProvider);
  return await s.repo.pref('device_name') ?? s.identity.deviceName;
});

final playerStateProvider = StreamProvider<PlayerState>((ref) async* {
  final player = ref.watch(playerProvider);
  // The current state first: a queue restored before the UI started listening
  // must show (states only carries later changes).
  yield player.state;
  yield* player.states;
});

/// Songs already in the iPhone's own Music library (iPhone only).
final deviceLibraryProvider = Provider<DeviceLibrary?>(
    (ref) => ref.watch(servicesProvider).deviceLibrary);

/// "Use songs already on this iPhone" (on unless turned off).
final useDeviceLibraryProvider = FutureProvider.autoDispose<bool>(
    (ref) async => await ref.watch(deviceLibraryProvider)?.enabled() ?? false);

/// Whether SnyBy may read the iPhone's Music library.
final deviceLibraryAccessProvider = FutureProvider.autoDispose<MusicAccess>(
    (ref) async =>
        await ref.watch(deviceLibraryProvider)?.access() ??
        MusicAccess.unavailable);

/// The tracks playing from the iPhone's Music library, not downloaded.
final deviceLibraryTracksProvider =
    StreamProvider.autoDispose<List<Track>>((ref) =>
        ref.watch(deviceLibraryProvider)?.watchMatched() ??
        Stream.value(const []));

// ------------------------------------------------------------------ sync

/// Null where sync is off (tests that don't need it).
final syncProvider =
    Provider<SyncService?>((ref) => ref.watch(servicesProvider).sync);

/// A device that joined this one's pairing code, waiting to be confirmed
/// here (see [SyncService.pendingPairing]).
final pendingPairingProvider = StreamProvider<PairedDevice?>((ref) async* {
  final sync = ref.watch(syncProvider);
  if (sync == null) return;
  yield sync.pendingPairing;
  yield* sync.pendingPairingStream;
});

/// Live status of one sync (music, anime) per paired device id.
final peerStatusesProvider =
    StreamProvider.family<Map<String, PeerStatus>, SyncDomain>(
        (ref, domain) async* {
  final sync = ref.watch(syncProvider);
  if (sync == null) return;
  yield sync.statusesOf(domain);
  yield* sync.statusStream
      .where((d) => d == domain)
      .map((_) => sync.statusesOf(domain));
});

/// Whether a sync is on on this device (Music's or Anime's Sync page).
final syncEnabledProvider = FutureProvider.autoDispose.family<bool, SyncDomain>(
    (ref, domain) async {
  final sync = ref.watch(syncProvider);
  if (sync == null) return false;
  return sync.enabled(domain);
});

/// How far one sync got with each paired device (last synced), by id.
final peerDomainsProvider = StreamProvider.autoDispose
    .family<Map<String, PeerDomain>, SyncDomain>((ref, domain) {
  final sync = ref.watch(syncProvider);
  if (sync == null) return Stream.value(const {});
  return sync.peers.watchDomain(domain.wire);
});

/// This device's changes of one sync each paired device was not sent yet.
final pendingChangesProvider = StreamProvider.autoDispose
    .family<Map<String, int>, SyncDomain>((ref, domain) {
  final sync = ref.watch(syncProvider);
  if (sync == null) return Stream.value(const {});
  return sync.peers.watchPending(domain.wire, domain.entities);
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

/// One sync's recent activity, with what is about both (pairing).
final syncLogProvider = StreamProvider.autoDispose
    .family<List<SyncLogEntry>, SyncDomain>((ref, domain) {
  final sync = ref.watch(syncProvider);
  if (sync == null) return Stream.value(const []);
  return sync.peers.watchLog(limit: 20, domain: domain.wire);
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

// ------------------------------------------------------------- downloads

/// Null in tests that don't need search.
final downloadsProvider =
    Provider<Downloads?>((ref) => ref.watch(servicesProvider).downloads);

final searchResultsProvider =
    FutureProvider.autoDispose.family<SearchResults, String>((ref, q) async {
  final d = ref.watch(downloadsProvider);
  if (d == null || q.trim().isEmpty) return const SearchResults();
  return d.catalog.search(q.trim());
});

final songSearchProvider =
    FutureProvider.autoDispose.family<List<CatalogSong>, String>((ref, q) async {
  final d = ref.watch(downloadsProvider);
  if (d == null || q.trim().isEmpty) return const [];
  return d.catalog.searchSongs(q.trim());
});

final catalogAlbumProvider = FutureProvider.autoDispose
    .family<AlbumPage, String>((ref, id) => ref.watch(downloadsProvider)!.catalog.album(id));

final catalogArtistProvider = FutureProvider.autoDispose
    .family<ArtistPage, String>((ref, id) => ref.watch(downloadsProvider)!.catalog.artist(id));

/// A YouTube playlist from search ("VLPL…"), its titles cleaned.
final catalogPlaylistProvider = FutureProvider.autoDispose
    .family<PlaylistPage, String>((ref, id) => ref.watch(downloadsProvider)!.catalog.playlist(id));

/// Status per catalog source key (search badges).
final songStatusesProvider =
    StreamProvider.autoDispose<Map<String, SongStatus>>((ref) {
  final d = ref.watch(downloadsProvider);
  return d == null ? Stream.value(const {}) : d.statuses();
});

final wantedSongsProvider = StreamProvider.autoDispose<List<WantedSong>>(
    (ref) => ref.watch(repoProvider).watchWanted());

final queueStateProvider = StreamProvider.autoDispose<QueueState>((ref) async* {
  final q = ref.watch(downloadsProvider)?.queue;
  if (q == null) return;
  yield q.state;
  yield* q.states;
});

final upgradeQualityProvider = FutureProvider.autoDispose<UpgradeQuality?>(
    (ref) async => ref.watch(downloadsProvider)?.quality());

final downloadForOthersProvider = FutureProvider.autoDispose<bool>(
    (ref) async => await ref.watch(downloadsProvider)?.downloadForOthers() ?? true);

final soulseekCellularProvider = FutureProvider.autoDispose<bool>(
    (ref) async => await ref.watch(downloadsProvider)?.soulseekOnCellular() ?? false);

final toolStatusesProvider = FutureProvider.autoDispose<List<ToolStatus>>(
    (ref) async => await ref.watch(downloadsProvider)?.tools?.statuses() ?? const []);

final soulseekStatusProvider =
    FutureProvider.autoDispose<(SlskdServerState?, SoulseekCredentials?)>(
        (ref) async {
  final s = ref.watch(downloadsProvider)?.soulseek;
  if (s == null) return (null, null);
  return (await s.status(), await s.account.current());
});

/// Windows: closing the window keeps SnyBy in the tray (R8).
final keepInTrayProvider = FutureProvider.autoDispose<bool>(
    (ref) => DesktopTray.keepRunning(ref.watch(repoProvider)));

/// Where an imported playlist came from ("Update from …").
final importSourceProvider = FutureProvider.autoDispose
    .family<ImportSite?, String>((ref, playlistId) async =>
        ref.watch(downloadsProvider)?.imports.sourceOf(playlistId));

/// MusicBrainz lookups (D8), one client so its 1 request/second holds.
final musicBrainzProvider = Provider<MusicBrainz>(
    (ref) => MusicBrainz(IoFetcher(userAgent: musicBrainzUserAgent)));

/// The equalizer's state (M4), as it changes.
final eqStateProvider = StreamProvider.autoDispose<EqState>((ref) async* {
  final eq = ref.watch(servicesProvider).eq;
  if (eq == null) return;
  yield eq.state;
  yield* eq.changes;
});

/// Crossfade settings (M4), as they change.
final crossfadeProvider = StreamProvider.autoDispose<CrossfadeSettings>((ref) async* {
  final s = ref.watch(servicesProvider).crossfade;
  if (s == null) return;
  yield s;
  yield* s.changes;
});

/// A newer SnyBy found by the update check (Windows, M4), or null.
class AvailableUpdateNotifier extends Notifier<AvailableUpdate?> {
  @override
  AvailableUpdate? build() => null;

  void found(AvailableUpdate? u) => state = u;
}

final availableUpdateProvider =
    NotifierProvider<AvailableUpdateNotifier, AvailableUpdate?>(
        AvailableUpdateNotifier.new);
