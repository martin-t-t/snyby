import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/tag_reader.dart';
import 'package:snyby/ui/import_page.dart';

import 'test_services.dart';

/// An importer whose Inbox cannot be read.
class _BrokenImporter extends Importer {
  _BrokenImporter(AppServices s)
      : super(db: s.db, repo: s.repo, store: s.store, tags: MetadataTagReader());

  @override
  Future<List<ImportResult>> scanInbox(String inboxDir) async =>
      throw FileSystemException('Access denied', inboxDir);
}

void main() {
  testWidgets('an import that fails says why, and the buttons come back',
      (tester) async {
    // On CI (not Windows) the page offers the iPhone's sources.
    if (Platform.isWindows) return;
    final (base, _) = (await tester.runAsync(buildTestServices))!;
    final s = AppServices(
      paths: base.paths,
      db: base.db,
      identity: base.identity,
      repo: base.repo,
      store: base.store,
      importer: _BrokenImporter(base),
      library: base.library,
      player: base.player,
      log: base.log,
      tags: base.tags,
      credentials: base.credentials,
    );
    await tester.pumpWidget(
        scoped(s, const MaterialApp(home: ImportPage())));
    await tester.pump();

    await tester.tap(find.text('Scan inbox').last);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('The import stopped'), findsOneWidget);
    expect(find.textContaining('Access denied'), findsOneWidget);
    expect(find.text('Import stopped'), findsNothing); // no progress yet
    final button = tester.widget<OutlinedButton>(find.ancestor(
        of: find.text('Scan inbox').last,
        matching: find.byWidgetPredicate((w) => w is OutlinedButton)));
    expect(button.onPressed, isNotNull);
    await disposeTestServices(tester, s);
  });
}
