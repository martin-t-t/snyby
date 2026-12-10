import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/changelog.dart';
import 'package:snyby/core/version.dart';

void main() {
  const sample = '''
# What's new

Intro text.

## 0.5.8 — 10 December 2026
- First thing.
- Second thing,
  on two lines.

## 0.5.7
* Only one.
''';

  test('versions, dates and bullets are read', () {
    final e = parseChangelog(sample);
    expect(e.map((x) => x.version), ['0.5.8', '0.5.7']);
    expect(e.first.date, '10 December 2026');
    expect(e.first.items, ['First thing.', 'Second thing, on two lines.']);
    expect(e.last.date, '');
    expect(e.last.items, ['Only one.']);
  });

  test("a version's section is its bullets, for the release text", () {
    expect(changelogSection(sample, '0.5.7'), '- Only one.');
    expect(changelogSection(sample, '0.9.0'), isNull);
  });

  test('CHANGELOG.md has a section for this version, and pubspec agrees', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final v = RegExp(r'^version:\s*(\d+\.\d+\.\d+)', multiLine: true)
        .firstMatch(pubspec)!
        .group(1);
    expect(v, appVersion, reason: 'lib/core/version.dart and pubspec.yaml');
    final entries = parseChangelog(File('CHANGELOG.md').readAsStringSync());
    expect(entries.map((e) => e.version), contains(v),
        reason: 'Add a "## $v — <date>" section to CHANGELOG.md');
    expect(entries.first.version, v, reason: 'newest version first');
    for (final e in entries) {
      expect(e.items, isNotEmpty, reason: '${e.version} has no bullet');
    }
  });
}
