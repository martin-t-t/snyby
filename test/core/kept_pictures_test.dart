import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/kept_pictures.dart';

void main() {
  late Directory tmp;
  late Directory dir;
  final asked = <String>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('snyby_kept_');
    dir = Directory(p.join(tmp.path, 'covers'));
    asked.clear();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<Uint8List> web(Uri uri) async {
    asked.add(uri.path);
    return Uint8List(1000)..fillRange(0, 1000, uri.path.length);
  }

  KeptPictures open({int maxBytes = 1 << 20, DateTime? now}) => KeptPictures(
      dir: dir,
      maxBytes: maxBytes,
      fetch: web,
      now: now == null ? null : () => now);

  List<File> files() => dir.listSync().whereType<File>().toList();

  test('a picture is downloaded once, then read from disk', () async {
    final first = open();
    final both = await Future.wait(
        [first.read('https://a.test/1'), first.read('https://a.test/1')]);
    expect(both.first, both.last);
    expect(asked, ['/1']);

    // SnyBy started again, offline.
    final offline = KeptPictures(
        dir: dir, fetch: (_) async => throw const SocketException('offline'));
    expect(await offline.read('https://a.test/1'), both.first);
    await expectLater(offline.read('https://a.test/2'),
        throwsA(isA<SocketException>()));
    // One that failed is asked for again.
    expect(await open().read('https://a.test/2'), hasLength(1000));
    expect(files(), hasLength(2));
  });

  test('past its limit, those not seen for longest go', () async {
    final kept = open(maxBytes: 5000);
    for (var i = 0; i < 5; i++) {
      await kept.read('https://a.test/$i');
    }
    expect(files(), hasLength(5));
    final day = DateTime.now();
    for (final f in files()) {
      f.setLastModifiedSync(day.subtract(const Duration(days: 40)));
    }
    // Seen again, from disk: it stays.
    await open(maxBytes: 5000).read('https://a.test/0');
    await kept.read('https://a.test/new');
    expect(files().length, lessThanOrEqualTo(5));
    asked.clear();
    await kept.read('https://a.test/0');
    await kept.read('https://a.test/new');
    expect(asked, isEmpty);
  });

  test('a disk that refuses still gives the picture', () async {
    // A file where the folder should be.
    File(dir.path).writeAsStringSync('x');
    expect(await open().read('https://a.test/1'), hasLength(1000));
    expect(asked, ['/1']);
  });

  testWidgets('what is not a picture is not kept', (tester) async {
    // Outside the test's own clock, KeptPictures too: a future made inside
    // it only moves on when the test pumps.
    final error = await tester.runAsync(() {
      final kept = open();
      final failed = Completer<Object>();
      KeptImage('https://a.test/1', kept)
          .resolve(ImageConfiguration.empty)
          .addListener(ImageStreamListener(
              (_, _) => failed.completeError('it was drawn'),
              onError: (e, _) => failed.complete(e)));
      return failed.future.timeout(const Duration(seconds: 20));
    });
    expect(asked, ['/1']);
    expect(error, isNotNull);
    expect(files(), isEmpty);
  });
}
