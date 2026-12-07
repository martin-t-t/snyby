import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hashing.dart';
import 'package:snyby/core/ids.dart';

void main() {
  test('sha256File matches known digest and handles >1 chunk', () async {
    final dir = await Directory.systemTemp.createTemp('hash');
    final f = File('${dir.path}/x.bin');
    await f.writeAsBytes(List.filled(3 * 1024 * 1024 + 7, 0x61));
    final h = await sha256File(f.path);
    expect(h, hasLength(64));
    expect(h, await sha256File(f.path));
    await f.writeAsString('abc');
    expect(await sha256File(f.path),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    await dir.delete(recursive: true);
  });

  test('isHexSha256', () {
    expect(isHexSha256('a' * 64), isTrue);
    expect(isHexSha256('../etc/passwd'), isFalse);
    expect(isHexSha256('A' * 64), isFalse);
  });

  test('trackIdForHash is stable and content-specific', () {
    expect(trackIdForHash('a' * 64), trackIdForHash('a' * 64));
    expect(trackIdForHash('a' * 64), isNot(trackIdForHash('b' * 64)));
  });
}
