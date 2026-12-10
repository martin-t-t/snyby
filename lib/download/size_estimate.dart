import 'upgrade.dart';

/// Typical bitrate (kbit/s) of what a download ends up as.
///
/// FLAC varies a lot with the music (about 600–1100 for CD quality): 900 is
/// a fair middle. Without upgrades the YouTube file is about 130–160.
int typicalKbps(UpgradeQuality quality) => switch (quality) {
      UpgradeQuality.flac => 900,
      UpgradeQuality.mp3 => 320,
      UpgradeQuality.off => 160,
    };

/// About how many bytes songs of [durationsMs] take once downloaded in
/// [quality]. Songs of unknown length (0) count as 3.5 minutes.
int estimateDownloadBytes(Iterable<int> durationsMs, UpgradeQuality quality) {
  const unknownMs = 210000;
  var ms = 0;
  for (final d in durationsMs) {
    ms += d > 0 ? d : unknownMs;
  }
  return (ms / 1000 * typicalKbps(quality) * 1000 / 8).round();
}
