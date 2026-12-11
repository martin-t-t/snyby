import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import '../core/hlc.dart';
import '../data/db/database.dart';
import '../data/db/tables.dart';
import '../data/repo/library_repository.dart';
import '../data/repo/peer_repository.dart';
import '../library/content_store.dart';
import 'change_codec.dart';
import 'clock_repair.dart';
import 'credentials.dart';
import 'discovery.dart';
import 'file_sync.dart';
import 'ios_background.dart';
import 'merger.dart';
import 'opt_out.dart';
import 'pairing.dart';
import 'peer_client.dart';
import 'peer_server.dart';

final _log = Logger('sync');

/// The sync server's port when free, so an address typed on another device
/// (Sync › Add device by IP) keeps working across restarts.
const kSyncPort = 47321;

enum PeerState { idle, syncing, upToDate, offline, paused, error }

/// What the Sync page shows for one paired device.
class PeerStatus {
  const PeerStatus(this.state,
      {this.done = 0, this.total = 0, this.reason, this.at});

  final PeerState state;

  /// Files fetched so far / to fetch, while [PeerState.syncing].
  final int done;
  final int total;

  /// [PeerState.paused]: `bulk_delete`, `bulk_delete_rejected`, `revoked`;
  /// [PeerState.error]: `clock` or a message.
  final String? reason;

  /// When this status was reached (epoch ms).
  final int? at;

  @override
  String toString() => 'PeerStatus(${state.name}'
      '${total > 0 ? ' $done/$total' : ''}${reason != null ? ' $reason' : ''})';
}

/// Opens a connection to a paired device.
typedef PeerLinkFactory = PeerLink Function(
    String host, int port, String fingerprint);

/// Finds which paired device answers at a typed address.
typedef PeerIdentifier = Future<String?> Function(
    String host, int port, Set<String> fingerprints);

/// Runs sync (spec §4.4): serves this device's changes, pulls from paired
/// devices when they show up, when they nudge, when local data changes and
/// periodically, and keeps a status per device.
class SyncService {
  SyncService({
    required this.db,
    required this.repo,
    required this.clock,
    required this.credentials,
    required ContentStore store,
    required this.discovery,
    required Future<String?> Function(String hash) resolvePath,
    PeerLinkFactory? linkFactory,
    PeerIdentifier? identify,
    this.serverAddress,
    this.deviceName = 'SnyBy',
    int serverPort = kSyncPort,
    this.periodic = const Duration(seconds: 60),
    this.debounce = const Duration(seconds: 2),
    int Function()? nowMillis,
  })  : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch),
        peers = PeerRepository(db, nowMillis: nowMillis),
        manual = ManualPeers(repo),
        optOut = OptOut(db, repo),
        _store = store {
    clockRepair = ClockRepair(db, clock,
        deviceId: clock.deviceId, nowMillis: nowMillis);
    files = FileSync(db: db, store: store, optOut: optOut);
    _linkFactory = linkFactory ??
        ((host, port, fp) => PeerClient(
            credentials: credentials,
            host: host,
            port: port,
            peerFingerprint: fp));
    _identify = identify ??
        ((host, port, fps) => identifyPeer(
            credentials: credentials,
            host: host,
            port: port,
            fingerprints: fps));
    merger = Merger(db, clock,
        nowMillis: nowMillis, onRevoked: (_) => unawaited(_reloadServer()));
    server = PeerServer(
      db: db,
      credentials: credentials,
      resolvePath: resolvePath,
      address: serverAddress,
      preferredPort: serverPort,
      onNudge: (id) => unawaited(syncPeer(id)),
      resolveEpisode: _episodePath,
    );
  }

  /// This device's file of an episode, for a peer copying it (0.7.8).
  Future<String?> _episodePath(int mediaId, int episode) async {
    final row = await (db.select(db.animeEpisodes)
          ..where((e) =>
              e.deviceId.equals(clock.deviceId) &
              e.mediaId.equals(mediaId) &
              e.episode.equals(episode) &
              e.deleted.equals(false)))
        .getSingleOrNull();
    return row?.path;
  }

  /// Copies [deviceId]'s file of an episode into [dest] (resuming a
  /// partial copy). Throws when that device can't be reached.
  Future<void> copyEpisode(String deviceId, int mediaId, int episode,
      File dest, {CopyProgress? onProgress}) async {
    final peer = await peers.peer(deviceId);
    final hostPort = peer?.lastHost;
    if (peer == null || hostPort == null) {
      throw PeerException('that device has no known address');
    }
    final (host, port) = ManualPeers.split(hostPort);
    final link = _linkFactory(host, port, peer.certFingerprint);
    try {
      await link.downloadEpisode(mediaId, episode, dest,
          onProgress: onProgress);
    } finally {
      link.close();
    }
  }

  final AppDatabase db;
  final LibraryRepository repo;
  final HlcClock clock;
  final DeviceCredentials credentials;
  final Discovery discovery;
  final InternetAddress? serverAddress;

  /// This device's name, as other devices see it.
  final String deviceName;
  final PeerRepository peers;
  final ManualPeers manual;
  late final FileSync files;
  final OptOut optOut;
  final ContentStore _store;
  late final Merger merger;
  late final ClockRepair clockRepair;
  late final PeerServer server;

  /// Interval of the background pull while devices are reachable; null
  /// disables it.
  final Duration? periodic;

  /// Delay between a local change and telling peers about it.
  final Duration debounce;

  final int Function() _now;
  late final PeerLinkFactory _linkFactory;
  late final PeerIdentifier _identify;

  final _statuses = <String, PeerStatus>{};
  final _statusController =
      StreamController<Map<String, PeerStatus>>.broadcast();
  final _running = <String, Future<void>>{};
  final _again = <String>{};
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _periodicTimer;
  Timer? _debounceTimer;
  int _lastAnnouncedSeq = 0;
  bool _started = false;
  bool _foreground = true;

  /// Current status per paired device id.
  Map<String, PeerStatus> get statuses => Map.unmodifiable(_statuses);

  Stream<Map<String, PeerStatus>> get statusStream => _statusController.stream;

  /// Completes when no sync is running.
  Future<void> get settled async {
    while (_running.isNotEmpty) {
      await Future.wait(List.of(_running.values));
    }
  }

  // ------------------------------------------------------------ lifecycle

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _lastAnnouncedSeq = await _maxSeq();
    for (final p in await db.select(db.peers).get()) {
      _setStatus(p.deviceId,
          p.pausedReason != null
              ? PeerStatus(PeerState.paused, reason: p.pausedReason)
              : const PeerStatus(PeerState.idle));
    }
    await _reloadServer();
    _subs
      ..add(discovery.sightings.listen((s) => unawaited(_onSighting(s))))
      ..add(discovery.lost.listen((id) {
        if (_statuses.containsKey(id) && !_running.containsKey(id)) {
          _setStatus(id, const PeerStatus(PeerState.offline));
        }
      }))
      ..add(db
          .tableUpdates(TableUpdateQuery.onTable(db.changes))
          .listen((_) => _scheduleAnnounce()));
    await discovery.start();
    _startPeriodic();
    unawaited(syncAll());
  }

  Future<void> stop() async {
    _started = false;
    _periodicTimer?.cancel();
    _debounceTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await discovery.stop();
    await settled;
    await server.stop();
  }

  /// iOS: sync only runs while the app is in the foreground (plus the grace
  /// period [IosBackground] obtains for a sync already running).
  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground) {
      _startPeriodic();
      unawaited(discovery.start());
      unawaited(syncAll());
    } else {
      _periodicTimer?.cancel();
      unawaited(discovery.stop());
    }
  }

  void _startPeriodic() {
    _periodicTimer?.cancel();
    final every = periodic;
    if (every == null || !_foreground) return;
    _periodicTimer = Timer.periodic(every, (_) => unawaited(syncAll()));
  }

  Future<void> _reloadServer() async {
    await server.reloadTrust();
    final port = server.port;
    if (port != null) await discovery.advertise(port);
  }

  // ------------------------------------------------------------ triggers

  Future<void> _onSighting(PeerSighting s) async {
    final p = await peers.peer(s.deviceId);
    if (p == null) return;
    await peers.markSeen(s.deviceId, _hostPort(s.host, s.port));
    await syncPeer(s.deviceId);
  }

  void _scheduleAnnounce() {
    if (!_started) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () => unawaited(_announce()));
  }

  /// When this device's change log grew (local edit or merge), nudges every
  /// reachable peer so they pull from us, and pulls from them.
  Future<void> _announce() async {
    final seq = await _maxSeq();
    if (seq <= _lastAnnouncedSeq) return;
    _lastAnnouncedSeq = seq;
    for (final p in await _syncablePeers()) {
      final (host, port) = ManualPeers.split(p.lastHost!);
      final link = _linkFactory(host, port, p.certFingerprint);
      try {
        await link.nudge();
      } on Object catch (e) {
        _log.fine('nudge ${p.name} failed: $e');
      } finally {
        link.close();
      }
    }
  }

  Future<int> _maxSeq() async {
    final r = await db
        .customSelect('SELECT COALESCE(MAX(seq), 0) AS s FROM changes',
            readsFrom: {db.changes})
        .getSingle();
    return r.read<int>('s');
  }

  /// Pulls from every paired device with a known address, after checking the
  /// typed addresses.
  Future<void> syncAll() async {
    await _probeManual();
    await Future.wait([
      for (final p in await _syncablePeers()) syncPeer(p.deviceId),
    ]);
  }

  Future<List<Peer>> _syncablePeers() async => [
        for (final p in await db.select(db.peers).get())
          if (p.lastHost != null && p.pausedReason != PauseReason.revoked) p,
      ];

  Future<void> _probeManual() async {
    final addresses = await manual.list();
    if (addresses.isEmpty) return;
    final all = await db.select(db.peers).get();
    final byFp = {for (final p in all) p.certFingerprint: p};
    for (final a in addresses) {
      final (host, port) = ManualPeers.split(a);
      final fp = await _identify(host, port, byFp.keys.toSet());
      final p = fp == null ? null : byFp[fp];
      if (p != null) await peers.markSeen(p.deviceId, a);
    }
  }

  // ------------------------------------------------------------ one peer

  /// Pulls changes, then files, from [deviceId]. At most one sync per peer
  /// runs at a time; a request during a sync runs once more after it.
  Future<void> syncPeer(String deviceId) {
    final running = _running[deviceId];
    if (running != null) {
      _again.add(deviceId);
      return running;
    }
    final f = IosBackground.run(() => _syncLoop(deviceId));
    _running[deviceId] = f;
    return f.whenComplete(() => _running.remove(deviceId));
  }

  Future<void> _syncLoop(String deviceId) async {
    do {
      _again.remove(deviceId);
      await _syncOnce(deviceId);
    } while (_again.contains(deviceId) && _started);
  }

  Future<void> _syncOnce(String deviceId) async {
    final peer = await peers.peer(deviceId);
    if (peer == null) return;
    if (peer.pausedReason != null &&
        peer.pausedReason != PauseReason.bulkDeleteApproved) {
      _setStatus(deviceId,
          PeerStatus(PeerState.paused, reason: peer.pausedReason));
      return;
    }
    final hostPort = peer.lastHost;
    if (hostPort == null) {
      _setStatus(deviceId, const PeerStatus(PeerState.offline));
      return;
    }
    final (host, port) = ManualPeers.split(hostPort);
    final link = _linkFactory(host, port, peer.certFingerprint);
    _setStatus(deviceId, const PeerStatus(PeerState.syncing));
    var received = 0, futureRows = 0;
    try {
      var after = peer.lastSyncedSeqFromThem;
      while (true) {
        final page = await link.fetchChanges(after, nowMillis: _now());
        final future = [
          for (final r in page.rejected)
            if (r.reason == RejectReason.future) r
        ];
        futureRows += future.length;
        final r = await merger.apply(page.changes,
            fromPeer: deviceId, lastPage: !page.more);
        if (r.paused) {
          final p = await peers.peer(deviceId);
          _setStatus(deviceId,
              PeerStatus(PeerState.paused, reason: p?.pausedReason));
          return;
        }
        received += r.applied;
        // Changes dated in the future (one of the two clocks is wrong) are
        // fetched again next time: the position stops just before the
        // first of them, so none is lost once the clock is right.
        final firstFuture = future
            .map((r) => r.seq)
            .whereType<int>()
            .fold<int?>(null, (m, s) => m == null || s < m ? s : m);
        if (firstFuture != null) {
          if (firstFuture - 1 > after) {
            await peers.setLastSyncedSeq(deviceId, firstFuture - 1);
          }
          break;
        }
        after = page.nextAfter;
        await peers.setLastSyncedSeq(deviceId, after);
        if (!page.more) break;
      }
      final fr = await files.download(link.downloadFile,
          onProgress: (done, total) => _setStatus(deviceId,
              PeerStatus(PeerState.syncing, done: done, total: total)));
      final removed = await files.removeDeleted();
      await peers.markSeen(deviceId, hostPort);
      if (received > 0 || fr.downloaded > 0) {
        await peers.log(
            SyncLogKind.received,
            'From ${peer.name}: $received change(s)'
            '${fr.downloaded > 0 ? ', ${fr.downloaded} file(s)' : ''}'
            '${removed > 0 ? ', $removed file(s) removed' : ''}',
            peerId: deviceId);
      }
      if (fr.corrupt > 0) {
        await peers.log(SyncLogKind.error,
            '${fr.corrupt} file(s) from ${peer.name} were damaged in transfer',
            peerId: deviceId);
      }
      if (futureRows > 0) {
        await peers.log(SyncLogKind.error,
            '${peer.name}: $futureRows change(s) dated more than a day ahead '
            'of this device; check the date and time on both devices. They '
            'arrive once the clocks agree',
            peerId: deviceId);
        _setStatus(deviceId, const PeerStatus(PeerState.error, reason: 'clock'));
      } else if (fr.failed > 0) {
        _setStatus(deviceId, PeerStatus(PeerState.error,
            reason: '${fr.failed} file(s) not downloaded'));
      } else {
        _setStatus(deviceId, const PeerStatus(PeerState.upToDate));
      }
    } on SocketException catch (e) {
      _log.fine('${peer.name} unreachable: $e');
      _setStatus(deviceId, const PeerStatus(PeerState.offline));
    } on TimeoutException {
      _setStatus(deviceId, const PeerStatus(PeerState.offline));
    } on HandshakeException catch (e) {
      _log.warning('${peer.name}: TLS refused: $e');
      _setStatus(deviceId,
          const PeerStatus(PeerState.error, reason: 'certificate refused'));
    } on Object catch (e, st) {
      _log.warning('sync with ${peer.name} failed', e, st);
      await peers.log(SyncLogKind.error, 'Sync with ${peer.name} failed: $e',
          peerId: deviceId);
      _setStatus(deviceId, PeerStatus(PeerState.error, reason: '$e'));
    } finally {
      link.close();
    }
  }

  void _setStatus(String deviceId, PeerStatus s) {
    _statuses[deviceId] =
        PeerStatus(s.state, done: s.done, total: s.total, reason: s.reason, at: _now());
    _statusController.add(statuses);
  }

  static String _hostPort(String host, int port) =>
      host.contains(':') ? '[$host]:$port' : '$host:$port';

  // ------------------------------------------------------------ user actions

  Future<void> approveDeletes(String deviceId) async {
    await merger.approveDeletes(deviceId);
    await syncPeer(deviceId);
  }

  Future<void> rejectDeletes(String deviceId) async {
    await merger.rejectDeletes(deviceId);
    _setStatus(deviceId, const PeerStatus(PeerState.paused,
        reason: PauseReason.bulkDeleteRejected));
  }

  /// Records a finished pairing and syncs with the new device.
  Future<void> addPairedDevice(PairedDevice device) async {
    await savePairing(device, peers: peers, repo: repo, server: server);
    final port = server.port;
    if (port != null) await discovery.advertise(port);
    _setStatus(device.deviceId, const PeerStatus(PeerState.idle));
    unawaited(syncPeer(device.deviceId));
  }

  /// The host side of pairing (the device showing the code).
  PairingHost pairingHost() => PairingHost(
        credentials: credentials,
        deviceId: clock.deviceId,
        deviceName: deviceName,
        mainPort: () => server.port ?? 0,
        address: serverAddress,
      );

  /// The joining side: reaches the device in [payload]. The pairing is not
  /// recorded until the user checked the confirmation code and
  /// [addPairedDevice] is called.
  Future<PairedDevice> join(PairingPayload payload) => joinPairing(payload,
      credentials: credentials,
      deviceId: clock.deviceId,
      deviceName: deviceName,
      mainPort: server.port ?? 0);

  /// The 6-digit code both devices show for [device].
  String confirmationCodeWith(PairedDevice device) =>
      confirmationCode(credentials.fingerprint, device.fingerprint);

  /// This device's address on the local network, for the pairing code and
  /// "Add device by IP": the likeliest of [lanAddresses].
  static Future<String?> lanAddress() async =>
      (await lanAddresses()).firstOrNull;

  /// This device's IPv4 addresses, likeliest first (see [rankLanAddresses]).
  static Future<List<String>> lanAddresses() async => rankLanAddresses([
        for (final i in await NetworkInterface.list(
            type: InternetAddressType.IPv4, includeLoopback: false))
          for (final a in i.addresses) (i.name, a.address),
      ]);

  /// Ranks (interface name, IPv4) pairs: the Wi-Fi or Ethernet a phone can
  /// reach first. Virtual adapters (WSL, Hyper-V, VirtualBox, VMware) and
  /// VPNs (WireGuard, Tailscale, ZeroTier) come last, and self-assigned
  /// 169.254 addresses are left out. Among the rest, 192.168 before 10
  /// before 172.16–31, then the others.
  static List<String> rankLanAddresses(List<(String, String)> all) {
    final virtual = RegExp(
        r'vethernet|wsl|hyper-?v|virtualbox|vbox|vmware|vmnet|docker|'
        r'wintun|wireguard|tailscale|zerotier|openvpn|tap-|tun|utun|ipsec|'
        r'loopback|bluetooth|npcap|vpn',
        caseSensitive: false);
    int rank((String, String) e) {
      final (name, ip) = e;
      final a = InternetAddress.tryParse(ip);
      if (a == null || a.type != InternetAddressType.IPv4) return 99;
      final b = a.rawAddress;
      if (b[0] == 169 && b[1] == 254) return 99;
      final kind = b[0] == 192 && b[1] == 168
          ? 0
          : b[0] == 10
              ? 1
              : b[0] == 172 && b[1] >= 16 && b[1] < 32
                  ? 2
                  : 3;
      return (virtual.hasMatch(name) ? 10 : 0) + kind;
    }

    final ranked = [
      for (final e in all)
        if (rank(e) < 99) e
    ];
    // A stable sort: the system's order breaks ties.
    final order = [for (var i = 0; i < ranked.length; i++) i]
      ..sort((x, y) {
        final r = rank(ranked[x]).compareTo(rank(ranked[y]));
        return r != 0 ? r : x.compareTo(y);
      });
    return <String>{
      for (final i in order) ranked[i].$2,
    }.toList();
  }

  /// "Add device by IP": remembers [input] (`ip:port`) and tries it now.
  /// Returns false when it is not an address with a port.
  Future<bool> addManualPeer(String input) async {
    if (await manual.add(input) == null) return false;
    unawaited(syncAll());
    return true;
  }

  /// This device's `ip:port` for another device to type, or null when the
  /// sync server is not listening (nothing paired yet) or there is no
  /// network.
  Future<String?> ownAddress() async {
    final port = server.port;
    if (port == null) return null;
    final ip = await lanAddress();
    return ip == null ? null : '$ip:$port';
  }

  /// Whether this device stamped rows in the future (a wall clock that was
  /// once wrong) and whether they can be repaired now (decision D2).
  Future<ClockState> clockState() => clockRepair.check();

  /// "Repair sync clock": re-stamps this device's future rows. The change
  /// log grows, so peers are nudged as for any local edit. Throws
  /// [StateError] while the wall clock still looks wrong.
  Future<int> repairClock() async {
    final n = await clockRepair.repair();
    await peers.log(SyncLogKind.sent, 'Sync clock repaired: $n change(s) re-sent',
        itemCount: n);
    return n;
  }

  /// Turns "Keep a full copy of all music" on or off. Turning it off removes
  /// nothing by itself: see [removeUnwantedFiles].
  Future<void> setKeepFullCopy(bool keep) async {
    await optOut.setKeepFullCopy(keep);
    if (keep) unawaited(syncAll());
  }

  /// "Don't keep on this device" for a playlist, or keep it again.
  Future<void> setPlaylistKept(String playlistId, bool keep) async {
    await optOut.setPlaylistKept(playlistId, keep);
    if (keep) unawaited(syncAll());
  }

  /// Deletes the local copies of music this device no longer keeps, once the
  /// user confirmed [OptOut.removableTracks]. Only files a reachable device
  /// says it has go; the others are kept (counted in `kept`).
  Future<({int removed, int kept})> removeUnwantedFiles() async {
    final links = <PeerLink>[];
    for (final p in await _syncablePeers()) {
      if (p.pausedReason != null) continue;
      final (host, port) = ManualPeers.split(p.lastHost!);
      links.add(_linkFactory(host, port, p.certFingerprint));
    }
    try {
      return await optOut.removeUnwanted(_store, heldElsewhere: (hash) async {
        for (final link in links) {
          try {
            if (await link.hasFile(hash)) return true;
          } on Object catch (e) {
            _log.fine('file check failed: $e'); // offline: ask the next one
          }
        }
        return false;
      });
    } finally {
      for (final link in links) {
        link.close();
      }
    }
  }

  /// Removes [deviceId] from the group: revoked everywhere once this syncs,
  /// refused here at once. It can only come back by pairing in person.
  Future<void> unpair(String deviceId) async {
    await repo.revokeDevice(deviceId);
    await peers.pause(deviceId, PauseReason.revoked);
    await peers.log(SyncLogKind.paired, 'Unpaired a device', peerId: deviceId);
    await _reloadServer();
    _setStatus(deviceId,
        const PeerStatus(PeerState.paused, reason: PauseReason.revoked));
  }
}
