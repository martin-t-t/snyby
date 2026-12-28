import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/start_timing.dart';

void main() {
  test('one line: each step once, and how long the window was stuck',
      () async {
    final lines = <String>[];
    final t = StartTiming(log: lines.add)
      ..mark('player')
      ..mark('player');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    // The window's thread kept busy.
    final busy = Stopwatch()..start();
    while (busy.elapsedMilliseconds < 400) {}
    await Future<void>.delayed(const Duration(milliseconds: 60));
    t
      ..mark('playing')
      ..finish()
      ..mark('late')
      ..finish();
    expect(lines, hasLength(1));
    final m = RegExp(r'^player \d\.\d\d, playing (\d\.\d\d), '
            r'window stuck at most (\d\.\d\d) s \(at \d\.\d\d\)$')
        .firstMatch(lines.single);
    expect(m, isNotNull, reason: lines.single);
    expect(double.parse(m![1]!), greaterThan(0.5));
    expect(double.parse(m[2]!), greaterThan(0.25));
  });

  test('closed first: nothing written; never played: written anyway',
      () async {
    final lines = <String>[];
    StartTiming(log: lines.add).cancel();
    StartTiming(log: lines.add, within: const Duration(milliseconds: 30));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(lines, hasLength(1));
  });
}
