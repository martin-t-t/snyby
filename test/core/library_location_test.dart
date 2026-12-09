import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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

  test('a music folder is saved as such; older choices are not one',
      () async {
    final loc = LibraryLocation(p.join(tmp.path, 'support'));
    await loc.write(const LibrarySetting(root: r'D:\Music', musicFolder: true));
    final s = await loc.read();
    expect(s.root, r'D:\Music');
    expect(s.musicFolder, isTrue);
    // A file written before the music folder existed.
    File(p.join(tmp.path, 'support', 'library_location.json'))
        .writeAsStringSync(r'{"root": "D:\\Music\\SnyBy"}');
    final old = await loc.read();
    expect(old.root, r'D:\Music\SnyBy');
    expect(old.musicFolder, isFalse);
  });

  test('folder checks', () async {
    final from = p.join(tmp.path, 'lib');
    expect(await checkLibraryFolder(from, from: from), contains('already'));
    expect(await checkLibraryFolder(p.join(from, 'objects', 'x'), from: from),
        contains('outside'));
    expect(await checkLibraryFolder(p.join(from, '.snyby', 'x'), from: from),
        contains('outside'));
    // The music folder may hold the old library folder, and the other way.
    expect(await checkLibraryFolder(tmp.path, from: from), isNull);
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
}
