import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/library_location.dart';
import 'package:snyby/ui/setup/library_setup.dart';

void main() {
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_setup_'));
  tearDown(() => tmp.delete(recursive: true));

  // Real file work: each step finishes on the real event loop, then needs a
  // pump. Waits until [until] holds (or a fixed number of rounds).
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    for (var i = 0; i < 200; i++) {
      if (until != null ? until() : i >= 10) break;
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
  }

  testWidgets('first start: the music folder is used as picked', (tester) async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: LibrarySetupPage(
        location: loc,
        initial: const LibrarySetting(),
        onDone: () => done = true,
        pickFolder: () async => p.join(tmp.path, 'Music'),
      ),
    ));
    expect(find.text('Where is your music?'), findsOneWidget);
    await tester.tap(find.text('Choose another folder…'));
    await settle(tester);
    // No "SnyBy" folder added any more.
    expect(find.text(p.join(tmp.path, 'Music')), findsOneWidget);
    await tester.tap(find.text('Use this folder'));
    await settle(tester, until: () => done);
    expect(done, isTrue);
    final saved = await tester.runAsync(loc.read);
    expect(saved!.root, p.join(tmp.path, 'Music'));
    expect(saved.moveFrom, isNull);
    expect(saved.musicFolder, isTrue);
  });

  testWidgets('after a change in Settings, the files move', (tester) async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    final from = p.join(tmp.path, 'old');
    final to = p.join(tmp.path, 'new');
    File(p.join(from, 'objects', 'ab', 'ab.opus'))
      ..createSync(recursive: true)
      ..writeAsStringSync('song');
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: LibrarySetupPage(
        location: loc,
        initial: LibrarySetting(root: to, moveFrom: from),
        onDone: () => done = true,
      ),
    ));
    await settle(tester, until: () => done);
    expect(done, isTrue);
    expect(File(p.join(to, 'objects', 'ab', 'ab.opus')).existsSync(), isTrue);
    final saved = await tester.runAsync(loc.read);
    expect(saved!.moveFrom, isNull);
    expect(saved.root, to);
    expect(saved.musicFolder, isFalse);
  });

  testWidgets('a change to a music folder moves with the index',
      (tester) async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    final from = p.join(tmp.path, 'old');
    final to = p.join(tmp.path, 'Music');
    final calls = <(String, String)>[];
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: LibrarySetupPage(
        location: loc,
        initial: LibrarySetting(root: to, moveFrom: from, musicFolder: true),
        onDone: () => done = true,
        moveToMusicFolder: (f, t, onProgress) async {
          calls.add((f, t));
          onProgress(1, 1);
        },
      ),
    ));
    await settle(tester, until: () => done);
    expect(done, isTrue);
    expect(calls, [(from, to)]);
    final saved = await tester.runAsync(loc.read);
    expect(saved!.moveFrom, isNull);
    expect(saved.root, to);
    expect(saved.musicFolder, isTrue);
  });

  testWidgets('a failed move says so and can be tried again', (tester) async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    final from = p.join(tmp.path, 'old');
    final to = p.join(tmp.path, 'Music');
    var tries = 0;
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: LibrarySetupPage(
        location: loc,
        initial: LibrarySetting(root: to, moveFrom: from, musicFolder: true),
        onDone: () => done = true,
        moveToMusicFolder: (f, t, onProgress) async {
          if (++tries == 1) throw const FileSystemException('disk full');
        },
      ),
    ));
    await settle(tester, until: () => tries == 1);
    await settle(tester);
    expect(find.textContaining('Moving your music stopped'), findsOneWidget);
    expect(done, isFalse);
    await tester.tap(find.text('Try again'));
    await settle(tester, until: () => done);
    expect(tries, 2);
    expect(done, isTrue);
  });
}
