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
import 'package:snyby/sync/pairing.dart';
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
  /// Music sync statuses.
  Map<String, PeerStatus> statuses = {};
  Map<String, PeerStatus> animeStatuses = {};
  @override
  Map<String, PeerStatus> statusesOf(SyncDomain domain) =>
      domain == SyncDomain.music ? statuses : animeStatuses;
  final _controller = StreamController<SyncDomain>.broadcast();
  @override
  Stream<SyncDomain> get statusStream => _controller.stream;

  final enabledSyncs = {...SyncDomain.values};
  final synced = <SyncDomain?>[];
  @override
  bool isEnabled(SyncDomain domain) => enabledSyncs.contains(domain);
  @override
  Future<bool> enabled(SyncDomain domain) async => isEnabled(domain);
  @override
  Future<void> setEnabled(SyncDomain domain, bool on) async {
    if (on) {
      enabledSyncs.add(domain);
    } else {
      enabledSyncs.remove(domain);
    }
  }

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
  Future<void> syncAll({SyncDomain? domain}) async => synced.add(domain);
  @override
  Future<void> syncPeer(String deviceId, {SyncDomain? domain}) async {}

  PairedDevice? pending;
  final confirmed = <String>[];
  final _pendingC = StreamController<PairedDevice?>.broadcast();
  @override
  PairedDevice? get pendingPairing => pending;
  @override
  Stream<PairedDevice?> get pendingPairingStream => _pendingC.stream;
  @override
  void offerPairing(PairedDevice? device) {
    pending = device;
    _pendingC.add(device);
  }

  @override
  Future<void> confirmPendingPairing() async {
    confirmed.add(pending!.deviceId);
    offerPairing(null);
  }

  @override
  String confirmationCodeWith(PairedDevice device) => '123456';

  Future<void> close() async {
    await _controller.close();
    await _pendingC.close();
  }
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
  testWidgets('a pairing left unconfirmed is offered on the Sync page',
      (tester) async {
    final (s, sync) = await _setUp(tester, (sync) async {
      sync.pending = PairedDevice(
          deviceId: 'dev-i',
          name: 'iPhone',
          certPem: '',
          host: '192.168.1.30',
          port: 0);
    });
    await tester.pumpWidget(scoped(s, const MaterialApp(home: SyncPage())));
    await _settle(tester);

    expect(find.text('iPhone wants to pair'), findsOneWidget);
    expect(find.text('123 456'), findsOneWidget);
    await tester.tap(find.text('The codes match'));
    await _settle(tester);
    expect(sync.confirmed, ['dev-i']);
    expect(find.text('iPhone wants to pair'), findsNothing);
    await _tearDown(tester, s, sync);
  });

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
    // Never reached: the hint points to the other side of the pairing.
    expect(
        find.text("Not reached yet · if iPhone doesn't list this device, "
            'confirm the pairing on iPhone (Sync page)'),
        findsOneWidget);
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

  testWidgets('Music and Anime each have their own sync page', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final (s, sync) = await _setUp(tester, (sync) async {
      await _addPeer(sync, 'dev-b', 'Laptop');
      sync.statuses = {'dev-b': PeerStatus(PeerState.upToDate, at: now)};
      sync.animeStatuses = {
        'dev-b': const PeerStatus(PeerState.paused, reason: kOffThere),
      };
    });

    await tester.pumpWidget(scoped(s, const MaterialApp(home: SyncPage())));
    await _settle(tester);
    expect(find.text('Music sync'), findsOneWidget);
    expect(find.text('Up to date · synced just now'), findsOneWidget);
    expect(find.text('Keep a full copy of all music'), findsOneWidget);
    await tester.tap(find.text('Sync now'));
    await _frames(tester);
    expect(sync.synced, [SyncDomain.music]);

    await tester.pumpWidget(scoped(
        s, const MaterialApp(home: SyncPage(domain: SyncDomain.anime))));
    await _settle(tester);
    expect(find.text('Anime sync'), findsOneWidget);
    expect(find.text('Anime sync is off on Laptop'), findsOneWidget);
    expect(find.text('Keep a full copy of all music'), findsNothing);
    // Pairing is shared.
    expect(find.text('Pair a new device'), findsOneWidget);

    // Turning Anime sync off here leaves Music's on.
    await tester.tap(find.byType(Switch).first);
    await _settle(tester);
    expect(sync.enabledSyncs, {SyncDomain.music, SyncDomain.tv});

    await _tearDown(tester, s, sync);
  });

  for (final (button, approve) in [('Apply', true), ('Keep them', false)]) {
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

      expect(find.text('Laptop deleted or replaced 73 items'), findsOneWidget);
      await tester.tap(find.text(button));
      await _frames(tester);
      expect(sync.approved, approve ? ['dev-b'] : isEmpty);
      expect(sync.rejected, approve ? isEmpty : ['dev-b']);
      expect(find.text('Laptop deleted or replaced 73 items'), findsNothing);

      await _tearDown(tester, s, sync);
    });
  }
}
