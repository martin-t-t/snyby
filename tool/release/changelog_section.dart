// Prints the CHANGELOG.md section of a version, for the GitHub release text.
// Fails when the file has no section for it.
//   dart tool/release/changelog_section.dart 0.6.0 > notes.md
import 'dart:io';

import 'package:snyby/app/changelog.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: changelog_section.dart <version>');
    exit(64);
  }
  final section =
      changelogSection(File('CHANGELOG.md').readAsStringSync(), args.single);
  if (section == null) {
    stderr.writeln('CHANGELOG.md has no section for ${args.single}.');
    exit(1);
  }
  stdout.writeln(section);
}
