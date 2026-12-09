import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/app/updates.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/update/update_banner.dart';

import '../app/updates_test.dart' show FakeGitHub, release;
import 'test_services.dart';

/// GitHub answering something the check does not expect at all.
class _Broken extends FakeGitHub {
  _Broken() : super(release('v0.5.1'));

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async =>
      throw StateError('odd');
}

void main() {
  Future<void> settle(WidgetTester tester, [int rounds = 4]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }
  }

  Future<AppServices> services(WidgetTester tester, FakeGitHub github,
      {Launcher? launch}) async {
    return (await tester.runAsync(() async {
      final (b, _) = await buildTestServices();
      final tmp = await Directory.systemTemp.createTemp('upd_ui');
      return AppServices(
        paths: b.paths, db: b.db, identity: b.identity, repo: b.repo,
        store: b.store, importer: b.importer, library: b.library,
        player: b.player, log: b.log, tags: b.tags,
        credentials: b.credentials,
        updates: UpdateService(
          repo: b.repo,
          fetcher: github,
          tempRoot: tmp,
          installed: true,
          current: '0.5.0',
          launch: launch ?? (_, _) async {},
          quit: () async {},
        ),
      );
    }))!;
  }

  testWidgets('"Check now" comes back after an unexpected error',
      (tester) async {
    final s = await services(tester, _Broken());
    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: Scaffold(body: UpdateSettingsRows()))));
    await settle(tester);

    await tester.tap(find.text('Check now'));
    await settle(tester);
    expect(find.text('Check now'), findsOneWidget);
    expect(find.text('Checking…'), findsNothing);
    expect(find.textContaining('failed'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await disposeTestServices(tester, s);
  });

  testWidgets('an installer that cannot start: the banner offers it again',
      (tester) async {
    final s = await services(tester, FakeGitHub(release('v0.5.1')),
        launch: (_, _) async =>
            throw const ProcessException('setup.exe', [], 'quarantined', 5));
    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: Scaffold(body: UpdateBanner()))));
    await settle(tester);
    // As the start-up check finds it.
    final u = await tester.runAsync(() => s.updates!.check());
    ProviderScope.containerOf(tester.element(find.byType(UpdateBanner)))
        .read(availableUpdateProvider.notifier)
        .found(u);
    await settle(tester);
    expect(find.text('SnyBy 0.5.1 is available'), findsOneWidget);

    await tester.tap(find.text('Install'));
    await settle(tester, 12);
    expect(find.text('Install'), findsOneWidget);
    expect(find.textContaining('was not installed'), findsOneWidget);
    expect(s.updates!.tempRoot.listSync(), isEmpty);
    expect(tester.takeException(), isNull);

    await disposeTestServices(tester, s);
  });
}
