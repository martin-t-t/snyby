import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/download/process_runner.dart';

/// Uses POSIX tools (printf, sleep, sh): CI runs these on Linux.
void main() {
  const runner = IoProcessRunner();
  final skip = Platform.isWindows ? 'POSIX tools' : null;

  test('arguments reach the program verbatim, never through a shell',
      () async {
    const args = ['a b', '"quoted"', '; rm -rf /', r'$(id)', '*', '&&', "it's"];
    final lines = <String>[];
    final r = await runner.run('printf', [r'%s\n', ...args],
        onStdout: lines.add);
    expect(r.ok, isTrue);
    expect(lines, args);
    expect(r.stdout.trimRight().split('\n'), args);
  }, skip: skip);

  test('stderr and the exit code are reported', () async {
    final r = await runner.run('sh', ['-c', 'echo oops >&2; exit 3']);
    expect(r.exitCode, 3);
    expect(r.ok, isFalse);
    expect(r.stderr.trim(), 'oops');
  }, skip: skip);

  test('a timeout kills the program and everything it started', () async {
    final sw = Stopwatch()..start();
    // The child sleep keeps the output pipe open: if it survived, this would
    // wait the full 30 s.
    final r = await runner.run('sh', ['-c', 'sleep 30 & sleep 30; wait'],
        timeout: const Duration(milliseconds: 300));
    expect(r.timedOut, isTrue);
    expect(r.ok, isFalse);
    expect(sw.elapsed, lessThan(const Duration(seconds: 10)));
  }, skip: skip);

  test('cancelling stops the program', () async {
    final cancel = Completer<void>();
    final run = runner.run('sleep', ['30'], cancel: cancel.future);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    cancel.complete();
    final r = await run.timeout(const Duration(seconds: 10));
    expect(r.cancelled, isTrue);
    expect(r.timedOut, isFalse);
  }, skip: skip);
}
