// Builds the SideStore / AltStore source (`apps.json`) for a release (M4
// Task 11). Run by release.yml:
//
//   dart run tool/release/sidestore_source.dart \
//     --version 0.5.0 --build 6 --date 2026-12-20 --size 41234567 \
//     --download-url https://github.com/.../SnyBy.ipa \
//     --notes notes.md --previous old-apps.json --out apps.json
import 'dart:convert';
import 'dart:io';

const sourceUrl =
    'https://github.com/martin-t-t/snyby/releases/latest/download/apps.json';
const iconUrl = 'https://raw.githubusercontent.com/martin-t-t/snyby/main/'
    'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png';
const website = 'https://github.com/martin-t-t/snyby';
const bundleId = 'io.github.snyby.snyby';

/// One release of SnyBy in the source.
class SourceVersion {
  const SourceVersion({
    required this.version,
    required this.build,
    required this.date,
    required this.size,
    required this.downloadUrl,
    required this.notes,
  });

  final String version;
  final String build;

  /// `YYYY-MM-DD`.
  final String date;
  final int size;
  final String downloadUrl;
  final String notes;

  Map<String, Object> toJson() => {
        'version': version,
        'buildVersion': build,
        'date': date,
        'localizedDescription': notes,
        'downloadURL': downloadUrl,
        'size': size,
        'minOSVersion': '15.0',
      };
}

/// Orders version numbers (`1.2.3`, maybe `-pre` / `+build`) newest
/// first: by their numbers, a release before its pre-releases; what is not
/// a version comes last.
int compareVersionsNewestFirst(String a, String b) {
  List<int>? parts(String v) {
    final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)').firstMatch(v.trim());
    if (m == null) return null;
    return [for (var i = 1; i <= 3; i++) int.parse(m.group(i)!)];
  }

  final pa = parts(a), pb = parts(b);
  if (pa == null || pb == null) {
    if (pa != null) return -1;
    if (pb != null) return 1;
    return a.compareTo(b);
  }
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pb[i].compareTo(pa[i]);
  }
  final preA = a.contains('-'), preB = b.contains('-');
  if (preA != preB) return preA ? 1 : -1;
  return b.compareTo(a);
}

/// The whole source: every version newest first (by version number, so
/// a hotfix of an older line does not come before a newer release), the
/// new [latest] with the earlier versions of [previous] (another version
/// of the same number is replaced).
Map<String, Object> buildSource(SourceVersion latest,
    {Map<String, dynamic>? previous}) {
  final earlier = <Map<String, dynamic>>[];
  final apps = previous?['apps'] as List<dynamic>? ?? const [];
  for (final a in apps.cast<Map<String, dynamic>>()) {
    if (a['bundleIdentifier'] != bundleId) continue;
    for (final v in (a['versions'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>()) {
      if (v['version'] != latest.version) earlier.add(v);
    }
  }
  return {
    'name': 'SnyBy',
    'identifier': 'io.github.snyby.source',
    'subtitle': 'Your music, synced between your devices.',
    'description': 'The SnyBy app, built from '
        'https://github.com/martin-t-t/snyby on each release.',
    'iconURL': iconUrl,
    'website': website,
    'tintColor': '#7C5CFF',
    'apps': [
      {
        'name': 'SnyBy',
        'bundleIdentifier': bundleId,
        'developerName': 'SnyBy contributors',
        'subtitle': 'Your music, synced between your devices.',
        'localizedDescription':
            'A music player for your own files. Your library, playlists and '
                'play counts sync directly between your PC and iPhone over '
                'Wi-Fi, with no account and no server.',
        'iconURL': iconUrl,
        'tintColor': '#7C5CFF',
        'category': 'entertainment',
        'screenshots': <Object>[],
        'versions': [latest.toJson(), ...earlier]..sort((a, b) =>
            compareVersionsNewestFirst(
                '${a['version']}', '${b['version']}')),
        'appPermissions': {
          'entitlements': <Object>[],
          'privacy': {
            'NSLocalNetworkUsageDescription':
                'SnyBy finds your other devices on this Wi-Fi to sync your music.',
            'NSCameraUsageDescription':
                'SnyBy scans the pairing code shown on your other device.',
          },
        },
      },
    ],
    'news': <Object>[],
  };
}

void main(List<String> args) {
  final o = <String, String>{};
  for (var i = 0; i + 1 < args.length; i += 2) {
    if (!args[i].startsWith('--')) {
      stderr.writeln('unexpected argument ${args[i]}');
      exit(64);
    }
    o[args[i].substring(2)] = args[i + 1];
  }
  for (final k in ['version', 'build', 'date', 'size', 'download-url', 'out']) {
    if (!o.containsKey(k)) {
      stderr.writeln('missing --$k');
      exit(64);
    }
  }
  Map<String, dynamic>? previous;
  final prev = o['previous'];
  if (prev != null && File(prev).existsSync()) {
    try {
      previous = jsonDecode(File(prev).readAsStringSync()) as Map<String, dynamic>;
    } on FormatException {
      stderr.writeln('previous source is not JSON: starting afresh');
    }
  }
  final notesFile = o['notes'];
  final notes = notesFile != null && File(notesFile).existsSync()
      ? File(notesFile).readAsStringSync().trim()
      : 'SnyBy ${o['version']}';
  final source = buildSource(
    SourceVersion(
      version: o['version']!,
      build: o['build']!,
      date: o['date']!,
      size: int.parse(o['size']!),
      downloadUrl: o['download-url']!,
      notes: notes.isEmpty ? 'SnyBy ${o['version']}' : notes,
    ),
    previous: previous,
  );
  File(o['out']!)
    ..createSync(recursive: true)
    ..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(source));
  stdout.writeln('Wrote ${o['out']} (${o['version']})');
}
