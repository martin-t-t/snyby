import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/ui/sync/sync_format.dart';

void main() {
  test('relative times', () {
    final now = DateTime(2026, 12, 8, 15);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    expect(relativeTime(ago(const Duration(seconds: 20)), now), 'just now');
    expect(relativeTime(ago(const Duration(minutes: 2)), now), '2 min ago');
    expect(relativeTime(ago(const Duration(hours: 3)), now), '3 h ago');
    expect(relativeTime(ago(const Duration(hours: 20)), now), 'yesterday');
    expect(relativeTime(DateTime(2026, 12, 2, 9).millisecondsSinceEpoch, now),
        'Dec 2');
  });

  test('byte sizes', () {
    expect(formatBytes(0), '0 bytes');
    expect(formatBytes(12345), '12 KB');
    expect(formatBytes(1500000), '1.5 MB');
    expect(formatBytes(18 * 1000 * 1000 * 1000), '18 GB');
  });

  test('progress text', () {
    expect(thousands(5000), '5,000');
    expect(thousands(1234567), '1,234,567');
    expect(thousands(12), '12');
    expect(progressText(1250, 5000), '1,250 of 5,000 files · 25% · 3,750 left');
    expect(progressText(0, 3), '0 of 3 files · 0% · 3 left');
  });
}
