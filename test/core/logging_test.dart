import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/logging.dart';

void main() {
  test('redacts pairing token and fingerprint in URLs', () {
    final s = redact('pairing via snyby://pair?d=dev1&t=abc123&f=xyz&h=1.2.3.4:5');
    expect(s, isNot(contains('abc123')));
    expect(s, isNot(contains('xyz')));
    expect(s, contains('d=dev1'));
    expect(redact('format=mp3 key=k1'), 'format=mp3 key=***');
  });

  test('redacts URL userinfo and key/value secrets', () {
    final s = redact('GET https://user:pass@host/x {"secret": "s3cr3t", "rpcToken": 1}');
    expect(s, isNot(contains('user:pass')));
    expect(s, isNot(contains('s3cr3t')));
    expect(s, contains('host/x'));
  });

  test('ring buffer, daily files, prune and export', () async {
    final dir = await Directory.systemTemp.createTemp('logs');
    var day = DateTime(2026, 1, 1);
    final log = AppLog(dir: dir.path, capacity: 3, keepDays: 2, now: () => day);
    for (var i = 0; i < 5; i++) {
      log.add('line $i');
    }
    expect(log.recent, ['line 2', 'line 3', 'line 4']);
    day = DateTime(2026, 1, 2);
    log.add('day2');
    day = DateTime(2026, 1, 3);
    log.add('day3 key=supersecret');
    await log.prune();
    final names = dir.listSync().map((f) => p.basename(f.path)).toList()..sort();
    expect(names, ['snyby-2026-01-02.log', 'snyby-2026-01-03.log']);
    final exported = await File(await log.export()).readAsString();
    expect(exported, contains('day2'));
    expect(exported, isNot(contains('supersecret')));
    await dir.delete(recursive: true);
  });

  test('a severe error says where it came from', () async {
    final dir = await Directory.systemTemp.createTemp('logs');
    addTearDown(() => dir.delete(recursive: true));
    addTearDown(Logger.root.clearListeners);
    final log = AppLog(dir: dir.path)..attach();
    final stack = StackTrace.fromString('#0 first (a.dart:1)\n#1 second');
    Logger('x').warning('small', 'e', stack);
    expect(log.recent.single, isNot(contains('a.dart')));
    Logger('x').severe('big', 'e', stack);
    expect(log.recent.last, contains('#0 first (a.dart:1)\n    #1 second'));
  });

  test('clock warning when wall clock is far behind the library', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1000 * 3600 * 1000);
    expect(AppLog.clockWarning(now, null), isNull);
    expect(AppLog.clockWarning(now, now.millisecondsSinceEpoch), isNull);
    expect(AppLog.clockWarning(now, now.millisecondsSinceEpoch + 25 * 3600 * 1000),
        isNotNull);
  });
}
