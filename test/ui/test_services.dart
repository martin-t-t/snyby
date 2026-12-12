import 'dart:io';
import 'package:flutter/widgets.dart' show SizedBox, Widget;
import 'package:flutter_test/flutter_test.dart' show WidgetTester;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/core/logging.dart';
import 'package:snyby/core/platform_paths.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/device_identity.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/downloads.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/device_library.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/tag_reader.dart';
import 'package:snyby/player/player_service.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/sync/credentials.dart';
import 'package:snyby/sync/sync_service.dart';

import '../player/player_service_test.dart' show FakeEngine;

/// Generated once: key generation is the slow part.
final _credentials = DeviceCredentials.generate('test-device');

/// Real services over an in-memory DB, a fake audio engine and a resolver
/// that pretends every track exists on disk.
Future<(AppServices, FakeEngine)> buildTestServices() async {
  final tmp = Directory.systemTemp.createTempSync('snyby_ui_');
  final paths = PlatformPaths(libraryRoot: '${tmp.path}/lib', appSupport: tmp.path);
  final db = AppDatabase.memory();
  final identity = await DeviceIdentity.loadOrCreate(db, defaultName: 'Test PC');
  final repo = LibraryRepository(db, HlcClock(identity.deviceId), deviceId: identity.deviceId);
  final store = ContentStore(paths.libraryRoot);
  final tags = MetadataTagReader();
  final engine = FakeEngine();
  final player = PlayerService(
      repo: repo, engine: engine, resolvePath: (h) async => '/fake/$h.mp3');
  return (
    AppServices(
      paths: paths,
      db: db,
      identity: identity,
      repo: repo,
      store: store,
      importer: Importer(db: db, repo: repo, store: store, tags: tags),
      library: LibraryService(db: db, repo: repo, store: store),
      player: player,
      log: AppLog(dir: '${tmp.path}/logs'),
      tags: tags,
      credentials: _credentials,
    ),
    engine,
  );
}

ProviderScope scoped(AppServices s, Widget child) =>
    ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: child);

/// Unmounts the tree and lets drift's stream-cleanup timers fire in the fake
/// zone before closing the database; closing first deadlocks the test.
Future<void> disposeTestServices(WidgetTester tester, AppServices s) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(() async {
    await s.player.dispose();
    await s.db.close();
  });
}

/// [s] with [sync] as its sync service.
AppServices withSync(AppServices s, SyncService sync) => AppServices(
      paths: s.paths,
      db: s.db,
      identity: s.identity,
      repo: s.repo,
      store: s.store,
      importer: s.importer,
      library: s.library,
      player: s.player,
      log: s.log,
      tags: s.tags,
      credentials: s.credentials,
      sync: sync,
      downloads: s.downloads,
      deviceLibrary: s.deviceLibrary,
    );

/// [s] with [downloads] for search and downloads.
AppServices withDownloads(AppServices s, Downloads downloads) => AppServices(
      paths: s.paths,
      db: s.db,
      identity: s.identity,
      repo: s.repo,
      store: s.store,
      importer: s.importer,
      library: s.library,
      player: s.player,
      log: s.log,
      tags: s.tags,
      credentials: s.credentials,
      sync: s.sync,
      downloads: downloads,
      deviceLibrary: s.deviceLibrary,
    );

/// [s] with [library] as the iPhone's Music library matches.
AppServices withDeviceLibrary(AppServices s, DeviceLibrary library) =>
    AppServices(
      paths: s.paths,
      db: s.db,
      identity: s.identity,
      repo: s.repo,
      store: s.store,
      importer: s.importer,
      library: s.library,
      player: s.player,
      log: s.log,
      tags: s.tags,
      credentials: s.credentials,
      sync: s.sync,
      downloads: s.downloads,
      deviceLibrary: library,
    );
