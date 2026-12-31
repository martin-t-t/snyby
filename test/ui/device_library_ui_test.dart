import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/core/device_kind.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/device_library.dart';
import 'package:snyby/library/device_music_library.dart';
import 'package:snyby/sync/sync_service.dart';
import 'package:snyby/ui/library/device_library_settings.dart';
import 'package:snyby/ui/sync/sync_page.dart';

import '../library/fake_device_music_library.dart';
import 'sync_page_test.dart' show FakeSync;
import 'test_services.dart';

/// Lets the database streams deliver, then the frames settle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late FakeDeviceMusicLibrary music;
  setUp(() => DeviceKind.debugOs = DeviceOs.ios);
  tearDown(() => DeviceKind.debugOs = null);

  Future<(AppServices, DeviceLibrary, FakeSync)> build(WidgetTester tester,
      {List<String> titles = const []}) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    music = FakeDeviceMusicLibrary();
    return (await tester.runAsync(() async {
      final (base, _) = await buildTestServices();
      final lib = DeviceLibrary(db: base.db, repo: base.repo, music: music);
      final sync = FakeSync(base);
      for (final (i, title) in titles.indexed) {
        final t = await base.repo.createTrack(NewTrack(
            contentHash: '$i'.padLeft(64, '0'),
            title: title,
            artist: 'Artist',
            fileExt: 'mp3',
            fileSize: 1));
        await base.db.into(base.db.deviceLibraryMatches).insert(
            DeviceLibraryMatchesCompanion.insert(
                trackId: t.id,
                contentHash: t.contentHash,
                persistentId: Value('${100 + i}'),
                matchedAt: 0));
      }
      return (withDeviceLibrary(withSync(base, sync), lib), lib, sync);
    }))!;
  }

  Future<void> close(
      WidgetTester tester, AppServices s, FakeSync sync) async {
    await disposeTestServices(tester, s);
    await sync.close();
  }

  testWidgets('Settings: on by default; turning it off is saved',
      (tester) async {
    final (s, lib, sync) = await build(tester);
    await tester.pumpWidget(scoped(
        s,
        MaterialApp(
            home: Scaffold(body: DeviceLibrarySettings(library: lib)))));
    await _settle(tester);

    expect(find.text('Use songs already on this iPhone'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.tap(find.byType(Switch));
    await _settle(tester);
    expect(await tester.runAsync(lib.enabled), isFalse);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await close(tester, s, sync);
  });

  testWidgets('Settings: no access to the Music library shows a hint',
      (tester) async {
    final (s, lib, sync) = await build(tester);
    music.access = MusicAccess.denied;
    await tester.pumpWidget(scoped(
        s,
        MaterialApp(
            home: Scaffold(body: DeviceLibrarySettings(library: lib)))));
    await _settle(tester);
    expect(find.textContaining('Media & Apple Music'), findsOneWidget);
    await close(tester, s, sync);
  });

  testWidgets('Settings on Android: its own words, and its own hint',
      (tester) async {
    DeviceKind.debugOs = DeviceOs.android;
    final (s, lib, sync) = await build(tester);
    music.access = MusicAccess.denied;
    await tester.pumpWidget(scoped(
        s,
        MaterialApp(
            home: Scaffold(body: DeviceLibrarySettings(library: lib)))));
    await _settle(tester);
    expect(find.text('Use songs already on this device'), findsOneWidget);
    expect(find.textContaining('Apps › SnyBy › Permissions'), findsOneWidget);
    expect(find.textContaining('Apple'), findsNothing);
    await close(tester, s, sync);
  });

  testWidgets('Sync page: the songs already on this iPhone, and "Download '
      'anyway"', (tester) async {
    final (s, lib, sync) = await build(tester, titles: ['Alpha', 'Beta']);
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SyncPage())));
    await _settle(tester);

    expect(find.text('2 songs already on this iPhone'), findsOneWidget);
    await tester.tap(find.text('2 songs already on this iPhone'));
    await _settle(tester);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await tester.tap(find.text('Download anyway').first);
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);
    expect(sync.synced, [SyncDomain.music]);
    final rows = (await tester.runAsync(
        () => s.db.select(s.db.deviceLibraryMatches).get()))!;
    final alpha = rows.firstWhere((r) => r.persistentId == null);
    expect(alpha.neverMatch, isTrue);
    await close(tester, s, sync);
  });

  testWidgets('Sync page: nothing about it without such songs',
      (tester) async {
    final (s, _, sync) = await build(tester);
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SyncPage())));
    await _settle(tester);
    expect(find.textContaining('already on this iPhone'), findsNothing);
    await close(tester, s, sync);
  });
}
