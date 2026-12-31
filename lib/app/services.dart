import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../catalog/ytmusic.dart';
import '../core/device_kind.dart';
import '../core/hlc.dart';
import '../core/logging.dart';
import '../core/platform_paths.dart';
import '../data/db/database.dart';
import '../data/repo/device_identity.dart';
import '../data/repo/library_repository.dart';
import '../download/downloads.dart';
import '../download/fetcher.dart';
import '../download/process_runner.dart';
import '../download/tool_manager.dart';
import '../library/content_store.dart';
import '../library/device_library.dart';
import '../library/device_music_library.dart';
import '../library/importer.dart';
import '../library/loudness_service.dart';
import '../library/tag_reader.dart';
import '../player/audio_engine.dart';
import '../player/crossfade.dart';
import '../player/device_library_playback.dart';
import '../player/equalizer.dart';
import '../player/even_volume.dart';
import '../player/player_service.dart';
import '../player/system_volume.dart';
import '../sync/credentials.dart';
import '../sync/discovery.dart';
import '../sync/sync_service.dart';
import 'android_installer.dart';
import 'quit.dart';
import 'updates.dart';

final _log = Logger('services');

/// Everything the UI needs, built once at startup (overridable in tests).
class AppServices {
  AppServices({
    required this.paths,
    required this.db,
    required this.identity,
    required this.repo,
    required this.store,
    required this.importer,
    required this.library,
    required this.player,
    required this.log,
    required this.tags,
    required this.credentials,
    this.sync,
    this.downloads,
    this.eq,
    this.crossfade,
    this.evenVolume,
    this.loudness,
    this.updates,
    this.deviceLibrary,
  });

  final PlatformPaths paths;
  final AppDatabase db;
  final DeviceIdentity identity;
  final LibraryRepository repo;
  final ContentStore store;
  final Importer importer;
  final LibraryService library;
  final PlayerService player;

  /// This device's TLS identity for sync (M2).
  final DeviceCredentials credentials;

  /// Peer-to-peer sync; null in tests that don't need it.
  final SyncService? sync;

  /// Search and downloads (M3); null in tests that don't need them.
  final Downloads? downloads;

  /// The equalizer (M4); null in tests that don't need it.
  final EqualizerService? eq;

  /// Crossfade settings (M4); null in tests that don't need them.
  final CrossfadeSettings? crossfade;

  /// Even volume's switch; null in tests that don't need it.
  final EvenVolume? evenVolume;

  /// Measures the songs for it (PC only).
  final LoudnessService? loudness;

  /// Update check and install (Windows, M4); null elsewhere and in tests.
  final UpdateService? updates;

  /// Songs already in the phone's own music (iPhone, Android; null
  /// elsewhere and in tests that don't need it).
  final DeviceLibrary? deviceLibrary;
  final AppLog log;
  final TagReader tags;

  /// More to stop before SnyBy quits by itself (an update, a restart),
  /// added once what they close exists (e.g. aria2).
  final quitSteps = <String, Future<void> Function()>{};

  /// Stops what must stop before SnyBy quits: the queue saved first
  /// (player.dispose), downloads and sync stopped, then [quitSteps]; all
  /// together, each for 3 s at most, none failing the quit.
  Future<void> stopForQuit() async {
    final d = downloads;
    final s = sync;
    await stopAll({
      'player': player.dispose,
      if (d != null) 'downloads': d.dispose,
      'loudness': ?loudness?.stop,
      // A sync still running does not keep its server up past the quit.
      if (s != null) 'sync': () => s.stop(patience: const Duration(seconds: 1)),
      ...quitSteps,
    }, log: _log);
  }

  static Future<AppServices> create({
    required PlatformPaths paths,
    required AudioEngine engine,
    required AppLog log,
    CrossfadeSettings? crossfade,
    AppDatabase? database,
  }) async {
    // Opened (and checked) by the caller at start: see
    // openDatabaseOrRecover.
    final db = database ??
        AppDatabase.file(File(p.join(paths.appSupport, 'snyby.db')));
    final identity = await DeviceIdentity.loadOrCreate(db);
    final credentials = await loadOrCreateCredentials(
      keys: const SecureKeyStore(),
      certFile: File(p.join(paths.appSupport, 'device_cert.pem')),
      deviceId: identity.deviceId,
      onWarning: Logger('sync').warning,
    );
    final clock = HlcClock(identity.deviceId);
    await LibraryRepository.seedClock(db, clock);
    final repo = LibraryRepository(db, clock, deviceId: identity.deviceId);
    // Windows: songs are saved in the user's music folder under readable
    // names (Artist/Album/01 Title.ext); the iPhone keeps the hash store.
    final store =
        ContentStore(paths.libraryRoot, readableNames: Platform.isWindows, db: db);
    final tags = MetadataTagReader();
    final importer = Importer(db: db, repo: repo, store: store, tags: tags);
    final library = LibraryService(db: db, repo: repo, store: store);
    // Phones: songs already in their own music play from there, not
    // downloaded.
    final deviceLibrary = DeviceKind.isPhone
        ? DeviceLibrary(
            db: db, repo: repo, music: DeviceMusicLibrary.forPlatform())
        : null;
    final playback = deviceLibrary == null
        ? null
        : DeviceLibraryPlayback(
            library: deviceLibrary,
            ownFormat: DeviceKind.isAndroid,
            cacheDir: p.join(
                (await getApplicationCacheDirectory()).path, 'library-cache'));
    final evenVolume = EvenVolume();
    await evenVolume.load(repo);
    final player = PlayerService(
        repo: repo,
        engine: engine,
        resolvePath: playback?.resolver(library.resolvePath) ??
            library.resolvePath,
        resolvePaths: playback?.batchResolver(library.resolvePaths) ??
            library.resolvePaths,
        resolveAhead: playback?.aheadResolver(library.resolvePath),
        warm: playback == null ? null : (h) => unawaited(playback.warm(h)),
        // iPhone: the app's volume is the iPhone's media volume.
        systemVolume: SystemVolume.forPlatform(),
        evenVolume: evenVolume);
    await crossfade?.load(repo);
    final eq = EqualizerService(repo, engine);
    await eq.load();
    final sync = SyncService(
      db: db,
      repo: repo,
      clock: clock,
      credentials: credentials,
      store: store,
      // Files this device has itself only: never a Music library song.
      resolvePath: library.resolvePath,
      deviceLibrary: deviceLibrary,
      deviceName: identity.deviceName,
      discovery: BonsoirPeerDiscovery(
          deviceId: identity.deviceId, deviceName: identity.deviceName),
    );
    final downloads = Platform.isWindows
        ? Downloads.windows(
            repo: repo, importer: importer, appSupport: paths.appSupport)
        // Phones (iPhone, Android) download by themselves (Android: 0.9).
        : DeviceKind.isPhone
            ? Downloads.iphone(
                repo: repo,
                importer: importer,
                appSupport: paths.appSupport,
                optOut: sync.optOut)
            // Elsewhere: search and add; a PC downloads.
            : Downloads(repo: repo, catalog: YtMusicCatalog(), mobile: true);
    final tools = downloads.tools;
    final loudness = Platform.isWindows && tools != null
        ? LoudnessService(
            repo: repo,
            evenVolume: evenVolume,
            resolvePath: library.resolvePath,
            runner: const IoProcessRunner(),
            ffmpeg: () => tools.ensure(ToolId.ffmpeg))
        : null;
    late final AppServices services;
    final updates = Platform.isWindows
        ? UpdateService(
            repo: repo,
            fetcher: IoFetcher(),
            tempRoot: Directory.systemTemp,
            installed: UpdateService.isInstalled(Platform.resolvedExecutable),
            // The installer takes over and may close SnyBy at any moment:
            // the queue is saved first (player.dispose), then the rest. No
            // step may hold the update up.
            quit: () async {
              await services.stopForQuit();
              exit(0);
            },
          )
        : DeviceKind.isAndroid
            // Android (0.9): the signed APK of each release, through
            // Android's installer; the cache folder is what it may read.
            ? UpdateService(
                repo: repo,
                fetcher: IoFetcher(),
                tempRoot: await getTemporaryDirectory(),
                installed: true,
                package: UpdatePackage.androidApk,
                installPackage: AndroidInstaller.install,
                quit: () async {},
              )
            : null;
    return services = AppServices(
      paths: paths,
      db: db,
      identity: identity,
      repo: repo,
      store: store,
      importer: importer,
      library: library,
      player: player,
      log: log,
      tags: tags,
      credentials: credentials,
      sync: sync,
      downloads: downloads,
      eq: eq,
      crossfade: crossfade,
      evenVolume: evenVolume,
      loudness: loudness,
      updates: updates,
      deviceLibrary: deviceLibrary,
    );
  }

  /// Indexes the music in the library folder (Windows): files SnyBy saved
  /// there are known already; the user's own are referenced where they are,
  /// like a folder added in Import. Returns the number of new songs.
  Future<int> scanLibraryFolder() async {
    var added = 0;
    await for (final pr in importer
        .importFolder(paths.libraryRoot, skipUnreadable: true)) {
      final s = pr.last?.status;
      if (s == ImportStatus.imported || s == ImportStatus.revived) added++;
    }
    if (added > 0) _log.info('library folder: $added new songs');
    return added;
  }

  /// Whether the library has songs of the user's own (not saved by SnyBy)
  /// in [folder].
  Future<bool> hasOwnMusicIn(String folder) async {
    final rows = await (db.select(db.localFiles)
          ..where((f) => f.source.equals('external'))
          ..where((f) => f.excluded.equals(false)))
        .get();
    return rows.any((f) => p.isWithin(folder, f.path));
  }

  // Referenced folders (Windows) live in device prefs.
  static const _rootsKey = 'import_roots';

  Future<List<String>> importRoots() async {
    final raw = await repo.pref(_rootsKey);
    return raw == null ? [] : (jsonDecode(raw) as List<dynamic>).cast<String>();
  }

  Future<void> addImportRoot(String root) async {
    final roots = await importRoots();
    if (!roots.contains(root)) {
      await repo.setPref(_rootsKey, jsonEncode([...roots, root]));
    }
  }

  Future<void> removeImportRoot(String root) async {
    final roots = await importRoots()..remove(root);
    await repo.setPref(_rootsKey, jsonEncode(roots));
  }
}
