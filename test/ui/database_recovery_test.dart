import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/ui/setup/database_recovery.dart';

void main() {
  final file = File('snyby.db');

  Future<void> pump(WidgetTester tester, DatabaseRecoveryPage page) =>
      tester.pumpWidget(MaterialApp(home: page));

  testWidgets('says why, and tries again', (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    var locked = true;
    AppDatabase? opened;
    await pump(
        tester,
        DatabaseRecoveryPage(
          file: file,
          error: 'file is not a database',
          onOpened: (d) => opened = d,
          open: (_) async {
            if (locked) throw StateError('database is locked');
            return db;
          },
          setAside: (_) async => fail('not put aside'),
        ));
    expect(find.text('SnyBy cannot open its library'), findsOneWidget);
    expect(find.text('file is not a database'), findsOneWidget);
    expect(find.textContaining('snyby.db.broken-'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(opened, isNull);
    expect(find.textContaining('database is locked'), findsOneWidget);

    locked = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(opened, same(db));
  });

  testWidgets('starts with a new database once the old one is aside',
      (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final steps = <String>[];
    var opens = 0;
    await pump(
        tester,
        DatabaseRecoveryPage(
          file: file,
          error: 'malformed',
          onOpened: (_) => opens++,
          open: (_) async {
            steps.add('open');
            return db;
          },
          setAside: (_) async {
            steps.add('aside');
            return 'snyby.db.broken-1';
          },
        ));
    // A double click starts it once.
    await tester.tap(find.text('Start with a new database'));
    await tester.tap(find.text('Start with a new database'));
    await tester.pump();
    expect(steps, ['aside', 'open']);
    expect(opens, 1);
  });
}
