import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/library/scanner.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('scan');
    File('test/fixtures/audio/tone.mp3').copySync(p.join(dir.path, 'a.mp3'));
    Directory(p.join(dir.path, 'sub')).createSync();
    File('test/fixtures/audio/tone.flac').copySync(p.join(dir.path, 'sub', 'b.FLAC'));
    File(p.join(dir.path, 'cover.jpg')).writeAsStringSync('img');
    File('test/fixtures/audio/tone.mp3').copySync(p.join(dir.path, '.hidden.mp3'));
    Directory(p.join(dir.path, '.git')).createSync();
    File('test/fixtures/audio/tone.mp3').copySync(p.join(dir.path, '.git', 'c.mp3'));
  });
  tearDown(() => dir.delete(recursive: true));

  test('finds audio recursively, skipping hidden and non-audio', () async {
    final found = await const Scanner().scan(dir.path).toList();
    expect(found.map((f) => p.basename(f.path)).toSet(), {'a.mp3', 'b.FLAC'});
  });

  test('skips files unchanged since the known snapshot', () async {
    final first = await const Scanner().scan(dir.path).toList();
    final known = {for (final f in first) f.path: (f.size, f.mtime)};
    expect(await const Scanner().scan(dir.path, known: known).toList(), isEmpty);
    File(p.join(dir.path, 'a.mp3')).writeAsBytesSync([1, 2, 3]);
    final changed = await const Scanner().scan(dir.path, known: known).toList();
    expect(changed.map((f) => p.basename(f.path)), ['a.mp3']);
  });

  test('missing root yields nothing', () async {
    expect(await const Scanner().scan(p.join(dir.path, 'nope')).toList(), isEmpty);
  });

  test('case-insensitive (Windows): a known path in another case is known',
      () async {
    final first = await const Scanner().scan(dir.path).toList();
    final known = {
      for (final f in first)
        p.join(p.dirname(f.path), p.basename(f.path).toUpperCase()):
            (f.size, f.mtime),
    };
    expect(
        await const Scanner(caseInsensitive: true)
            .scan(dir.path, known: known)
            .toList(),
        isEmpty);
    // Case-sensitive file systems keep them apart.
    expect(await const Scanner(caseInsensitive: false)
        .scan(dir.path, known: known)
        .toList(), hasLength(2));
  });
}
