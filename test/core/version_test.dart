import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/version.dart';

void main() {
  // Tests run from the repository root. The release workflow checks the tag
  // against pubspec.yaml; this keeps the app's version in step with both.
  test('appVersion is the version in pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version:\s*(\d+\.\d+\.\d+)', multiLine: true)
        .firstMatch(pubspec);
    expect(m, isNotNull, reason: 'pubspec.yaml has no version');
    expect(appVersion, m![1]);
  });
}
