/// "850 KB", "2.5 MB", "1.2 GB": decimal units, as Windows Explorer and
/// iOS Settings show sizes.
String formatBytes(int bytes) {
  const units = ['KB', 'MB', 'GB', 'TB'];
  if (bytes < 1000) return '$bytes B';
  var v = bytes / 1000;
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  final digits = v >= 100 || i == 0 ? 0 : 1;
  return '${v.toStringAsFixed(digits)} ${units[i]}';
}
