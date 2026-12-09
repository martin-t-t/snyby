import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../catalog/ytmusic.dart';
import '../core/hlc.dart';
import '../core/logging.dart';
import '../core/platform_paths.dart';
import '../data/db/database.dart';
import '../data/repo/device_identity.dart';
import '../data/repo/library_repository.dart';
import '../download/downloads.dart';
import '../download/fetcher.dart';
import '../library/content_store.dart';
import '../library/importer.dart';
import '../library/music_folder_scan.dart';
import '../library/tag_reader.dart';
import '../player/audio_engine.dart';
import '../player/crossfade.dart';
import '../player/equalizer.dart';
import '../player/player_service.dart';
import '../sync/credentials.dart';
import '../sync/discovery.dart';
import '../sync/sync_service.dart';
import 'updates.dart';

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
    this.updates,
    this.musicScan,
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

  /// Update check and install (Windows, M4); null elsewhere and in tests.
  final UpdateService? updates;

  /// Scans the Windows music folder; null when the library is not one
  /// ([PlatformPaths.musicFolder]) and in tests.
  final MusicFolderScan? musicScan;
  final AppLog log;
  final TagReader tags;

  static Future<AppServices> create({
    required PlatformPaths paths,
    required AudioEngine engine,
    required AppLog log,
    CrossfadeSettings? crossfade,
  }) async {
    final db = AppDatabase.file(File(p.join(paths.appSupport, 'snyby.db')));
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
    final store = ContentStore(paths.libraryRoot, readable: paths.musicFolder);
    final tags = MetadataTagReader();
    final importer = Importer(db: db, repo: repo, store: store, tags: tags);
    final library = LibraryService(db: db, repo: repo, store: store);
    final player = PlayerService(
        repo: repo, engine: engine, resolvePath: library.resolvePath);
    await crossfade?.load(repo);
    final eq = EqualizerService(repo, engine);
    await eq.load();
    final sync = SyncService(
      db: db,
      repo: repo,
      clock: clock,
      credentials: credentials,
      store: store,
      resolvePath: library.resolvePath,
      deviceName: identity.deviceName,
      discovery: BonsoirPeerDiscovery(
          deviceId: identity.deviceId, deviceName: identity.deviceName),
    );
    final downloads = Platform.isWindows
        ? Downloads.windows(
            repo: repo, importer: importer, appSupport: paths.appSupport)
        : Platform.isIOS
            ? Downloads.iphone(
                repo: repo,
                importer: importer,
                appSupport: paths.appSupport,
                optOut: sync.optOut)
            // Elsewhere: search and add; a PC downloads.
            : Downloads(repo: repo, catalog: YtMusicCatalog(), mobile: true);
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
              for (final step in <Future<void> Function()>[
                player.dispose,
                downloads.dispose,
                sync.stop,
              ]) {
                try {
                  await step().timeout(const Duration(seconds: 3));
                } on Object catch (_) {}
              }
              exit(0);
            },
          )
        : null;
    return AppServices(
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
      updates: updates,
      musicScan: paths.musicFolder
          ? MusicFolderScan(importer, paths.libraryRoot)
          : null,
    );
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
