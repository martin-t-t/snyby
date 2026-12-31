import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/player/loudness.dart';

void main() {
  const hash = 'h';
  double gain(double lufs, double peak) => Loudness(lufs, peak, hash).gainDb;

  test('loud songs come down, quiet ones up without distortion', () {
    expect(gain(-8, 0), -6);
    expect(gain(-14, 0), 0);
    expect(gain(-18, -10), 4);
    expect(gain(-18, -3), 2, reason: 'its peak stays under -1 dB');
    expect(gain(-18, 0), 0);
    expect(gain(-30, -25), 6, reason: 'never more than 6 dB up');
    expect(gain(-70, -70), 0, reason: 'silence is left alone');
  });

  test('kept as text, for one file only', () {
    final text = const Loudness(-8.23, -0.1, hash).encode();
    expect(text, '-8.2|-0.1|h');
    expect(Loudness.parse(text, contentHash: hash)!.gainDb, closeTo(-5.8, 1e-9));
    expect(Loudness.parse(text, contentHash: 'other'), isNull);
    for (final bad in [
      null, '', 'x', '-8|h', 'NaN|0|h', '-8|Infinity|h', '900|0|h', '-8|a|h', //
    ]) {
      expect(Loudness.parse(bad, contentHash: hash), isNull, reason: '$bad');
    }
  });

  test('mpv cubes its volume: exact dB for the gains', () {
    // What mpv does with it, in dB.
    double heard(double v) => 60 * math.log(v / 100) / math.ln10;
    expect(mpvVolume(1), 100);
    expect(mpvVolume(.5), 50, reason: "the slider keeps mpv's curve");
    expect(mpvVolume(0), 0);
    expect(heard(mpvVolume(1, gainDb: -6)), closeTo(-6, 1e-6));
    expect(heard(mpvVolume(1, gainDb: 6)), closeTo(6, 1e-6));
    // The equalizer's -6 dB used to come out as -18 dB.
    expect(heard(mpvVolume(1, preamp: math.pow(10, -6 / 20).toDouble())),
        closeTo(-6, 1e-6));
    expect(mpvVolume(1, gainDb: 40), 130);
  });
}
