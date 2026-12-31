import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/player/even_volume.dart';
import 'package:snyby/ui/sound/even_volume_row.dart';

import 'test_services.dart';

void main() {
  testWidgets('the switch turns even volume off, and it is kept',
      (tester) async {
    final even = EvenVolume();
    final s = (await tester.runAsync(() async {
      final (b, _) = await buildTestServices();
      await even.load(b.repo);
      return AppServices(
        paths: b.paths,
        db: b.db,
        identity: b.identity,
        repo: b.repo,
        store: b.store,
        importer: b.importer,
        library: b.library,
        player: b.player,
        log: b.log,
        tags: b.tags,
        credentials: b.credentials,
        evenVolume: even,
      );
    }))!;
    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: Scaffold(body: EvenVolumeRow()))));
    expect(find.text('Even volume'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.tap(find.byType(Switch));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(await tester.runAsync(() => s.repo.pref(EvenVolume.prefKey)), '0');
    await disposeTestServices(tester, s);
  });
}
