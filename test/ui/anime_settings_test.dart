import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/anime_providers.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/anime/anime_settings.dart';

import '../anime/anilist_test.dart' show FakeTransport;
import 'test_services.dart';

/// Folders that cannot be read now.
class _BrokenScanner extends FolderScanner {
  @override
  FolderScanState build() => const FolderScanState(folders: ['D:/Anime']);

  @override
  Future<void> rescan() async =>
      throw const FileSystemException('Access denied', 'D:/Anime');
}

void main() {
  testWidgets('Settings › Anime shows the username and disconnects',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.runAsync(() => AnimeRepository(s.repo).setUserName('kaito'));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        servicesProvider.overrideWithValue(s),
        aniListClientProvider.overrideWithValue(
            AniListClient(transport: FakeTransport([]))),
      ],
      child: const MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(child: AnimeSettingsCard()))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('AniList · kaito'), findsOneWidget);

    await tester.tap(find.text('Disconnect'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(find.text('AniList · kaito'), findsNothing);
    expect(find.text('Connect'), findsOneWidget);
    expect(
        await tester.runAsync(() => AnimeRepository(s.repo).userName()),
        isNull);
    await disposeTestServices(tester, s);
  });

  testWidgets('Settings › Anime folders: a folder that fails to read says so',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        servicesProvider.overrideWithValue(s),
        folderScanProvider.overrideWith(_BrokenScanner.new),
      ],
      child: const MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(child: AnimeFoldersCard()))),
    ));
    await tester.pump();
    await tester.tap(find.text('Read again'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Access denied'), findsOneWidget);
    await disposeTestServices(tester, s);
  });
}
