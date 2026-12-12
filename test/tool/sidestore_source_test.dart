import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/release/sidestore_source.dart';

SourceVersion v(String version, {String date = '2026-12-20'}) => SourceVersion(
      version: version,
      build: '6',
      date: date,
      size: 41234567,
      downloadUrl:
          'https://github.com/martin-t-t/snyby/releases/download/v$version/SnyBy.ipa',
      notes: 'What is new in $version',
    );

void main() {
  test('the app: name, bundle id, developer, icon', () {
    final s = buildSource(v('0.5.0'));
    expect(s['name'], 'SnyBy');
    final app = (s['apps']! as List).single as Map<String, Object>;
    expect(app['bundleIdentifier'], 'io.github.snyby.snyby');
    expect(app['developerName'], 'SnyBy contributors');
    expect(app['iconURL'], iconUrl);
    final privacy = (app['appPermissions']! as Map)['privacy'] as Map;
    expect(privacy.keys,
        containsAll(['NSLocalNetworkUsageDescription', 'NSCameraUsageDescription']));
  });

  test('a version: number, date, size, ipa, notes, iOS 15', () {
    final app = (buildSource(v('0.5.0'))['apps']! as List).single as Map;
    final ver = (app['versions'] as List).single as Map;
    expect(ver, {
      'version': '0.5.0',
      'buildVersion': '6',
      'date': '2026-12-20',
      'localizedDescription': 'What is new in 0.5.0',
      'downloadURL':
          'https://github.com/martin-t-t/snyby/releases/download/v0.5.0/SnyBy.ipa',
      'size': 41234567,
      'minOSVersion': '15.0',
    });
  });

  test('newest first; earlier versions kept from the previous source', () {
    // Round trip through JSON, as the workflow reads it back from Pages.
    final first = jsonDecode(jsonEncode(buildSource(v('0.5.0'))))
        as Map<String, dynamic>;
    final second = jsonDecode(jsonEncode(
            buildSource(v('0.5.1', date: '2027-01-10'), previous: first)))
        as Map<String, dynamic>;
    final versions = ((second['apps'] as List).single as Map)['versions'] as List;
    expect(versions.map((x) => (x as Map)['version']), ['0.5.1', '0.5.0']);

    // The same version published again replaces itself.
    final again = buildSource(v('0.5.1', date: '2027-01-11'), previous: second);
    final vs = ((again['apps']! as List).single as Map)['versions'] as List;
    expect(vs.map((x) => (x as Map)['version']), ['0.5.1', '0.5.0']);
    expect((vs.first as Map)['date'], '2027-01-11');
  });

  test('versions sorted by number: a hotfix of an older line comes after',
      () {
    // 0.9.0 is out; 0.8.2, a hotfix of the 0.8 line, is published after it
    // (from a source whose versions came in any order).
    final previous = jsonDecode(jsonEncode(buildSource(v('0.9.0'))))
        as Map<String, dynamic>;
    final app = (previous['apps'] as List).single as Map<String, dynamic>;
    app['versions'] = [
      v('0.7.0').toJson(),
      ...(app['versions'] as List),
      v('0.8.1').toJson(),
      v('0.10.0-beta.1').toJson(),
    ];
    final s = buildSource(v('0.8.2'), previous: previous);
    final vs = ((s['apps']! as List).single as Map)['versions'] as List;
    expect(vs.map((x) => (x as Map)['version']),
        ['0.10.0-beta.1', '0.9.0', '0.8.2', '0.8.1', '0.7.0']);
  });

  test('version order: numbers, not text; a release before its pre-release',
      () {
    final vs = ['0.9.0', '0.10.0', '1.0.0-rc.1', '1.0.0', 'odd', '0.9.10']
      ..sort(compareVersionsNewestFirst);
    expect(vs, ['1.0.0', '1.0.0-rc.1', '0.10.0', '0.9.10', '0.9.0', 'odd']);
  });

  test('the command line writes apps.json', () async {
    final dir = await Directory.systemTemp.createTemp('src');
    addTearDown(() => dir.delete(recursive: true));
    File('${dir.path}/notes.md').writeAsStringSync('  Crossfade and EQ.  ');
    final r = await Process.run('dart', [
      'tool/release/sidestore_source.dart',
      '--version', '0.5.0', '--build', '6', '--date', '2026-12-20',
      '--size', '123', '--download-url', 'https://example.test/SnyBy.ipa',
      '--notes', '${dir.path}/notes.md',
      '--previous', '${dir.path}/missing.json',
      '--out', '${dir.path}/site/apps.json',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final json = jsonDecode(File('${dir.path}/site/apps.json').readAsStringSync())
        as Map<String, dynamic>;
    final ver = (((json['apps'] as List).single as Map)['versions'] as List).single
        as Map;
    expect(ver['localizedDescription'], 'Crossfade and EQ.');
    expect(ver['size'], 123);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
