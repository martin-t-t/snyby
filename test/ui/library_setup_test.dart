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

  testWidgets('first start: choose a folder, it is saved', (tester) async {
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
    expect(find.text('Where should SnyBy keep your music?'), findsOneWidget);
    await tester.tap(find.text('Choose another folder…'));
    await settle(tester);
    expect(find.text(p.join(tmp.path, 'Music')), findsOneWidget);
    await tester.tap(find.text('Use this folder'));
    await settle(tester, until: () => done);
    expect(done, isTrue);
    final saved = await tester.runAsync(loc.read);
    expect(saved!.root, p.join(tmp.path, 'Music'));
    expect(saved.moveFrom, isNull);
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
  });

  testWidgets('a double click on "Use this folder" finishes once',
      (tester) async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    var done = 0;
    await tester.pumpWidget(MaterialApp(
      home: LibrarySetupPage(
        location: loc,
        initial: const LibrarySetting(),
        onDone: () => done++,
        pickFolder: () async => p.join(tmp.path, 'Music'),
      ),
    ));
    await tester.tap(find.text('Choose another folder…'));
    await settle(tester);
    await tester.tap(find.text('Use this folder'));
    await tester.tap(find.text('Use this folder'));
    await settle(tester, until: () => done > 0);
    await settle(tester);
    expect(done, 1);
  });

  testWidgets('a chosen folder on an unplugged drive: retry, not created',
      (tester) async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    final root = p.join(tmp.path, 'usb', 'Music');
    final message = await tester.runAsync(() => libraryFolderUnavailable(root));
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: LibrarySetupPage(
        location: loc,
        initial: LibrarySetting(root: root),
        unavailable: message,
        onDone: () => done = true,
      ),
    ));
    expect(find.textContaining('is not available: plug the drive back in'),
        findsOneWidget);
    expect(find.text('Use this folder'), findsNothing);

    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(done, isFalse);
    expect(Directory(root).existsSync(), isFalse);

    // The drive is back.
    Directory(root).createSync(recursive: true);
    await tester.tap(find.text('Try again'));
    await settle(tester, until: () => done);
    expect(done, isTrue);
  });

  testWidgets('a chosen folder that is gone: another one can be chosen',
      (tester) async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    final root = p.join(tmp.path, 'usb', 'Music');
    final other = p.join(tmp.path, 'Other');
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: LibrarySetupPage(
        location: loc,
        initial: LibrarySetting(root: root),
        unavailable: 'The music folder $root is not available',
        onDone: () => done = true,
        pickFolder: () async => other,
      ),
    ));
    await tester.tap(find.text('Choose another folder…'));
    await settle(tester);
    await tester.tap(find.text('Use this folder'));
    await settle(tester, until: () => done);
    expect(done, isTrue);
    expect((await tester.runAsync(loc.read))!.root, other);
    expect(Directory(root).existsSync(), isFalse);
  });
}
