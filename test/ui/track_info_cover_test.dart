import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/app/services.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/library/cover_cache.dart';
import 'package:snyby/library/missing_covers.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/downloads/track_info_page.dart';
import 'package:snyby/ui/library/missing_cover_settings.dart';
import 'package:snyby/ui/widgets/cover_art.dart';

import 'test_services.dart';

/// YouTube Music's image server.
class _Web implements Fetcher {
  final downloads = <String>[];

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) =>
      throw FetchException('offline');

  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress,
      int? maxBytes}) async {
    downloads.add('$uri');
    await into.writeAsBytes([3, 3]);
    return 'hash';
  }
}

void main() {
  late AppServices s;
  late CoverCache cache;
  late _Web web;

  /// Covers embedded in the songs' files, by content hash.
  late Map<String, Uint8List> files;

  /// Lets real file and database work go on until [done] (or a while).
  Future<void> settle(WidgetTester tester, [Finder? done]) async {
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      if (i >= 8 && (done == null || done.evaluate().isNotEmpty)) return;
    }
  }

  Future<Track> song(WidgetTester tester, String title,
          {String? coverUrl}) async =>
      (await tester.runAsync(() async {
        final t = await s.repo.createTrack(NewTrack(
            contentHash: title.padLeft(64, '0'),
            title: title,
            artist: 'Artist',
            album: 'Album $title',
            fileExt: 'mp3',
            fileSize: 1));
        if (coverUrl != null) {
          final w = await s.repo.addWanted(NewWanted(
              sourceKey: 'ytm:$title', title: title, coverUrl: coverUrl));
          await s.repo.resolveWanted(w.id, t.id);
        }
        return t;
      }))!;

  Future<void> open(WidgetTester tester, Track t) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        servicesProvider.overrideWithValue(s),
        coverCacheProvider.overrideWithValue(cache),
        missingCoversProvider.overrideWithValue(MissingCoverService(
          db: s.db,
          cache: cache,
          fetcher: web,
          jobsRoot: Directory(p.join(s.paths.appSupport, 'cover_jobs')),
        )),
      ],
      child: MaterialApp(home: TrackInfoPage(track: t)),
    ));
    await settle(tester);
  }

  /// Taps "Find another cover" once it can be (the song's cover read),
  /// and lets the sheet slide in.
  Future<void> openPicker(WidgetTester tester) async {
    final button = find.byWidgetPredicate((w) =>
        w is OutlinedButton &&
        w.onPressed != null &&
        w.child is Text &&
        (w.child! as Text).data == 'Find another cover');
    await settle(tester, button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> setUpServices(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    s = (await tester.runAsync(buildTestServices))!.$1;
    web = _Web();
    files = {};
    cache = CoverCache(
      dir: Directory(p.join(s.paths.appSupport, 'covers')),
      locate: (h) async => files.containsKey(h)
          ? CoverSource('/music/$h.mp3', inUserFolder: false)
          : null,
      read: (src) async => files[p.basenameWithoutExtension(src.path)],
      resize: (bytes, _) async => bytes,
    );
  }

  testWidgets('a song without a cover: Find cover looks one up',
      (tester) async {
    await setUpServices(tester);
    final t = await song(tester, 'bare',
        coverUrl: 'https://lh3.googleusercontent.com/c=w544');
    await open(tester, t);

    expect(find.text('No cover'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Find cover'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await settle(tester, find.byType(SnackBar));
    expect(find.text('No cover found'), findsNothing);
    await settle(tester);

    expect(find.text('Cover found'), findsOneWidget);
    expect(find.text('Find cover'), findsNothing);
    expect(find.text('Find another cover'), findsOneWidget);
    expect(web.downloads, hasLength(1));
    expect(await tester.runAsync(() => cache.hasCover(t.contentHash)), isTrue);

    await disposeTestServices(tester, s);
  });

  testWidgets('nothing found: said so, still offered', (tester) async {
    await setUpServices(tester);
    final t = await song(tester, 'lonely');
    await open(tester, t);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Find cover'));
    await settle(tester, find.byType(SnackBar));

    expect(find.text('No cover found'), findsOneWidget);
    expect(find.text('Find cover'), findsOneWidget);
    expect(web.downloads, isEmpty);

    await disposeTestServices(tester, s);
  });

  testWidgets('a song with a cover: Find another cover', (tester) async {
    await setUpServices(tester);
    final t = await song(tester, 'covered');
    await tester.runAsync(
        () => cache.put(t.contentHash, Uint8List.fromList([1, 2])));
    await open(tester, t);

    expect(find.text('Cover'), findsOneWidget);
    expect(find.text('Find cover'), findsNothing);
    expect(find.text('No cover'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Find another cover'),
        findsOneWidget);

    await disposeTestServices(tester, s);
  });

  testWidgets('picking another cover over the file\'s, then undoing it',
      (tester) async {
    await setUpServices(tester);
    final t = await song(tester, 'thumbnail',
        coverUrl: 'https://lh3.googleusercontent.com/c=w544');
    // A poor cover in the file.
    files[t.contentHash] = Uint8List.fromList([1, 2]);
    await open(tester, t);

    await openPicker(tester);
    expect(find.text('Find another cover'), findsNWidgets(2));
    await settle(tester, find.text('YouTube Music'));
    expect(find.text('YouTube Music'), findsOneWidget);
    expect(find.text("Use the file's cover"), findsNothing);
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.text('YouTube Music'));
    await settle(tester, find.byType(SnackBar));
    expect(find.text('Cover changed'), findsOneWidget);
    expect(await tester.runAsync(() => cache.chosen(t.contentHash)), isTrue);
    expect(await tester.runAsync(() => cache.full(t.contentHash)), [3, 3]);
    await settle(tester);
    expect(find.text('Picked by you, on this device'), findsOneWidget);

    // The file's cover back.
    await openPicker(tester);
    await settle(tester, find.text("Use the file's cover"));
    await tester.tap(find.text("Use the file's cover"));
    await settle(tester, find.text("The file's cover is back"));
    expect(find.text("The file's cover is back"), findsOneWidget);
    expect(await tester.runAsync(() => cache.chosen(t.contentHash)), isFalse);
    expect(await tester.runAsync(() => cache.full(t.contentHash)), [1, 2]);
    await settle(tester);
    expect(find.text('Picked by you, on this device'), findsNothing);

    await disposeTestServices(tester, s);
  });

  testWidgets('nothing else found: said so', (tester) async {
    await setUpServices(tester);
    final t = await song(tester, 'alone');
    files[t.contentHash] = Uint8List.fromList([1]);
    await open(tester, t);

    await openPicker(tester);
    await settle(tester, find.text('No other cover found.'));
    expect(find.text('No other cover found.'), findsOneWidget);
    expect(find.text("Use the file's cover"), findsNothing);
    expect(web.downloads, isEmpty);

    await disposeTestServices(tester, s);
  });
}
