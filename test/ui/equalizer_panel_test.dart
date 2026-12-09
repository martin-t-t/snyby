import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/player/equalizer.dart';
import 'package:snyby/ui/sound/equalizer_panel.dart';

import '../player/equalizer_test.dart' show FilterEngine;
import 'test_services.dart';

void main() {
  testWidgets('pick a preset, turn it off, from the panel', (tester) async {
    final engine = FilterEngine();
    final s = (await tester.runAsync(() async {
      final (b, _) = await buildTestServices();
      final eq = EqualizerService(b.repo, engine);
      await eq.load();
      return AppServices(
          paths: b.paths, db: b.db, identity: b.identity, repo: b.repo,
          store: b.store, importer: b.importer, library: b.library,
          player: b.player, log: b.log, tags: b.tags,
          credentials: b.credentials, eq: eq);
    }))!;
    Future<void> settle() async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
    }

    await tester.pumpWidget(scoped(
        s,
        const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: EqualizerPanel())))));
    await settle();
    expect(find.text('Flat'), findsOneWidget);
    expect(find.text('31'), findsOneWidget);
    expect(find.text('16k'), findsOneWidget);

    await tester.tap(find.text('Flat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Late night').last);
    await tester.pumpAndSettle();
    await settle();
    expect(find.text('Late night'), findsOneWidget);
    expect(engine.filters.last, contains('equalizer=f=31:t=o:w=1:g=-4'));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(Switch));
    await settle();
    expect(engine.filters.last, isNull);
    expect(find.textContaining('Your curve is kept'), findsOneWidget);

    await disposeTestServices(tester, s);
  });
}
