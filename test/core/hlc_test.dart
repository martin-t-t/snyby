import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';

void main() {
  test('parse handles UUID device ids containing dashes', () {
    const id = '123e4567-e89b-12d3-a456-426614174000';
    final h = Hlc.parse('0000000000001-00000-$id');
    expect(h.deviceId, id);
    expect(h.millis, 1);
  });

  test('parse rejects malformed input', () {
    expect(() => Hlc.parse('garbage'), throwsFormatException);
  });

  test('parse accepts only plain digits: one spelling per value', () {
    // int.parse would read all of these, but merges compare HLC strings.
    for (final s in [
      '+000000001000-00000-dev',
      '0x00000003e8-00000-dev',
      '0000000001000-+0000-dev',
      '0000000001000-0x001-dev',
      '0000000001000- 0001-dev',
      '-000000001000-00000-dev',
      '00000000010e3-00000-dev',
    ]) {
      expect(() => Hlc.parse(s), throwsFormatException, reason: s);
      expect(Hlc.tryParse(s), isNull, reason: s);
    }
    expect(Hlc.tryParse('0000000001000-00001-dev'),
        const Hlc(1000, 1, 'dev'));
  });

  test('counter never exceeds 99999: send() rolls into next millisecond', () {
    final clock = HlcClock('dev-a', nowMillis: () => 1000);
    clock.seed(const Hlc(1000, 99999, 'dev-a'));
    final h = clock.send();
    expect(h.millis, 1001);
    expect(h.counter, 0);
  });

  test('seed() with lower value is a no-op', () {
    final clock = HlcClock('dev-a', nowMillis: () => 0);
    clock.seed(const Hlc(5000, 3, 'x'));
    clock.seed(const Hlc(10, 0, 'x'));
    expect(clock.last.millis, 5000);
  });

  test('local wall clock jumping forward is accepted', () {
    var now = 1000;
    final clock = HlcClock('dev-a', nowMillis: () => now);
    clock.send();
    now = 1000 + 48 * 3600 * 1000;
    expect(clock.send().millis, now);
  });

  test('serialises sortably and round-trips', () {
    const h = Hlc(1700000000000, 3, 'dev-a');
    expect(h.toString(), '1700000000000-00003-dev-a');
    expect(Hlc.parse(h.toString()), h);
  });

  test('send() is monotonic even if wall clock goes backwards', () {
    var now = 1000;
    final clock = HlcClock('dev-a', nowMillis: () => now);
    final a = clock.send();
    now = 900;
    final b = clock.send();
    expect(b.compareTo(a), greaterThan(0));
    expect(b.millis, 1000);
    expect(b.counter, 1);
  });

  test('receive() advances past a remote timestamp', () {
    final clock = HlcClock('dev-a', nowMillis: () => 1000);
    clock.receive(const Hlc(5000, 7, 'dev-b'));
    final next = clock.send();
    expect(next.millis, 5000);
    expect(next.counter, 9);
  });

  test('receive() rejects remote drift beyond maxDrift', () {
    final clock = HlcClock('dev-a', nowMillis: () => 0, maxDriftMillis: 60000);
    expect(() => clock.receive(const Hlc(120000, 0, 'dev-b')),
        throwsA(isA<ClockDriftException>()));
  });

  test('ties broken by device id', () {
    expect(const Hlc(1, 0, 'a').compareTo(const Hlc(1, 0, 'b')), lessThan(0));
  });

  test('string order equals compareTo order', () {
    final xs = [
      const Hlc(10, 2, 'b'),
      const Hlc(9, 99, 'z'),
      const Hlc(10, 2, 'a'),
      const Hlc(10, 10, 'a'),
    ];
    final byCmp = [...xs]..sort();
    final byStr = [...xs]..sort((x, y) => x.toString().compareTo(y.toString()));
    expect(byStr, byCmp);
  });
}
