import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/format_bytes.dart';
import 'package:snyby/download/size_estimate.dart';
import 'package:snyby/download/upgrade.dart';

void main() {
  test('a song of 4 minutes, by quality', () {
    const fourMin = 240000;
    // 240 s × 900 kbit/s ÷ 8 = 27 MB.
    expect(estimateDownloadBytes([fourMin], UpgradeQuality.flac), 27000000);
    expect(estimateDownloadBytes([fourMin], UpgradeQuality.mp3), 9600000);
    expect(estimateDownloadBytes([fourMin], UpgradeQuality.off), 4800000);
  });

  test('songs add up; an unknown length counts as 3.5 minutes', () {
    expect(estimateDownloadBytes([60000, 0], UpgradeQuality.mp3),
        estimateDownloadBytes([60000 + 210000], UpgradeQuality.mp3));
    expect(estimateDownloadBytes([], UpgradeQuality.flac), 0);
  });

  test('formatBytes', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(999), '999 B');
    expect(formatBytes(850000), '850 KB');
    expect(formatBytes(2500000), '2.5 MB');
    expect(formatBytes(27000000), '27.0 MB');
    expect(formatBytes(312000000), '312 MB');
    expect(formatBytes(1200000000), '1.2 GB');
  });
}
