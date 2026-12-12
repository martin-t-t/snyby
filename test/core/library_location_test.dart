import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hashing.dart';
import 'package:snyby/core/library_location.dart';

void main() {
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_loc_'));
  tearDown(() => tmp.delete(recursive: true));

  File put(String root, String rel, String content) =>
      File(p.join(root, 'objects', rel))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

  test('the choice is saved next to the database', () async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    expect((await loc.read()).chosen, isFalse);
    await loc.write(const LibrarySetting(root: r'D:\Music\SnyBy', moveFrom: 'old'));
    final s = await loc.read();
    expect(s.root, r'D:\Music\SnyBy');
    expect(s.moveFrom, 'old');
    await loc.write(const LibrarySetting(root: r'D:\Music\SnyBy'));
    expect((await loc.read()).moveFrom, isNull);
  });

  test('a damaged file asks again', () async {
    final support = Directory(p.join(tmp.path, 'support'))..createSync();
    File(p.join(support.path, 'library_location.json')).writeAsStringSync('{');
    expect((await LibraryLocation(support.path).read()).chosen, isFalse);
  });

  test('the picked folder is the library folder', () {
    expect(libraryFolderIn(p.join('D', 'Music')), p.join('D', 'Music'));
    expect(libraryFolderIn(p.join('D', 'Music', '')), p.join('D', 'Music'));
  });

  test('folder checks', () async {
    final from = p.join(tmp.path, 'lib');
    expect(await checkLibraryFolder(from, from: from), contains('already'));
    expect(await checkLibraryFolder(p.join(from, 'objects', 'x'), from: from),
        contains('outside'));
    expect(await checkLibraryFolder(p.join(tmp.path, 'new'), from: from), isNull);
    expect(Directory(p.join(tmp.path, 'new')).existsSync(), isTrue);
  });

  test('the store moves; files already there are kept; empty folders go',
      () async {
    final from = p.join(tmp.path, 'from');
    final to = p.join(tmp.path, 'to');
    put(from, p.join('ab', 'ab12.opus'), 'one');
    put(from, p.join('cd', 'cd34.flac'), 'two');
    put(to, p.join('cd', 'cd34.flac'), 'two'); // moved before an interruption
    File(p.join(from, 'unrelated.txt')).writeAsStringSync('stays');

    final progress = <int>[];
    final moved = await moveStore(from, to,
        onProgress: (done, total) => progress.add(done));
    expect(moved, 2);
    expect(progress.last, 2);
    expect(File(p.join(to, 'objects', 'ab', 'ab12.opus')).readAsStringSync(), 'one');
    expect(File(p.join(to, 'objects', 'cd', 'cd34.flac')).readAsStringSync(), 'two');
    expect(Directory(p.join(from, 'objects')).existsSync(), isFalse);
    expect(File(p.join(from, 'unrelated.txt')).existsSync(), isTrue);

    // Running again (e.g. after a crash) is harmless.
    expect(await moveStore(from, to), 0);
  });

  test('a whole drive is refused', () async {
    expect(await checkLibraryFolder(p.rootPrefix(tmp.path)), contains('drive'));
  });

  test("SnyBy's readable files move; the user's own stay; clashes get (2)",
      () async {
    final from = p.join(tmp.path, 'from');
    final to = p.join(tmp.path, 'to');
    File one(String root, String rel, String content) =>
        File(p.joinAll([root, ...rel.split('/')]))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);
    one(from, 'Ado/Kyougen/01 Yokoku.mp3', 'ours');
    one(from, 'Ado/Single.mp3', 'single');
    one(from, 'Mine/own.mp3', 'theirs'); // not SnyBy's: stays
    one(to, 'Ado/Single.mp3', 'already in the new folder');
    put(from, p.join('ab', 'ab12.opus'), 'hashed');

    final renamed = <String, String>{};
    final moved = await moveStore(from, to,
        owned: const [
          'Ado/Kyougen/01 Yokoku.mp3',
          'Ado/Single.mp3',
          'objects/ab/ab12.opus',
        ],
        renamed: renamed);
    expect(moved, 3);
    expect(File(p.join(to, 'Ado', 'Kyougen', '01 Yokoku.mp3')).readAsStringSync(),
        'ours');
    expect(File(p.join(to, 'Ado', 'Single (2).mp3')).readAsStringSync(),
        'single');
    expect(File(p.join(to, 'Ado', 'Single.mp3')).readAsStringSync(),
        'already in the new folder');
    expect(renamed, {'Ado/Single.mp3': 'Ado/Single (2).mp3'});
    expect(File(p.join(to, 'objects', 'ab', 'ab12.opus')).existsSync(), isTrue);
    expect(File(p.join(from, 'Mine', 'own.mp3')).existsSync(), isTrue);
    expect(Directory(p.join(from, 'Ado')).existsSync(), isFalse);

    // Again after an interruption: nothing moves twice.
    final again = <String, String>{};
    await moveStore(from, to,
        owned: const ['Ado/Kyougen/01 Yokoku.mp3', 'Ado/Single (2).mp3'],
        renamed: again);
    expect(again, isEmpty);
    expect(File(p.join(to, 'Ado', 'Single (3).mp3')).existsSync(), isFalse);
  });

  group('a move cut short, then run again', () {
    late String from;
    late String to;
    File one(String root, String rel, String content) =>
        File(p.joinAll([root, ...rel.split('/')]))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);
    String read(String root, String rel) =>
        File(p.joinAll([root, ...rel.split('/')])).readAsStringSync();
    const owned = ['Ado/Single.mp3', 'Ado/Usseewa.mp3'];

    setUp(() {
      from = p.join(tmp.path, 'from');
      to = p.join(tmp.path, 'to');
      one(from, 'Ado/Single.mp3', 'ours');
      one(from, 'Ado/Usseewa.mp3', 'second');
      // The user's own, different file, at the same place in the new folder.
      one(to, 'Ado/Single.mp3', "the user's own");
    });

    // Moves until [stopAfter] readable files moved, then "crashes".
    Future<void> interrupted({File? journal, int stopAfter = 1}) async {
      await expectLater(
          moveStore(from, to, owned: owned, journal: journal,
              onProgress: (done, total) {
            if (done == stopAfter) throw const FileSystemException('crash');
          }),
          throwsA(isA<FileSystemException>()));
      // The clash was moved as "(2)"; the other file not yet.
      expect(read(to, 'Ado/Single (2).mp3'), 'ours');
      expect(File(p.join(from, 'Ado', 'Usseewa.mp3')).existsSync(), isTrue);
    }

    test('the journal keeps the "(2)" rename', () async {
      final journal = File(p.join(tmp.path, 'support', 'move.journal'));
      await interrupted(journal: journal);

      final renamed = <String, String>{};
      await moveStore(from, to,
          owned: owned, journal: journal, renamed: renamed);
      expect(renamed, {'Ado/Single.mp3': 'Ado/Single (2).mp3'});
      expect(read(to, 'Ado/Single.mp3'), "the user's own");
      expect(read(to, 'Ado/Usseewa.mp3'), 'second');
    });

    test('without a journal entry, the content hash finds the file',
        () async {
      await interrupted();
      final hashes = {
        'Ado/Single.mp3':
            await sha256File(p.join(to, 'Ado', 'Single (2).mp3')),
        'Ado/Usseewa.mp3':
            await sha256File(p.join(from, 'Ado', 'Usseewa.mp3')),
      };
      final renamed = <String, String>{};
      await moveStore(from, to,
          owned: owned, hashes: hashes, renamed: renamed);
      expect(renamed, {'Ado/Single.mp3': 'Ado/Single (2).mp3'});
    });

    test('a journal line cut by the crash is skipped', () async {
      final journal = File(p.join(tmp.path, 'support', 'move.journal'));
      await interrupted(journal: journal);
      journal.writeAsStringSync('["Ado/Usse', mode: FileMode.append);

      final renamed = <String, String>{};
      await moveStore(from, to,
          owned: owned, journal: journal, renamed: renamed);
      expect(renamed, {'Ado/Single.mp3': 'Ado/Single (2).mp3'});
      expect(read(to, 'Ado/Usseewa.mp3'), 'second');
      // Still readable for a third run.
      final again = <String, String>{};
      await moveStore(from, to,
          owned: owned, journal: journal, renamed: again);
      expect(again, {'Ado/Single.mp3': 'Ado/Single (2).mp3'});
    });

    test("another move's journal is not used", () async {
      final journal = File(p.join(tmp.path, 'support', 'move.journal'));
      await interrupted(journal: journal);
      final elsewhere = p.join(tmp.path, 'elsewhere');
      one(from, 'Ado/Single.mp3', 'ours again');
      final renamed = <String, String>{};
      await moveStore(from, elsewhere,
          owned: owned, journal: journal, renamed: renamed);
      expect(renamed, isEmpty);
      expect(read(elsewhere, 'Ado/Single.mp3'), 'ours again');
    });
  });

  test('a chosen folder that is not there is not created', () async {
    final gone = p.join(tmp.path, 'unplugged', 'Music');
    expect(await libraryFolderUnavailable(gone), contains('not available'));
    expect(Directory(gone).existsSync(), isFalse);
    expect(await libraryFolderUnavailable(tmp.path), isNull);
  });
}
