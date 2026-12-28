import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:snyby/app/quit.dart';

void main() {
  test('stopAll runs every step and names the ones that did not stop',
      () async {
    final log = Logger.detached('quit');
    final said = <String>[];
    log.onRecord.listen((r) => said.add(r.message));
    var stopped = false;
    await stopAll({
      'broken': () async => throw StateError('no'),
      'stuck': () => Completer<void>().future,
      'fine': () async => stopped = true,
    }, log: log, limit: const Duration(milliseconds: 50));
    expect(stopped, isTrue);
    expect(said, hasLength(2));
    expect(said, contains(startsWith('broken did not stop cleanly')));
    expect(said, contains(startsWith('stuck did not stop cleanly')));
  });
}
