import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/fractional_index.dart';

void main() {
  test('between(null, null) gives a key', () {
    expect(between(null, null), isNotEmpty);
  });

  test('between(a, null) is greater than a', () {
    final a = between(null, null);
    expect(between(a, null).compareTo(a), greaterThan(0));
  });

  test('between(null, b) is smaller than b', () {
    final b = between(null, null);
    expect(between(null, b).compareTo(b), lessThan(0));
  });

  test('between(a, b) is strictly between, including adjacent keys', () {
    for (final (a, b) in [('V', 'W'), ('V', 'V1'), ('1', '2'), ('z', 'zV'), ('0V', '1')]) {
      final m = between(a, b);
      expect(m.compareTo(a), greaterThan(0), reason: '$a < $m');
      expect(m.compareTo(b), lessThan(0), reason: '$m < $b');
      expect(m.endsWith('0'), isFalse);
    }
  });

  test('1000 sequential appends stay sorted and short', () {
    String? last;
    final keys = <String>[];
    for (var i = 0; i < 1000; i++) {
      last = between(last, null);
      keys.add(last);
    }
    expect([...keys]..sort(), keys);
    expect(keys.last.length, lessThan(40));
  });

  test('random insertions keep a strict order', () {
    final rnd = Random(42);
    final keys = <String>[between(null, null)];
    for (var i = 0; i < 2000; i++) {
      final pos = rnd.nextInt(keys.length + 1);
      final a = pos == 0 ? null : keys[pos - 1];
      final b = pos == keys.length ? null : keys[pos];
      keys.insert(pos, between(a, b));
    }
    for (var i = 1; i < keys.length; i++) {
      expect(keys[i - 1].compareTo(keys[i]), lessThan(0));
    }
  });

  test('rejects a >= b', () {
    expect(() => between('V', 'V'), throwsArgumentError);
  });
}
