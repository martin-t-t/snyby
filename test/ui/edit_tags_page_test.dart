import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/library/musicbrainz.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/library/edit_tags_page.dart';

import 'test_services.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  Future<List<Track>> seed(AppServices s) async => [
        for (final (i, title, year) in [(1, 'Aerodynamic', 2001), (2, 'Digital Love', 2000)])
          await s.repo.createTrack(NewTrack(
              contentHash: '$i' * 64,
              title: title,
              artist: 'Daft Punk',
              album: 'Discovry',
              year: year,
              fileExt: 'mp3',
              fileSize: 1000)),
      ];

  testWidgets('edits one song', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    final tracks = (await tester.runAsync(() => seed(s)))!;
    await tester.pumpWidget(scoped(
        s, MaterialApp(home: EditTagsPage(tracks: [tracks.first]))));
    await settle(tester);

    await tester.enterText(find.widgetWithText(TextField, 'Aerodynamic'), 'Aerodynamite');
    await tester.enterText(find.widgetWithText(TextField, '2001'), 'soon');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('Year must be a number.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'soon'), '2002');
    await tester.tap(find.text('Save'));
    await settle(tester);
    final t = (await tester.runAsync(() => s.repo.trackById(tracks.first.id)))!;
    expect(t.title, 'Aerodynamite');
    expect(t.year, 2002);
    await disposeTestServices(tester, s);
  });

  testWidgets('MusicBrainz: Apply fills empty fields, asks before replacing',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    final t = (await tester.runAsync(() => s.repo.createTrack(NewTrack(
        contentHash: '7' * 64,
        title: 'Midnight City',
        artist: 'M83',
        album: 'Hurry Up',
        durationMs: 244000,
        fileExt: 'mp3',
        fileSize: 1000))))!;
    await tester.pumpWidget(ProviderScope(overrides: [
      servicesProvider.overrideWithValue(s),
      musicBrainzProvider.overrideWithValue(
          MusicBrainz(_FakeMb(), sleep: (_) async {})),
    ], child: MaterialApp(home: EditTagsPage(tracks: [t]))));
    await settle(tester);

    await tester.tap(find.text('Find on MusicBrainz'));
    await settle(tester);
    expect(find.text('98%'), findsOneWidget);

    // Album differs: asked. "Only empty fields" keeps it.
    await tester.tap(find.text('Apply').first);
    await settle(tester);
    expect(find.text('Replace filled fields?'), findsOneWidget);
    await tester.tap(find.text('Only empty fields'));
    await settle(tester);
    expect(find.widgetWithText(TextField, 'Hurry Up'), findsOneWidget);
    expect(find.widgetWithText(TextField, '2011'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'M83'), findsWidgets); // album artist

    await tester.tap(find.text('Save'));
    await settle(tester);
    final after = (await tester.runAsync(() => s.repo.trackById(t.id)))!;
    expect(after.album, 'Hurry Up');
    expect(after.year, 2011);
    expect(after.trackNo, 2);
    expect(after.albumArtist, 'M83');
    expect(after.mbRecordingId, 'rec-album');
    await disposeTestServices(tester, s);
  });

  testWidgets('MusicBrainz offline says so', (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    final tracks = (await tester.runAsync(() => seed(s)))!;
    await tester.pumpWidget(ProviderScope(overrides: [
      servicesProvider.overrideWithValue(s),
      musicBrainzProvider.overrideWithValue(MusicBrainz(_Offline())),
    ], child: MaterialApp(home: EditTagsPage(tracks: [tracks.first]))));
    await settle(tester);
    await tester.ensureVisible(find.text('Find on MusicBrainz'));
    await tester.tap(find.text('Find on MusicBrainz'));
    await settle(tester);
    expect(find.text('MusicBrainz is not reachable'), findsOneWidget);
    await disposeTestServices(tester, s);
  });

  testWidgets('an unexpected MusicBrainz error ends the search with a message',
      (tester) async {
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    final tracks = (await tester.runAsync(() => seed(s)))!;
    await tester.pumpWidget(ProviderScope(overrides: [
      servicesProvider.overrideWithValue(s),
      musicBrainzProvider.overrideWithValue(MusicBrainz(_Broken())),
    ], child: MaterialApp(home: EditTagsPage(tracks: [tracks.first]))));
    await settle(tester);
    await tester.ensureVisible(find.text('Find on MusicBrainz'));
    await tester.tap(find.text('Find on MusicBrainz'));
    await settle(tester);
    expect(find.text('MusicBrainz search failed. Try again later.'),
        findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await disposeTestServices(tester, s);
  });

  testWidgets('a "several values" field typed in then cleared stays as it is',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, _) = (await tester.runAsync(buildTestServices))!;
    final tracks = (await tester.runAsync(() => seed(s)))!;
    await tester.pumpWidget(
        scoped(s, MaterialApp(home: EditTagsPage(tracks: tracks))));
    await settle(tester);

    // Album, album artist, artist, year…
    final year = find.byType(TextField).at(3);
    expect(find.descendant(of: year, matching: find.text('(several values)')),
        findsOneWidget);
    await tester.enterText(year, '1999');
    await tester.enterText(year, '');
    expect(find.text('(several values)'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Discovry'), 'Discovery');
    await tester.tap(find.text('Save 2 songs'));
    await settle(tester);

    final after = (await tester.runAsync(() async => [
          for (final t in tracks) (await s.repo.trackById(t.id))!
        ]))!;
    expect(after.map((t) => t.album), ['Discovery', 'Discovery']);
    expect(after.map((t) => t.year), [2001, 2000]);
    await disposeTestServices(tester, s);
  });

  for (final (name, size) in [('PC', const Size(1280, 800)), ('phone', const Size(390, 844))]) {
    testWidgets('edits an album at once, leaving mixed fields ($name)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, _) = (await tester.runAsync(buildTestServices))!;
      final tracks = (await tester.runAsync(() => seed(s)))!;
      await tester.pumpWidget(
          scoped(s, MaterialApp(home: EditTagsPage(tracks: tracks))));
      await settle(tester);

      expect(find.text('Edit 2 songs'), findsOneWidget);
      expect(find.text('(several values)'), findsOneWidget); // Year
      expect(find.text('Title'), findsNothing);
      await tester.enterText(find.widgetWithText(TextField, 'Discovry'), 'Discovery');
      await tester.tap(find.text('Save 2 songs'));
      await settle(tester);
      expect(tester.takeException(), isNull);

      final after = (await tester.runAsync(() async => [
            for (final t in tracks) (await s.repo.trackById(t.id))!
          ]))!;
      expect(after.map((t) => t.album), ['Discovery', 'Discovery']);
      expect(after.map((t) => t.year), [2001, 2000]);
      await disposeTestServices(tester, s);
    });
  }
}

class _FakeMb implements Fetcher {
  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async =>
      File('test/fixtures/musicbrainz/recording_search.json').readAsStringSync();
  @override
  Future<String> download(Uri uri, File into,
          {void Function(int received, int? total)? onProgress, int? maxBytes}) =>
      throw FetchException('offline');
}

class _Broken implements Fetcher {
  @override
  Future<String> getText(Uri uri, {int? maxBytes}) =>
      throw StateError('unexpected');
  @override
  Future<String> download(Uri uri, File into,
          {void Function(int received, int? total)? onProgress,
          int? maxBytes}) =>
      throw StateError('unexpected');
}

class _Offline implements Fetcher {
  @override
  Future<String> getText(Uri uri, {int? maxBytes}) => throw FetchException('network error');
  @override
  Future<String> download(Uri uri, File into,
          {void Function(int received, int? total)? onProgress, int? maxBytes}) =>
      throw FetchException('network error');
}
