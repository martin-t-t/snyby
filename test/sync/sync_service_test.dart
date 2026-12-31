import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/credentials.dart';
import 'package:snyby/sync/discovery.dart';
import 'package:snyby/sync/merger.dart';
import 'package:snyby/sync/pairing.dart';
import 'package:snyby/sync/peer_client.dart';
import 'package:snyby/sync/sync_service.dart';

import 'fake_discovery.dart';

/// Wraps the real client to count and time calls. With
/// [Device.asOldVersion], it talks like a device on 0.7.9 or older: no
/// `?domain=`, so the other side sends every row.
class CountingLink implements PeerLink {
  CountingLink(this.inner, this.device);
  final PeerLink inner;
  final Device device;

  @override
  Future<ChangePage> fetchChanges(int after,
      {SyncDomain? domain, int? nowMillis}) async {
    device.fetches++;
    device.active++;
    device.peakActive =
        device.active > device.peakActive ? device.active : device.peakActive;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (device.asOldVersion) {
        final page = await inner.fetchChanges(after, nowMillis: nowMillis);
        // What an old server answers: every row, no domain in the page.
        return ChangePage(
            changes: page.changes,
            nextAfter: page.nextAfter,
            more: page.more,
            rejected: page.rejected);
      }
      // A device on 0.9 refuses a sync it has never heard of.
      if (domain == SyncDomain.tv && device.tvUnknownThere) {
        throw DomainUnknownException(domain!);
      }
      return await inner.fetchChanges(after,
          domain: domain, nowMillis: nowMillis);
    } finally {
      device.active--;
    }
  }

  @override
  Future<void> downloadFile(String hash, File dest, {int? maxBytes}) =>
      inner.downloadFile(hash, dest, maxBytes: maxBytes);

  @override
  Future<void> downloadEpisode(int mediaId, int episode, File dest,
          {CopyProgress? onProgress}) =>
      inner.downloadEpisode(mediaId, episode, dest, onProgress: onProgress);

  @override
  Future<bool> hasFile(String hash) => inner.hasFile(hash);

  @override
  Future<void> nudge({SyncDomain? domain}) {
    device.nudged.add(domain);
    return inner.nudge(domain: domain);
  }

  @override
  void close() => inner.close();
}

class Device {
  Device(this.id, this.creds, String root,
      {this.offsetMillis = 0, Duration? periodic}) {
    int now() => _clockNow();
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: now);
    final store = ContentStore(p.join(root, id));
    final library = LibraryService(db: db, repo: repo, store: store);
    sync = SyncService(
      db: db,
      repo: repo,
      clock: clock,
      credentials: creds,
      store: store,
      discovery: discovery,
      resolvePath: library.resolvePath,
      serverAddress: InternetAddress.loopbackIPv4,
      periodic: periodic,
      debounce: const Duration(milliseconds: 50),
      nowMillis: now,
      linkFactory: (host, port, fp) => CountingLink(
          PeerClient(
              credentials: creds, host: host, port: port, peerFingerprint: fp),
          this),
    );
  }

  final String id;
  final DeviceCredentials creds;

  /// This device's clock error; a test can fix it.
  int offsetMillis;
  int _clockNow() => DateTime.now().millisecondsSinceEpoch + offsetMillis;
  final discovery = FakeDiscovery();
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final SyncService sync;
  int fetches = 0, active = 0, peakActive = 0;

  /// Pulls the way a device on 0.7.9 or older does (see [CountingLink]).
  bool asOldVersion = false;

  /// The other devices are on 0.9: no TV & Movies sync.
  bool tvUnknownThere = false;

  /// Every nudge this device sent.
  final nudged = <SyncDomain?>[];

  /// The other device's status in this device's Music sync, or [domain]'s.
  PeerStatus? statusOf(Device other,
          [SyncDomain domain = SyncDomain.music]) =>
      sync.statusesOf(domain)[other.id];

  Future<void> dispose() async {
    await sync.stop();
    await db.close();
  }
}

/// Pairs [a] and [b] as the pairing flow would, each knowing the other's
/// address.
Future<void> pair(Device a, Device b) async {
  await a.sync.addPairedDevice(PairedDevice(
      deviceId: b.id, name: b.id, certPem: b.creds.certPem, host: '', port: 0));
  await b.sync.addPairedDevice(PairedDevice(
      deviceId: a.id,
      name: a.id,
      certPem: a.creds.certPem,
      host: '127.0.0.1',
      port: a.sync.server.port!));
  await a.sync.peers.markSeen(b.id, '127.0.0.1:${b.sync.server.port}');
  // Let the syncs that pairing starts finish, then count from zero.
  await a.sync.settled;
  await b.sync.settled;
  for (final d in [a, b]) {
    d.fetches = d.peakActive = 0;
  }
}

Future<void> eventually(Future<bool> Function() check,
    {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!await check()) {
    if (DateTime.now().isAfter(end)) fail('condition not met in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

void main() {
  late DeviceCredentials credsA;
  late DeviceCredentials credsB;
  late DeviceCredentials credsX;
  setUpAll(() {
    credsA = DeviceCredentials.generate('dev-a');
    credsB = DeviceCredentials.generate('dev-b');
    credsX = DeviceCredentials.generate('dev-x');
  });

  late Directory tmp;
  late List<Device> devices;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_svc_');
    devices = [];
  });
  tearDown(() async {
    for (final d in devices) {
      await d.dispose();
    }
    await tmp.delete(recursive: true);
  });

  Device device(String id, DeviceCredentials c,
      {int offsetMillis = 0, Duration? periodic}) {
    final d = Device(id, c, tmp.path,
        offsetMillis: offsetMillis, periodic: periodic);
    devices.add(d);
    return d;
  }

  Future<int> playlists(Device d) async =>
      (await (d.db.select(d.db.playlists)..where((p) => p.deleted.equals(false)))
              .get())
          .length;

  test('a sighting of a paired device triggers a sync', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.repo.createPlaylist('Mix');
    await a.sync.start();
    await b.sync.start();
    await eventually(() async => await playlists(b) == 1);
    b.discovery.see(PeerSighting(
        deviceId: 'dev-a',
        name: 'A',
        host: '127.0.0.1',
        port: a.sync.server.port!));
    await eventually(
        () async => b.statusOf(a)?.state == PeerState.upToDate);
    final log = await b.db.select(b.db.syncLog).get();
    expect(log.map((l) => l.kind), contains(SyncLogKind.received));
    // Sightings of unknown devices are ignored.
    b.discovery.see(const PeerSighting(
        deviceId: 'dev-unknown', name: 'X', host: '127.0.0.1', port: 1));
  });

  test('a spoofed sighting does not replace the address of a paired device',
      () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    final good = '127.0.0.1:${a.sync.server.port}';
    expect((await b.sync.peers.peer('dev-a'))!.lastHost, good);
    // Another machine on the network advertises dev-a, with its own
    // certificate.
    final spoof = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4, 0, credsX.securityContext());
    addTearDown(() => spoof.close(force: true));
    spoof.listen((r) async {
      r.response.statusCode = HttpStatus.noContent;
      await r.response.close();
    });
    await b.sync.start();
    await eventually(() async => b.statusOf(a)?.state == PeerState.upToDate);
    await b.sync.settled;
    await a.repo.createPlaylist('Mix');
    b.discovery.see(PeerSighting(
        deviceId: 'dev-a', name: 'A', host: '127.0.0.1', port: spoof.port));
    // The advertised address did not answer as dev-a: the last good one is
    // kept, and the sync went there.
    await eventually(() async => await playlists(b) == 1);
    await b.sync.settled;
    expect((await b.sync.peers.peer('dev-a'))!.lastHost, good);
    expect(b.statusOf(a)!.state, PeerState.upToDate);
  });

  test('a sighting at a new address is kept once the device answers there',
      () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    // B only knows an old address of A.
    await b.sync.peers.markSeen('dev-a', '127.0.0.1:1');
    await b.sync.start();
    await eventually(() async => b.statusOf(a)?.state == PeerState.offline,
        timeout: const Duration(seconds: 30));
    await a.repo.createPlaylist('Mix');
    b.discovery.see(PeerSighting(
        deviceId: 'dev-a',
        name: 'A',
        host: '127.0.0.1',
        port: a.sync.server.port!));
    await eventually(() async => await playlists(b) == 1,
        timeout: const Duration(seconds: 30));
    expect((await b.sync.peers.peer('dev-a'))!.lastHost,
        '127.0.0.1:${a.sync.server.port}');
  });

  test('a device trusted with another certificate than the one pinned is '
      'not synced with until paired again in person', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    // On B, dev-a was unpaired, then trusted again with another
    // certificate: B's pairing still pins the old one.
    await b.repo.revokeDevice('dev-a');
    await b.repo.trustDevice(
        deviceId: 'dev-a', certFingerprint: credsX.fingerprint, name: 'A');
    await b.sync.syncPeer('dev-a');
    expect(b.fetches, 0);
    expect(b.statusOf(a)!.state, PeerState.paused);
    expect(b.statusOf(a)!.reason, PauseReason.revoked);

    // Paired again in person, with the certificate it really has.
    await b.sync.addPairedDevice(PairedDevice(
        deviceId: 'dev-a',
        name: 'dev-a',
        certPem: credsA.certPem,
        host: '',
        port: 0));
    await b.sync.settled;
    expect(await b.repo.isTrusted('dev-a', credsA.fingerprint), isTrue);
    await b.sync.syncPeer('dev-a');
    expect(b.fetches, greaterThan(0));
    expect(b.statusOf(a)!.state, PeerState.upToDate);
  });

  test('pairing again in person with a new certificate replaces the old '
      'one everywhere', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    // dev-a got a new identity; B pairs with it again without unpairing.
    await b.sync.addPairedDevice(PairedDevice(
        deviceId: 'dev-a',
        name: 'dev-a',
        certPem: credsX.certPem,
        host: '',
        port: 0));
    await b.sync.settled;
    expect(await b.repo.isTrusted('dev-a', credsX.fingerprint), isTrue);
    expect(await b.repo.isTrusted('dev-a', credsA.fingerprint), isFalse);
    final peer = (await b.sync.peers.peer('dev-a'))!;
    expect(peer.certFingerprint, credsX.fingerprint);
    expect(peer.pausedReason, isNull);
    // The old certificate was revoked for the group, then the new one
    // trusted after it.
    final entities = [
      for (final c in await b.db.select(b.db.changes).get())
        if (c.entityId == 'dev-a') c.entity,
    ];
    expect(entities,
        unorderedEquals(['trusted_devices', 'revoked_devices']));
  });

  test("the server and pairing windows know this device's addresses "
      '(same-/64 IPv6 rule)', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.sync.start();
    Set<String> names(List<InternetAddress> l) =>
        {for (final x in l) x.address};
    final expected = names(await SyncService.interfaceAddresses());
    expect(names(a.sync.server.localAddresses), expected);
    final host = a.sync.pairingHost();
    expect(names(host.localAddresses()), expected);
  });

  test('both sides of a pairing show the same confirmation code', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    const token = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    PairedDevice seen(Device d) => PairedDevice(
        deviceId: d.id,
        name: d.id,
        certPem: d.creds.certPem,
        host: '',
        port: 0,
        token: token);
    expect(a.sync.confirmationCodeWith(seen(b)),
        b.sync.confirmationCodeWith(seen(a)));
  });

  test('a pairing left unconfirmed waits on the Sync page', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    final offered = PairedDevice(
        deviceId: b.id, name: b.id, certPem: b.creds.certPem,
        host: '127.0.0.1', port: 0);
    a.sync.offerPairing(offered);
    expect(a.sync.pendingPairing?.deviceId, b.id);
    expect(await a.sync.peers.peer(b.id), isNull);
    await a.sync.confirmPendingPairing();
    expect(a.sync.pendingPairing, isNull);
    expect(await a.sync.peers.peer(b.id), isNotNull);
  });

  test('a local change reaches the other device through a nudge', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.sync.start();
    await b.sync.start();
    await eventually(() async =>
        b.statusOf(a)?.state == PeerState.upToDate &&
        a.statusOf(b)?.state == PeerState.upToDate);
    await a.repo.createPlaylist('New on A');
    await eventually(() async => await playlists(b) == 1);
    await b.repo.createPlaylist('New on B');
    await eventually(() async => await playlists(a) == 2);
  });

  test('at most one sync per device at a time', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.sync.server.reloadTrust();
    await Future.wait([
      for (var i = 0; i < 5; i++)
        b.sync.syncPeer('dev-a', domain: SyncDomain.music),
    ]);
    expect(b.peakActive, 1);
    expect(b.fetches, lessThanOrEqualTo(2)); // one run plus one re-run
  });

  test("a peer's nudges start at most one sync per gap", () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.sync.server.reloadTrust();
    await b.sync.server.reloadTrust();
    final fp = (await b.sync.peers.peer('dev-a'))!.certFingerprint;
    final link = PeerClient(
        credentials: credsB,
        host: '127.0.0.1',
        port: a.sync.server.port!,
        peerFingerprint: fp);
    addTearDown(link.close);
    // B nudges A again as soon as each nudge is answered, which would make
    // A pull (and log) once per nudge.
    for (var i = 0; i < 8; i++) {
      await link.nudge(domain: SyncDomain.music);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await a.sync.settled;
    final first = a.fetches;
    expect(first, inInclusiveRange(1, 3));
    // The nudges held back still bring one sync once the gap has passed.
    await Future<void>.delayed(kNudgeGap + const Duration(milliseconds: 500));
    await a.sync.settled;
    expect(a.fetches, inInclusiveRange(first + 1, first + 2));
  });

  test('a bulk deletion pauses the device until approved', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    final ids = [
      for (var i = 0; i < 60; i++) (await a.repo.createPlaylist('P$i')).id,
    ];
    await b.sync.syncPeer('dev-a');
    expect(await playlists(b), 60);
    for (final id in ids) {
      await a.repo.deletePlaylist(id);
    }
    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.state, PeerState.paused);
    expect(b.statusOf(a)!.reason, PauseReason.bulkDelete);
    expect(await playlists(b), 60);

    await b.sync.approveDeletes('dev-a');
    expect(b.statusOf(a)!.state, PeerState.upToDate);
    expect(await playlists(b), 0);
  });

  test('rejecting keeps the device paused', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    final ids = [
      for (var i = 0; i < 60; i++) (await a.repo.createPlaylist('P$i')).id,
    ];
    await b.sync.syncPeer('dev-a');
    for (final id in ids) {
      await a.repo.deletePlaylist(id);
    }
    await b.sync.syncPeer('dev-a');
    await b.sync.rejectDeletes('dev-a');
    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.reason, PauseReason.bulkDeleteRejected);
    expect(await playlists(b), 60);
  });

  test('changes from a device whose clock is a day ahead are refused',
      () async {
    final a = device('dev-a', credsA, offsetMillis: 25 * 3600 * 1000);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.repo.createPlaylist('From the future');
    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.state, PeerState.error);
    expect(b.statusOf(a)!.reason, 'clock');
    expect(await playlists(b), 0);
    final log = await b.db.select(b.db.syncLog).get();
    expect(log.last.kind, SyncLogKind.error);
  });

  test('changes refused while this clock is a day behind arrive once it is '
      'fixed', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB, offsetMillis: -25 * 3600 * 1000);
    await pair(a, b);
    await a.repo.createPlaylist('Made today');
    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.reason, 'clock');
    expect(await playlists(b), 0);

    b.offsetMillis = 0;
    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.state, PeerState.upToDate);
    expect(await playlists(b), 1);
  });

  test('an unreachable device is offline', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.sync.server.stop();
    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.state, PeerState.offline);
  });

  test('unpairing revokes the device and stops serving it', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    expect(b.sync.server.isListening, isTrue);
    await b.sync.unpair('dev-a');
    expect(b.statusOf(a)!.reason, PauseReason.revoked);
    expect(await b.repo.isRevoked('dev-a'), isTrue);
    expect(b.sync.server.isListening, isFalse);
    await b.sync.syncPeer('dev-a');
    expect(b.fetches, 0);
  });

  test('periodic sync runs while in the foreground only', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB,
        periodic: const Duration(milliseconds: 150));
    await pair(a, b);
    await a.sync.server.reloadTrust();
    await b.sync.start();
    await eventually(() async => b.fetches >= 3);
    b.sync.setForeground(false);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final paused = b.fetches;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(b.fetches, paused);
    b.sync.setForeground(true);
    await eventually(() async => b.fetches > paused);
  });

  test('a typed address is matched to the paired device it belongs to',
      () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    // B forgot where A is, but the user typed A's address.
    await b.db.customStatement(
        "UPDATE peers SET last_host = NULL WHERE device_id = 'dev-a'");
    await b.sync.manual.add('127.0.0.1:${a.sync.server.port}');
    await a.repo.createPlaylist('Mix');
    await b.sync.syncAll();
    expect(await playlists(b), 1);
    expect((await b.sync.peers.peer('dev-a'))!.lastHost,
        '127.0.0.1:${a.sync.server.port}');
  });
}
