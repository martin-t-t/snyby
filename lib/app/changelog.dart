/// SnyBy's `CHANGELOG.md`, bundled as an asset, read for "What's new".
library;

/// One version's entry.
class ChangelogEntry {
  const ChangelogEntry(this.version, this.date, this.items);

  /// "0.5.8".
  final String version;

  /// As written: "10 December 2026" (empty when missing).
  final String date;
  final List<String> items;
}

/// Reads `## 0.5.8 — 10 December 2026` headings and their `- ` bullets.
/// Anything before the first heading, and unknown lines, are skipped.
List<ChangelogEntry> parseChangelog(String text) {
  final out = <ChangelogEntry>[];
  String? version;
  var date = '';
  var items = <String>[];
  void flush() {
    if (version != null) out.add(ChangelogEntry(version, date, items));
  }

  final heading = RegExp(r'^##\s+v?(\d+\.\d+\.\d+)\s*(?:[—–-]\s*(.*))?$');
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trimRight();
    final h = heading.firstMatch(line);
    if (h != null) {
      flush();
      version = h.group(1);
      date = (h.group(2) ?? '').trim();
      items = <String>[];
    } else if (version != null && RegExp(r'^\s*[-*]\s+').hasMatch(line)) {
      items.add(line.replaceFirst(RegExp(r'^\s*[-*]\s+'), '').trim());
    } else if (version != null && line.startsWith('  ') && items.isNotEmpty) {
      // A bullet's continuation line.
      items[items.length - 1] = '${items.last} ${line.trim()}';
    }
  }
  flush();
  return out;
}

/// The Markdown section for [version] (heading excluded), for the GitHub
/// release text; null when the file has none.
String? changelogSection(String text, String version) {
  final entry = parseChangelog(text).where((e) => e.version == version);
  if (entry.isEmpty) return null;
  return entry.first.items.map((i) => '- $i').join('\n');
}
