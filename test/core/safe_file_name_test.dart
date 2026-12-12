import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/safe_file_name.dart';

void main() {
  test('Windows device names, any case, with or without extension', () {
    for (final n in [
      'CON', 'con', 'Prn', 'AUX', 'nul', 'NUL.txt', 'com1', 'COM9.flac',
      'lpt1', 'LPT9.tar.gz', 'con .txt', 'COM¹',
    ]) {
      expect(isWindowsDeviceName(n), isTrue, reason: n);
    }
    for (final n in ['Console', 'com0', 'com10', 'lpt', 'nullable.txt', 'a.con']) {
      expect(isWindowsDeviceName(n), isFalse, reason: n);
    }
  });

  test('a device name gets _ after its stem, the extension is kept', () {
    expect(avoidWindowsDeviceName('CON'), 'CON_');
    expect(avoidWindowsDeviceName('nul.flac'), 'nul_.flac');
    expect(avoidWindowsDeviceName('aux.tar.gz'), 'aux_.tar.gz');
    expect(avoidWindowsDeviceName('Song.flac'), 'Song.flac');
    for (final n in ['CON', 'nul.flac', 'com1.mp3']) {
      expect(isWindowsDeviceName(avoidWindowsDeviceName(n)), isFalse);
    }
  });

  test('trailing dots and spaces', () {
    expect(stripTrailingDotsAndSpaces('a. . '), 'a');
    expect(stripTrailingDotsAndSpaces('a.b'), 'a.b');
    expect(stripTrailingDotsAndSpaces('...'), '');
  });
}
