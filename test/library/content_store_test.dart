import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show Value;
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/library_names.dart';
import 'package:snyby/sync/file_sync.dart';

void main() {
  late Directory dir;
  late ContentStore store;
  final hash = 'ab${'c' * 62}';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('store');
    store = ContentStore(dir.path);
  });
  tearDown(() => dir.delete(recursive: true));

  test('objectPath layout', () {
    expect(store.objectPath(hash, 'MP3'),
        p.join(dir.path, 'objects', 'ab', '$hash.mp3'));
    expect(store.relativeObjectPath(hash, 'mp3'), 'objects/ab/$hash.mp3');
  });

  test('objectPath rejects bad hash or extension', () {
    expect(() => store.objectPath('../x', 'mp3'), throwsArgumentError);
    expect(() => store.objectPath(hash, '../mp3'), throwsArgumentError);
    expect(() => store.objectPath(hash, 'exe'), throwsArgumentError);
  });

  test('addCopy copies atomically and is idempotent', () async {
    final src = File(p.join(dir.path, 'src.mp3'))..writeAsStringSync('x');
    final d1 = await store.addCopy(src.path, hash, 'mp3');
    final d2 = await store.addCopy(src.path, hash, 'mp3');
    expect(d1, d2);
    expect(File(d1).readAsStringSync(), 'x');
    expect(src.existsSync(), isTrue);
    // None of OUR temp files left (Windows/AV may briefly create its own).
    final ours = RegExp(r'^[0-9a-f]{64}\.mp3\.[0-9a-f-]{36}\.tmp$');
    expect(
        Directory(p.dirname(d1))
            .listSync()
            .where((f) => ours.hasMatch(p.basename(f.path))),
        isEmpty);
  });

  test('addMove moves the source', () async {
    final src = File(p.join(dir.path, 'src.mp3'))..writeAsStringSync('y');
    final d = await store.addMove(src.path, hash, 'mp3');
    expect(File(d).readAsStringSync(), 'y');
    expect(src.existsSync(), isFalse);
  });

  test('remove deletes the object', () async {
    final src = File(p.join(dir.path, 'src.mp3'))..writeAsStringSync('z');
    final d = await store.addCopy(src.path, hash, 'mp3');
    await store.remove(hash, 'mp3');
    expect(File(d).existsSync(), isFalse);
  });

  test('resolveRelative rejects escapes', () {
    expect(store.resolveRelative('objects/ab/$hash.mp3'),
        p.join(dir.path, 'objects', 'ab', '$hash.mp3'));
    expect(() => store.resolveRelative('../evil.mp3'), throwsArgumentError);
  });

  group('readable names', () {
    late ContentStore lib;
    const name = LibraryName(
        title: 'Yokoku', artist: 'Ado', album: 'Kyougen', trackNo: 1);

    setUp(() => lib = ContentStore(dir.path, readableNames: true));

    File source(String content) =>
        File(p.join(dir.path, 'in-${content.hashCode}.mp3'))
          ..writeAsStringSync(content);

    test('a copy lands at Artist/Album/01 Title.ext', () async {
      final src = source('one');
      final rel =
          await lib.place(src.path, hash: hash, ext: 'MP3', name: name);
      expect(rel, 'Ado/Kyougen/01 Yokoku.mp3');
      expect(File(lib.resolveRelative(rel)).readAsStringSync(), 'one');
      expect(src.existsSync(), isTrue);
    });

    test('a move takes the source away', () async {
      final src = source('two');
      final rel = await lib.place(src.path,
          hash: hash, ext: 'mp3', name: name, move: true);
      expect(File(lib.resolveRelative(rel)).readAsStringSync(), 'two');
      expect(src.existsSync(), isFalse);
    });

    test('a taken name gets (2), (3)', () async {
      final a = await lib.place(source('a').path,
          hash: hash, ext: 'mp3', name: name);
      final b = await lib.place(source('b').path,
          hash: hash, ext: 'mp3', name: name);
      final c = await lib.place(source('c').path,
          hash: hash, ext: 'mp3', name: name);
      expect([a, b, c], [
        'Ado/Kyougen/01 Yokoku.mp3',
        'Ado/Kyougen/01 Yokoku (2).mp3',
        'Ado/Kyougen/01 Yokoku (3).mp3',
      ]);
      expect(File(lib.resolveRelative(b)).readAsStringSync(), 'b');
    });

    test('songs placed at once never share a name', () async {
      final srcs = [for (var i = 0; i < 6; i++) source('s$i')];
      final rels = await Future.wait([
        for (final s in srcs)
          lib.place(s.path, hash: hash, ext: 'mp3', name: name),
      ]);
      expect(rels.toSet(), hasLength(6));
      for (var i = 0; i < 6; i++) {
        expect(File(lib.resolveRelative(rels[i])).readAsStringSync(), 's$i');
      }
    });

    test('a user file already there is never overwritten', () async {
      final mine = File(p.join(dir.path, 'Ado', 'Kyougen', '01 Yokoku.mp3'))
        ..createSync(recursive: true)
        ..writeAsStringSync('mine');
      final rel = await lib.place(source('new').path,
          hash: hash, ext: 'mp3', name: name);
      expect(rel, 'Ado/Kyougen/01 Yokoku (2).mp3');
      expect(mine.readAsStringSync(), 'mine');
    });

    test('without a name, by hash as before', () async {
      final rel = await lib.place(source('x').path, hash: hash, ext: 'mp3');
      expect(rel, 'objects/ab/$hash.mp3');
    });

    test('removeRelative deletes the file and the folders it empties',
        () async {
      final rel = await lib.place(source('r').path,
          hash: hash, ext: 'mp3', name: name);
      await lib.removeRelative(rel);
      expect(File(lib.resolveRelative(rel)).existsSync(), isFalse);
      expect(Directory(p.join(dir.path, 'Ado')).existsSync(), isFalse);
      expect(Directory(dir.path).existsSync(), isTrue);
      // Gone already: nothing to do.
      await lib.removeRelative(rel);
    });

    test('rename follows new tags, and keeps a name already right', () async {
      final rel = await lib.place(source('t').path,
          hash: hash, ext: 'mp3', name: name);
      expect(await lib.rename(rel, name), rel);
      final to = await lib.rename(
          rel,
          const LibraryName(
              title: 'Yokoku (Live)', artist: 'Ado', album: 'Live', trackNo: 4));
      expect(to, 'Ado/Live/04 Yokoku (Live).mp3');
      expect(File(lib.resolveRelative(to)).readAsStringSync(), 't');
      expect(Directory(p.join(dir.path, 'Ado', 'Kyougen')).existsSync(),
          isFalse);
    });

    test('rename takes the plain name once it is free', () async {
      final first = await lib.place(source('old').path,
          hash: hash, ext: 'mp3', name: name);
      final second = await lib.place(source('new').path,
          hash: hash, ext: 'mp3', name: name);
      expect(second, endsWith('(2).mp3'));
      await lib.removeRelative(first);
      expect(await lib.rename(second, name), first);
    });
  });

  test('a place a store row names in another case is taken, file or not',
      () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final lib = ContentStore(dir.path, readableNames: true, db: db);
    // Another song's row; its file is away for now (being renamed, synced).
    await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
        path: 'ADO/kyougen/01 yokoku.mp3',
        contentHash: 'c' * 64,
        source: 'store',
        size: 1,
        mtime: 0,
        missing: const Value(false)));
    final src = File(p.join(dir.path, 'in.mp3'))..writeAsStringSync('new');
    final rel = await lib.place(src.path,
        hash: hash,
        ext: 'mp3',
        name: const LibraryName(
            title: 'Yokoku', artist: 'Ado', album: 'Kyougen', trackNo: 1));
    expect(rel, 'Ado/Kyougen/01 Yokoku (2).mp3');
  });

  group('a place is never taken from another app', () {
    late ContentStore lib;
    const name = LibraryName(
        title: 'Yokoku', artist: 'Ado', album: 'Kyougen', trackNo: 1);

    setUp(() => lib = ContentStore(dir.path, readableNames: true));

    test('moveIfFree leaves a file that is there alone', () async {
      final mine = File(p.join(dir.path, 'Ado', 'mine.mp3'))
        ..createSync(recursive: true)
        ..writeAsStringSync('mine');
      final theirs = File(p.join(dir.path, 'Ado', 'theirs.mp3'))
        ..writeAsStringSync('theirs');
      await expectLater(lib.moveIfFree('Ado/mine.mp3', 'Ado/theirs.mp3'),
          throwsA(isA<FileSystemException>()));
      expect(mine.readAsStringSync(), 'mine');
      expect(theirs.readAsStringSync(), 'theirs');

      await lib.moveIfFree('Ado/mine.mp3', 'Ado/free.mp3');
      expect(mine.existsSync(), isFalse);
      expect(File(p.join(dir.path, 'Ado', 'free.mp3')).readAsStringSync(),
          'mine');
    });

    test('a place that failed is given back (no empty file left)', () async {
      await expectLater(
          lib.place(p.join(dir.path, 'gone.mp3'),
              hash: hash, ext: 'mp3', name: name),
          throwsA(isA<FileSystemException>()));
      expect(File(p.join(dir.path, 'Ado', 'Kyougen', '01 Yokoku.mp3'))
          .existsSync(), isFalse);
    });

    test('a rename never replaces a file another app put there', () async {
      final src = File(p.join(dir.path, 'in.mp3'))..writeAsStringSync('song');
      final rel = await lib.place(src.path, hash: hash, ext: 'mp3', name: name);
      const other = LibraryName(title: 'Other', artist: 'Ado');
      final theirs = File(p.join(dir.path, 'Ado', 'Other.mp3'))
        ..writeAsStringSync('theirs');
      final to = await lib.rename(rel, other);
      expect(to, 'Ado/Other (2).mp3');
      expect(theirs.readAsStringSync(), 'theirs');
      expect(File(lib.resolveRelative(to)).readAsStringSync(), 'song');
    });
  });

  test('unnumbered strips the " (n)" a taken place gave', () {
    expect(unnumbered('A/B/01 T (2).mp3'), 'A/B/01 T.mp3');
    expect(unnumbered('A/B/01 T (12).flac'), 'A/B/01 T.flac');
    expect(unnumbered('A/B/01 T.mp3'), isNull);
    expect(unnumbered('A (2)/B.mp3'), isNull);
  });

  test('a song rewritten while its old file was open takes its name back '
      'once the old file goes', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    final lib = ContentStore(dir.path, readableNames: true, db: db);
    const name = LibraryName(
        title: 'Yokoku', artist: 'Ado', album: 'Kyougen', trackNo: 1);
    final oldHash = 'a' * 64;
    final newHash = 'b' * 64;
    Future<String> placed(String content, String h) async {
      final src = File(p.join(dir.path, 'in-$content.mp3'))
        ..writeAsStringSync(content);
      final rel = await lib.place(src.path, hash: h, ext: 'mp3', name: name);
      await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
          path: rel,
          contentHash: h,
          source: 'store',
          size: content.length,
          mtime: 0,
          missing: const Value(false)));
      return rel;
    }

    final t = await repo.createTrack(NewTrack(
        contentHash: oldHash,
        title: 'Yokoku',
        artist: 'Ado',
        album: 'Kyougen',
        trackNo: 1,
        fileExt: 'mp3',
        fileSize: 3));
    final first = await placed('old', oldHash);
    // Tags written while it played: the new file could not take the
    // name, and the old one could not be deleted.
    final second = await placed('new', newHash);
    expect(second, 'Ado/Kyougen/01 Yokoku (2).mp3');
    await repo.replaceTrackFile(t.id,
        contentHash: newHash, fileExt: 'mp3', fileSize: 3);

    expect(await FileSync(db: db, store: lib).removeDeleted(), 1);
    final row = (await db.select(db.localFiles).get()).single;
    expect(row.contentHash, newHash);
    expect(row.path, first);
    expect(File(lib.resolveRelative(first)).readAsStringSync(), 'new');
    expect(File(lib.resolveRelative(second)).existsSync(), isFalse);
  });
}
