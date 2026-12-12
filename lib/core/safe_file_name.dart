/// File names that are safe to create on Windows (and everywhere else).
library;

/// Device names Windows keeps for itself, whatever the case and whatever
/// extension follows (`nul.txt` is NUL too).
const _windowsDevices = {
  'con', 'prn', 'aux', 'nul',
  'com1', 'com2', 'com3', 'com4', 'com5', 'com6', 'com7', 'com8', 'com9',
  'lpt1', 'lpt2', 'lpt3', 'lpt4', 'lpt5', 'lpt6', 'lpt7', 'lpt8', 'lpt9',
  'com¹', 'com²', 'com³', 'lpt¹', 'lpt²', 'lpt³',
};

/// Whether [name] is a Windows device name (CON, PRN, AUX, NUL, COM1-9,
/// LPT1-9), with or without an extension, in any case.
bool isWindowsDeviceName(String name) {
  final stem = name.split('.').first.trim().toLowerCase();
  return _windowsDevices.contains(stem);
}

/// [name] with `_` after its stem when it is a Windows device name
/// (`CON` → `CON_`, `nul.flac` → `nul_.flac`), so the extension is kept.
String avoidWindowsDeviceName(String name) {
  if (!isWindowsDeviceName(name)) return name;
  final dot = name.indexOf('.');
  return dot < 0
      ? '${name}_'
      : '${name.substring(0, dot).trimRight()}_${name.substring(dot)}';
}

final _trailingDotsSpaces = RegExp(r'[. ]+$');

/// [s] without the dots and spaces at its end, which Windows drops.
String stripTrailingDotsAndSpaces(String s) =>
    s.replaceFirst(_trailingDotsSpaces, '');

/// A peer-chosen file name made safe to create in a job folder: control
/// characters and path or Windows-reserved characters are dropped (so
/// `C:x.flac` or `x.flac:stream` cannot leave the folder or write an NTFS
/// alternate stream), trailing dots and spaces go, a Windows device name
/// gets `_`, and an empty, `.` or `..` name (a remote path ending with a
/// separator) becomes [fallback], so the file always lands inside the
/// folder.
String safeLocalName(String name, {String fallback = 'download'}) {
  var s = name.replaceAll(RegExp(r'[\x00-\x1f\x7f<>:"/\\|?*]'), '');
  s = stripTrailingDotsAndSpaces(s.trim());
  if (s.length > 200) {
    s = stripTrailingDotsAndSpaces(s.substring(s.length - 200).trim());
  }
  if (s.isEmpty || s == '.' || s == '..') return fallback;
  return avoidWindowsDeviceName(s);
}
