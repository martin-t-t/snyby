import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/store_names.dart';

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

  test('removeRelative deletes the object', () async {
    final src = File(p.join(dir.path, 'src.mp3'))..writeAsStringSync('z');
    final d = await store.addCopy(src.path, hash, 'mp3');
    await store.removeRelative(store.relativeObjectPath(hash, 'mp3'));
    expect(File(d).existsSync(), isFalse);
    expect(Directory(dir.path).existsSync(), isTrue); // never the root
  });

  test('put without readable names keeps the content-addressed layout',
      () async {
    final src = File(p.join(dir.path, 'src.mp3'))..writeAsStringSync('z');
    final r = await store.put(src.path, hash, 'mp3',
        name: const StoreName(title: 'T', artist: 'A'));
    expect(r.path, 'objects/ab/$hash.mp3');
    expect(r.created, isTrue);
    expect((await store.put(src.path, hash, 'mp3')).created, isFalse);
    expect(store.workDir, dir.path);
  });

  group('readable layout', () {
    late ContentStore music;
    setUp(() => music = ContentStore(dir.path, readable: true));

    File source(String content) =>
        File(p.join(dir.path, 'in', '${content.hashCode}.src'))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);

    const name = StoreName(
        title: 'Last Regrets',
        artist: 'Kanon',
        album: 'Last Regrets／ Kaze no Tadoritsuku Basho',
        trackNo: 1);

    test('Artist/Album/NN Title.ext, copied or moved', () async {
      final src = source('one');
      final r = await music.put(src.path, hash, 'MP3', name: name);
      expect(r.path,
          'Kanon/Last Regrets／ Kaze no Tadoritsuku Basho/01 Last Regrets.mp3');
      expect(r.created, isTrue);
      expect(File(music.resolveRelative(r.path)).readAsStringSync(), 'one');
      expect(src.existsSync(), isTrue);

      final moved = source('two');
      final m = await music.put(moved.path, hash, 'mp3',
          name: const StoreName(title: 'Other', artist: 'Kanon'), move: true);
      expect(m.path, 'Kanon/Unknown album/Other.mp3');
      expect(moved.existsSync(), isFalse);
      expect(music.workDir, p.join(dir.path, '.snyby'));
    });

    test('never over an existing file: " (2)", " (3)"', () async {
      final mine = File(p.join(dir.path, 'Kanon',
          'Last Regrets／ Kaze no Tadoritsuku Basho', '01 Last Regrets.mp3'))
        ..createSync(recursive: true)
        ..writeAsStringSync('the user's file');
      final a = await music.put(source('a').path, hash, 'mp3', name: name);
      final b = await music.put(source('b').path, hash, 'mp3', name: name);
      expect(a.path, endsWith('01 Last Regrets (2).mp3'));
      expect(b.path, endsWith('01 Last Regrets (3).mp3'));
      expect(mine.readAsStringSync(), 'the user's file');
      expect(File(music.resolveRelative(a.path)).readAsStringSync(), 'a');
    });

    test('parallel puts of one name get different files', () async {
      final results = await Future.wait([
        for (var i = 0; i < 5; i++)
          music.put(source('p$i').path, hash, 'mp3', name: name),
      ]);
      final paths = results.map((r) => r.path).toSet();
      expect(paths, hasLength(5));
      final contents = {
        for (final r in results)
          File(music.resolveRelative(r.path)).readAsStringSync()
      };
      expect(contents, {'p0', 'p1', 'p2', 'p3', 'p4'});
    });

    test('removing a file removes the folders it emptied, not the root',
        () async {
      final keep = await music.put(source('k').path, hash, 'mp3',
          name: const StoreName(title: 'Keep', artist: 'Kanon', album: 'X'));
      final r = await music.put(source('r').path, hash, 'mp3', name: name);
      await music.removeRelative(r.path);
      expect(
          Directory(p.join(dir.path, 'Kanon',
                  'Last Regrets／ Kaze no Tadoritsuku Basho'))
              .existsSync(),
          isFalse);
      expect(File(music.resolveRelative(keep.path)).existsSync(), isTrue);
      await music.removeRelative(keep.path);
      expect(Directory(p.join(dir.path, 'Kanon')).existsSync(), isFalse);
      expect(Directory(dir.path).existsSync(), isTrue);
    });

    test('a folder with the user's files stays', () async {
      final r = await music.put(source('r').path, hash, 'mp3', name: name);
      final theirs = File(p.join(p.dirname(music.resolveRelative(r.path)),
          'cover.jpg'))
        ..writeAsStringSync('img');
      await music.removeRelative(r.path);
      expect(theirs.existsSync(), isTrue);
    });

    test('settle takes the plain name once it is free', () async {
      final first = await music.put(source('1').path, hash, 'mp3', name: name);
      final second = await music.put(source('2').path, hash, 'mp3', name: name);
      expect(await music.settle(second.path, name, 'mp3'), isNull); // taken
      await music.removeRelative(first.path);
      expect(await music.settle(second.path, name, 'mp3'), first.path);
      expect(File(music.resolveRelative(first.path)).readAsStringSync(), '2');
      expect(File(music.resolveRelative(second.path)).existsSync(), isFalse);
    });

    test('a failed put leaves nothing behind', () async {
      await expectLater(
          music.put(p.join(dir.path, 'missing.mp3'), hash, 'mp3', name: name),
          throwsA(isA<FileSystemException>()));
      expect(Directory(p.join(dir.path, 'Kanon')).existsSync(), isFalse);
    });
  });

  test('resolveRelative rejects escapes', () {
    expect(store.resolveRelative('objects/ab/$hash.mp3'),
        p.join(dir.path, 'objects', 'ab', '$hash.mp3'));
    expect(() => store.resolveRelative('../evil.mp3'), throwsArgumentError);
  });
}
