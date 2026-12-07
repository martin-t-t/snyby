import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/library/tag_reader.dart';

void main() {
  final reader = MetadataTagReader();

  for (final ext in ['mp3', 'flac', 'm4a']) {
    test('reads tags from $ext', () async {
      final t = await reader.read('test/fixtures/audio/tone.$ext');
      expect(t.title, 'Tone');
      expect(t.artist, 'Fixture Artist');
      expect(t.album, 'Fixture Album');
      expect(t.trackNo, 3);
      expect(t.year, 2020);
      expect(t.durationMs, inInclusiveRange(800, 1500));
    });
  }

  test('untagged falls back to filename as title', () async {
    final t = await reader.read('test/fixtures/audio/untagged.mp3');
    expect(t.title, 'untagged');
    expect(t.artist, '');
  });

  test('corrupt file returns fallback, does not throw', () async {
    final dir = await Directory.systemTemp.createTemp('tags');
    final f = File('${dir.path}/broken.mp3')..writeAsBytesSync(List.filled(512, 7));
    final t = await reader.read(f.path);
    expect(t.title, 'broken');
    await dir.delete(recursive: true);
  });
}
