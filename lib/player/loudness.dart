import 'dart:math' as math;

/// How loud a song is, measured once per file (EBU R128).
///
/// Kept with the song as text (`tracks.loudness`) and synced: the PC
/// measures, every device plays with it. The file's hash comes with it, so
/// a song whose file was replaced is measured again.
class Loudness {
  const Loudness(this.lufs, this.peakDb, this.contentHash);

  /// The whole song's loudness, in LUFS (about -23 quiet, -7 very loud).
  final double lufs;

  /// Its highest peak, in dB (0: full scale).
  final double peakDb;
  final String contentHash;

  /// What songs are brought to, as streaming services do.
  static const target = -14.0;

  /// A quiet song is never raised above this peak: it would distort.
  static const maxPeak = -1.0;
  static const maxBoost = 6.0;
  static const maxCut = -20.0;

  /// Below this, a file is silence (or nearly): left as it is.
  static const silence = -50.0;

  /// What to add to the song when it plays, in dB.
  double get gainDb {
    if (lufs < silence) return 0;
    final want = target - lufs;
    if (want <= 0) return math.max(want, maxCut);
    return math.min(want, (maxPeak - peakDb).clamp(0, maxBoost)).toDouble();
  }

  String encode() =>
      '${lufs.toStringAsFixed(1)}|${peakDb.toStringAsFixed(1)}|$contentHash';

  /// Reads [encode]'s text, which may come from another device: null when
  /// it makes no sense, or is about another file than [contentHash].
  static Loudness? parse(String? raw, {required String contentHash}) {
    final parts = raw?.split('|');
    if (parts == null || parts.length != 3 || parts[2] != contentHash) {
      return null;
    }
    final lufs = double.tryParse(parts[0]);
    final peak = double.tryParse(parts[1]);
    if (lufs == null || peak == null || !_sane(lufs) || !_sane(peak)) {
      return null;
    }
    return Loudness(lufs, peak, contentHash);
  }

  static bool _sane(double db) => db.isFinite && db >= -100 && db <= 40;
}

/// mpv's `volume` for the user's [volume] (0 to 1), a linear [preamp] and a
/// [gainDb]. mpv cubes its volume (50 is -18 dB, not -6), so the exact
/// amounts go through a cube root; the user's slider keeps mpv's curve. Up
/// to 130, mpv's own limit.
double mpvVolume(double volume, {double preamp = 1, double gainDb = 0}) {
  final factor = preamp * math.pow(10, gainDb / 20);
  return (volume * 100 * math.pow(factor, 1 / 3)).clamp(0, 130).toDouble();
}
