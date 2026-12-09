import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/cover_cache.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/widgets/uv_widgets.dart';

import 'test_services.dart';

void main() {
  testWidgets('track rows show the cover, songs without one a placeholder',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('snyby_cover_ui_');
    final reads = <String>[];
    final cache = CoverCache(
      dir: Directory(p.join(tmp.path, 'cache')),
      locate: (hash) async => CoverSource('/m/$hash.mp3', inUserFolder: false),
      read: (s) async {
        final hash = p.basenameWithoutExtension(s.path);
        reads.add(hash);
        return hash.startsWith('1') ? Uint8List.fromList([1, 2, 3]) : null;
      },
      resize: (bytes, size) async => bytes,
    );
    final (s, tracks) = (await tester.runAsync(() async {
      final r = await buildTestServices();
      final tracks = [
        for (final (i, album) in [(1, 'Discovery'), (2, 'Other')])
          await r.$1.repo.createTrack(NewTrack(
              contentHash: '$i' * 64,
              title: 'Song $i',
              artist: 'Daft Punk',
              album: album,
              fileExt: 'mp3',
              fileSize: 1000)),
      ];
      // Lists draw known covers at once: load them as a first view would.
      for (final t in tracks) {
        await cache.thumb(t.contentHash, albumKey: trackAlbumKey(t));
      }
      return (r.$1, tracks);
    }))!;

    await tester.pumpWidget(ProviderScope(
      overrides: [
        servicesProvider.overrideWithValue(s),
        coverCacheProvider.overrideWithValue(cache),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Column(children: [
            for (final t in tracks) TrackCover(track: t, size: 40),
          ]),
        ),
      ),
    ));
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
    final image = tester.widget<Image>(find.byType(Image));
    expect((image.image as ResizeImage).imageProvider, isA<FileImage>());
    // Both rows have their placeholder underneath (shown while decoding).
    expect(find.byType(CoverPlaceholder), findsNWidgets(2));
    expect(reads, ['1' * 64, '2' * 64]);

    await disposeTestServices(tester, s);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  testWidgets('a cover-less song shows only its placeholder', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: CoverFileImage(file: null, seed: 'x', size: 40))));
    expect(find.byType(Image), findsNothing);
    expect(find.byType(CoverPlaceholder), findsOneWidget);
  });
}
