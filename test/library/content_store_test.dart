import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/library/content_store.dart';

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
}
