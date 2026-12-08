import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/services.dart';
import 'package:snyby/data/repo/peer_repository.dart';
import 'package:snyby/sync/clock_repair.dart';
import 'package:snyby/sync/discovery.dart';
import 'package:snyby/sync/merger.dart';
import 'package:snyby/sync/opt_out.dart';
import 'package:snyby/sync/sync_service.dart';
import 'package:snyby/ui/sync/sync_page.dart';
import 'package:snyby/ui/sync/sync_prompts.dart';

import 'test_services.dart';

/// Records the user actions; everything else comes from the real
/// repositories over the test database.
class FakeSync extends Fake implements SyncService {
  FakeSync(AppServices s)
      : peers = PeerRepository(s.db),
        optOut = OptOut(s.db, s.repo),
        manual = ManualPeers(s.repo);

  @override
  final PeerRepository peers;
  @override
  final OptOut optOut;
  @override
  final ManualPeers manual;
  @override
  Future<String?> ownAddress() async => null;
  @override
  Map<String, PeerStatus> statuses = {};
  final _controller = StreamController<Map<String, PeerStatus>>.broadcast();
  @override
  Stream<Map<String, PeerStatus>> get statusStream => _controller.stream;

  final unpaired = <String>[];
  final approved = <String>[];
  final rejected = <String>[];

  @override
  Future<ClockState> clockState() async =>
      const ClockState(futureRows: 0, canRepair: false);
  @override
  Future<void> unpair(String deviceId) async => unpaired.add(deviceId);
  @override
  Future<void> approveDeletes(String deviceId) async => approved.add(deviceId);
  @override
  Future<void> rejectDeletes(String deviceId) async => rejected.add(deviceId);
  @override
  Future<void> syncAll() async {}
  @override
  Future<void> syncPeer(String deviceId) async {}

  Future<void> close() => _controller.close();
}

Future<void> _addPeer(FakeSync sync, String id, String name) =>
    sync.peers.savePeer(
        deviceId: id,
        name: name,
        certDer: Uint8List.fromList([id.length]),
        certFingerprint: id.padRight(64, '0'));

Future<(AppServices, FakeSync)> _setUp(WidgetTester tester,
    Future<void> Function(FakeSync sync) seed) async {
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final (base, _) = await buildTestServices();
    final sync = FakeSync(base);
    await seed(sync);
    return (withSync(base, sync), sync);
  }))!;
}

/// Lets the database streams deliver, then the frames settle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
  await _frames(tester);
}

/// Runs pending animations (menus, dialogs) to the end.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tearDown(WidgetTester tester, AppServices s, FakeSync sync) async {
  await disposeTestServices(tester, s);
  await sync.close();
}

void main() {
  testWidgets('lists paired devices with their status', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final (s, sync) = await _setUp(tester, (sync) async {
      await _addPeer(sync, 'dev-b', 'Laptop');
      await _addPeer(sync, 'dev-c', 'iPhone');
      await _addPeer(sync, 'dev-r', 'Old phone');
      await sync.peers.pause('dev-r', PauseReason.revoked);
      sync.statuses = {
        'dev-b': PeerStatus(PeerState.upToDate, at: now),
        'dev-c': const PeerStatus(PeerState.offline),
      };
    });

    await tester.pumpWidget(scoped(s, const MaterialApp(home: SyncPage())));
    await _settle(tester);

    expect(find.text('Laptop'), findsOneWidget);
    expect(find.text('Up to date · synced just now'), findsOneWidget);
    expect(find.text('iPhone'), findsOneWidget);
    expect(find.text('Offline · not seen yet'), findsOneWidget);
    expect(find.text('Old phone'), findsNothing);
    expect(find.text('Pair a new device'), findsOneWidget);

    await _tearDown(tester, s, sync);
  });

  testWidgets('shows file progress while receiving music', (tester) async {
    final (s, sync) = await _setUp(tester, (sync) async {
      await _addPeer(sync, 'dev-b', 'Laptop');
      sync.statuses = {
        'dev-b': const PeerStatus(PeerState.syncing, done: 1250, total: 5000),
      };
    });
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SyncPage())));
    await _settle(tester);

    expect(find.text('Receiving music'), findsWidgets);
    // Once for the device, once for the page total.
    expect(find.text('1,250 of 5,000 files · 25% · 3,750 left'),
        findsNWidgets(2));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));

    await _tearDown(tester, s, sync);
  });

  testWidgets('Unpair asks for confirmation first', (tester) async {
    final (s, sync) = await _setUp(tester, (sync) async {
      await _addPeer(sync, 'dev-b', 'Laptop');
    });
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SyncPage())));
    await _settle(tester);

    Future<void> openUnpair() async {
      await tester.tap(find.byTooltip('Device options'));
      await _frames(tester);
      await tester.tap(find.text('Unpair'));
      await _frames(tester);
      expect(find.text('Unpair Laptop?'), findsOneWidget);
    }

    await openUnpair();
    await tester.tap(find.text('Cancel'));
    await _frames(tester);
    expect(sync.unpaired, isEmpty);

    await openUnpair();
    await tester.tap(find.widgetWithText(FilledButton, 'Unpair'));
    await _frames(tester);
    expect(sync.unpaired, ['dev-b']);

    await _tearDown(tester, s, sync);
  });

  for (final (button, approve) in [('Delete', true), ('Keep them', false)]) {
    testWidgets('bulk-delete prompt: $button', (tester) async {
      final (s, sync) = await _setUp(tester, (sync) async {
        await _addPeer(sync, 'dev-b', 'Laptop');
        await sync.peers
            .pause('dev-b', PauseReason.bulkDelete, pendingDeletes: 73);
        sync.statuses = {
          'dev-b': const PeerStatus(PeerState.paused,
              reason: PauseReason.bulkDelete),
        };
      });
      await tester.pumpWidget(scoped(
          s,
          const MaterialApp(
              home: Scaffold(body: SyncPrompts(child: Text('Library'))))));
      await _settle(tester);

      expect(find.text('Laptop deleted 73 items'), findsOneWidget);
      await tester.tap(find.text(button));
      await _frames(tester);
      expect(sync.approved, approve ? ['dev-b'] : isEmpty);
      expect(sync.rejected, approve ? isEmpty : ['dev-b']);
      expect(find.text('Laptop deleted 73 items'), findsNothing);

      await _tearDown(tester, s, sync);
    });
  }
}
