import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/anime_links.dart' show animeNoticeKey;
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

  test('a feed address is an http or https link', () {
    expect(feedAddress('https://example.com/rss'), isNotNull);
    expect(feedAddress(' http://example.com/rss?q=x '), isNotNull);
    expect(feedAddress('example.com/rss'), isNull);
    expect(feedAddress('ftp://example.com/rss'), isNull);
    expect(feedAddress('not a link'), isNull);
    expect(feedAddress(''), isNull);
  });

  testWidgets('Release feeds: a wrong address is said, the dialog stays',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    await tester.runAsync(() => s.repo.setPref(animeNoticeKey, '1'));
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: const MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(child: AnimeFeedsCard()))),
    ));
    await tester.pump();

    Future<void> settle() async {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Add a feed'));
    await settle();
    expect(find.byType(AlertDialog), findsOneWidget);
    final url = find.widgetWithText(TextField, 'RSS address (https://…)');
    await tester.enterText(url, 'not a link');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('Type an address like'), findsOneWidget);

    await tester.enterText(url, 'https://example.com/rss');
    await tester.tap(find.text('Add'));
    await settle();
    await settle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('example.com'), findsOneWidget);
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
