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
import '../library/device_library.dart';
import '../video/video_files.dart' show isVideoPath;
import 'change_codec.dart';
import 'clock_repair.dart';
import 'credentials.dart';
import 'discovery.dart';
import 'file_sync.dart';
import 'mobile_background.dart';
import 'merger.dart';
import 'opt_out.dart';
import 'pairing.dart';
import 'peer_client.dart';
import 'peer_server.dart';
import 'sync_domain.dart';

export 'sync_domain.dart';

final _log = Logger('sync');

/// The sync server's port when free, so an address typed on another device
/// (Sync › Add device by IP) keeps working across restarts.
const kSyncPort = 47321;

/// Shortest time between two syncs a peer's nudges start (see
/// [SyncService.nudgeGap]).
const kNudgeGap = Duration(seconds: 2);

/// [off]: this sync is turned off on this device (after 0.7.9).
enum PeerState { idle, syncing, upToDate, offline, paused, error, off }

/// What a Sync page shows for one paired device, for one sync.
class PeerStatus {
  const PeerStatus(this.state,
      {this.done = 0, this.total = 0, this.reason, this.at});

  final PeerState state;

  /// Files fetched so far / to fetch, while [PeerState.syncing].
  final int done;
  final int total;

  /// [PeerState.paused]: `bulk_delete`, `bulk_delete_rejected`, `revoked`,
  /// [kOffThere]; [PeerState.error]: `clock` or a message.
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
///
/// Music, Anime and TV & Movies are separate syncs ([SyncDomain]): each has its own
/// switch (a device pref), its own position in each peer's change log, its
/// own status per device and its own runs, so one never waits on or fails
/// because of the other. Pairing is shared: one pairing of two devices
/// serves both, and the trust sets ride with either.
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
    this.nudgeGap = kNudgeGap,
    int Function()? nowMillis,
    DeviceLibrary? deviceLibrary,
  })  : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch),
        peers = PeerRepository(db, nowMillis: nowMillis),
        manual = ManualPeers(repo),
        optOut = OptOut(db, repo),
        _store = store {
    clockRepair = ClockRepair(db, clock,
        deviceId: clock.deviceId, nowMillis: nowMillis);
    files = FileSync(
        db: db, store: store, optOut: optOut, deviceLibrary: deviceLibrary);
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
      onNudge: _onNudge,
      resolveEpisode: _episodePath,
      serves: isEnabled,
      localAddresses: () => _localAddresses,
    );
  }

  /// This device's interface addresses, for the same-/64 IPv6 rule of
  /// [isAllowedPeerAddress]. Read on start, when back in the foreground,
  /// at each periodic sync and when a pairing window opens.
  List<InternetAddress> _localAddresses = const [];

  Future<void> _refreshLocalAddresses() async {
    try {
      _localAddresses = await interfaceAddresses();
    } on Object catch (e) {
      _log.fine('could not list network interfaces: $e');
    }
  }

  /// Every address of this device's network interfaces.
  static Future<List<InternetAddress>> interfaceAddresses() async => [
        for (final i in await NetworkInterface.list(includeLinkLocal: true))
          ...i.addresses,
      ];

  /// This device's file of an episode, for a peer copying it (0.7.8).
  Future<String?> _episodePath(int mediaId, int episode) async {
    final row = await (db.select(db.animeEpisodes)
          ..where((e) =>
              e.deviceId.equals(clock.deviceId) &
              e.mediaId.equals(mediaId) &
              e.episode.equals(episode) &
              e.deleted.equals(false)))
        .getSingleOrNull();
    final path = row?.path;
    // Only ever a video file, whatever the row says.
    return path != null && isVideoPath(path) ? path : null;
  }

  /// Copies [deviceId]'s file of an episode into [dest] (resuming a
  /// partial copy). Throws when that device can't be reached.
  Future<void> copyEpisode(String deviceId, int mediaId, int episode,
      File dest, {CopyProgress? onProgress}) async {
    await _prefsLoaded();
    if (!isEnabled(SyncDomain.anime)) {
      throw PeerException('Anime sync is off on this device');
    }
    final peer = await _authorized(deviceId);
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

  /// Shortest time between two syncs started by one peer's nudges: more
  /// nudges in between are folded into one sync at the end of it, so a peer
  /// can't make this device pull (and log) as fast as it can send.
  final Duration nudgeGap;

  final int Function() _now;
  late final PeerLinkFactory _linkFactory;
  late final PeerIdentifier _identify;

  final _statuses = {
    for (final d in SyncDomain.values) d: <String, PeerStatus>{},
  };
  final _statusController = StreamController<SyncDomain>.broadcast();

  /// Runs in progress and runs asked for during them, by [_key].
  final _running = <String, Future<void>>{};
  final _again = <String>{};
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _periodicTimer;
  Timer? _debounceTimer;

  /// Nudges, by peer and sync: when the last one started a sync, and the
  /// sync waiting for [nudgeGap] to pass.
  final _nudgedAt = <String, Stopwatch>{};
  final _nudgeTimers = <String, Timer>{};
  final _lastAnnouncedSeq = {for (final d in SyncDomain.values) d: 0};
  bool _started = false;
  bool _foreground = true;

  /// Each sync's switch; on until turned off.
  final _enabled = {for (final d in SyncDomain.values) d: true};
  Future<void>? _prefsLoad;

  static String _key(String deviceId, SyncDomain d) => '$deviceId/${d.name}';

  /// Current status of the [domain] sync per paired device id.
  Map<String, PeerStatus> statusesOf(SyncDomain domain) =>
      Map.unmodifiable(_statuses[domain]!);

  /// The sync whose statuses changed.
  Stream<SyncDomain> get statusStream => _statusController.stream;

  /// A device that joined this one's pairing code and waits for you to
  /// compare the codes and confirm here. It stays until confirmed, refused
  /// or [kPendingPairingFor] passes, even when the pairing page is left:
  /// until then this device doesn't know it, and refuses its syncs.
  PairedDevice? get pendingPairing => _pending;
  Stream<PairedDevice?> get pendingPairingStream => _pendingC.stream;
  PairedDevice? _pending;
  Timer? _pendingTimer;
  final _pendingC = StreamController<PairedDevice?>.broadcast();

  static const kPendingPairingFor = Duration(minutes: 30);

  void offerPairing(PairedDevice? device) {
    _pendingTimer?.cancel();
    _pending = device;
    if (device != null) {
      _pendingTimer = Timer(kPendingPairingFor, () => offerPairing(null));
    }
    if (!_pendingC.isClosed) _pendingC.add(device);
  }

  /// Confirms [pendingPairing]: this device records it and syncs.
  Future<void> confirmPendingPairing() async {
    final d = _pending;
    if (d == null) return;
    await addPairedDevice(d);
    offerPairing(null);
  }

  /// Whether the [domain] sync is on on this device (as last read).
  bool isEnabled(SyncDomain domain) => _enabled[domain]!;

  /// Whether the [domain] sync is on on this device.
  Future<bool> enabled(SyncDomain domain) async {
    await _prefsLoaded();
    return isEnabled(domain);
  }

  Future<void> _prefsLoaded() => _prefsLoad ??= () async {
        for (final d in SyncDomain.values) {
          _enabled[d] = await repo.pref(d.prefKey) != '0';
        }
      }();

  /// Turns the [domain] sync on or off on this device. Off, this device
  /// neither pulls it nor serves it to updated devices; its position in each
  /// peer's log stays, so turning it back on picks up where it stopped and
  /// nothing is lost or sent twice.
  Future<void> setEnabled(SyncDomain domain, bool on) async {
    await _prefsLoaded();
    await repo.setPref(domain.prefKey, on ? '1' : '0');
    _enabled[domain] = on;
    for (final p in await db.select(db.peers).get()) {
      _setStatus(domain, p.deviceId, _restingStatus(p, domain));
    }
    if (on) unawaited(syncAll(domain: domain));
  }

  /// A device's status for [domain] when no run is going.
  PeerStatus _restingStatus(Peer p, SyncDomain domain) {
    if (!isEnabled(domain)) return const PeerStatus(PeerState.off);
    final reason = p.pausedReason;
    if (reason == PauseReason.revoked ||
        (domain == SyncDomain.music &&
            reason != null &&
            reason != PauseReason.bulkDeleteApproved)) {
      return PeerStatus(PeerState.paused, reason: reason);
    }
    return const PeerStatus(PeerState.idle);
  }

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
    await _refreshLocalAddresses();
    await _prefsLoaded();
    for (final d in SyncDomain.values) {
      _lastAnnouncedSeq[d] = await _maxSeq(d);
    }
    for (final p in await db.select(db.peers).get()) {
      for (final d in SyncDomain.values) {
        _setStatus(d, p.deviceId, _restingStatus(p, d));
      }
    }
    await _reloadServer();
    _subs
      ..add(discovery.sightings.listen((s) => unawaited(_onSighting(s))))
      ..add(discovery.lost.listen((id) {
        for (final d in SyncDomain.values) {
          if (isEnabled(d) &&
              _statuses[d]!.containsKey(id) &&
              !_running.containsKey(_key(id, d))) {
            _setStatus(d, id, const PeerStatus(PeerState.offline));
          }
        }
      }))
      ..add(db
          .tableUpdates(TableUpdateQuery.onTable(db.changes))
          .listen((_) => _scheduleAnnounce()));
    await discovery.start();
    _startPeriodic();
    unawaited(syncAll());
  }

  /// [patience]: how long to wait for the network search and the running
  /// syncs each, when SnyBy quits; null waits for them to end.
  Future<void> stop({Duration? patience}) async {
    Future<void> within(String what, Future<void> f) async {
      if (patience == null) return f;
      try {
        await f.timeout(patience);
      } on Object catch (e) {
        _log.info('$what did not stop cleanly: $e');
      }
    }

    _started = false;
    _periodicTimer?.cancel();
    _debounceTimer?.cancel();
    for (final t in _nudgeTimers.values) {
      t.cancel();
    }
    _nudgeTimers.clear();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await within('discovery', discovery.stop());
    await within('a running sync', settled);
    await server.stop();
  }

  /// iOS: sync only runs while the app is in the foreground (plus the grace
  /// period [MobileBackground] obtains for a sync already running).
  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground) {
      unawaited(_refreshLocalAddresses());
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
    _periodicTimer = Timer.periodic(every, (_) {
      unawaited(_refreshLocalAddresses());
      unawaited(syncAll());
    });
  }

  Future<void> _reloadServer() async {
    await server.reloadTrust();
    final port = server.port;
    if (port != null) await discovery.advertise(port);
  }

  // ------------------------------------------------------------ triggers

  /// A paired device advertised itself. Anyone on the network can
  /// advertise any device id, so a new address is only remembered once it
  /// answered with that device's pinned certificate; otherwise the last good
  /// one stays, and the sync below tries it.
  Future<void> _onSighting(PeerSighting s) async {
    final p = await peers.peer(s.deviceId);
    if (p == null) return;
    final sighted = _hostPort(s.host, s.port);
    if (sighted != p.lastHost && await _authorized(p.deviceId) != null) {
      final fp = await _identify(s.host, s.port, {p.certFingerprint});
      if (fp == p.certFingerprint) {
        await peers.markSeen(s.deviceId, sighted);
      } else {
        _log.info('${p.name} not found at the advertised $sighted; '
            'keeping ${p.lastHost}');
      }
    }
    await syncPeer(s.deviceId);
  }

  /// A paired peer has new changes. At most one sync per [nudgeGap] per
  /// peer and sync: a nudge sooner than that waits for the gap to pass, and
  /// further ones meanwhile join it.
  void _onNudge(String deviceId, SyncDomain? domain) {
    final key = '$deviceId/${domain?.name ?? '*'}';
    if (_nudgeTimers.containsKey(key)) return;
    final last = _nudgedAt[key];
    final wait = last == null ? Duration.zero : nudgeGap - last.elapsed;
    void run() {
      _nudgeTimers.remove(key);
      _nudgedAt[key] = Stopwatch()..start();
      unawaited(syncPeer(deviceId, domain: domain));
    }

    if (wait <= Duration.zero) {
      run();
    } else {
      _nudgeTimers[key] = Timer(wait, run);
    }
  }

  void _scheduleAnnounce() {
    if (!_started) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () => unawaited(_announce()));
  }

  /// When this device's change log grew (local edit or merge), nudges every
  /// reachable peer about each sync that changed, so they pull it from us.
  Future<void> _announce() async {
    final changed = <SyncDomain>[];
    for (final d in SyncDomain.values) {
      if (!isEnabled(d)) continue;
      final seq = await _maxSeq(d);
      if (seq <= _lastAnnouncedSeq[d]!) continue;
      _lastAnnouncedSeq[d] = seq;
      changed.add(d);
    }
    if (changed.isEmpty) return;
    for (final p in await _syncablePeers()) {
      final (host, port) = ManualPeers.split(p.lastHost!);
      final link = _linkFactory(host, port, p.certFingerprint);
      try {
        for (final d in changed) {
          // An older SnyBy would answer by syncing everything else.
          if (_statuses[d]![p.deviceId]?.reason == kTooOldThere) continue;
          await link.nudge(domain: d);
        }
      } on Object catch (e) {
        _log.fine('nudge ${p.name} failed: $e');
      } finally {
        link.close();
      }
    }
  }

  /// Highest seq of this device's change log among the rows [domain]
  /// carries.
  Future<int> _maxSeq(SyncDomain domain) async {
    final entities = domain.carries.toList();
    final marks = List.filled(entities.length, '?').join(', ');
    final r = await db
        .customSelect(
            'SELECT COALESCE(MAX(seq), 0) AS s FROM changes '
            'WHERE entity IN ($marks)',
            variables: [for (final e in entities) Variable.withString(e)],
            readsFrom: {db.changes})
        .getSingle();
    return r.read<int>('s');
  }

  /// Pulls from every paired device with a known address, after checking the
  /// typed addresses: the [domain] sync, or every sync that is on.
  Future<void> syncAll({SyncDomain? domain}) async {
    await _probeManual();
    await Future.wait([
      for (final p in await _syncablePeers())
        syncPeer(p.deviceId, domain: domain),
    ]);
  }

  Future<List<Peer>> _syncablePeers() async => [
        for (final p in await authorizedPeers(db))
          if (p.lastHost != null) p,
      ];

  /// [deviceId]'s pairing, if this device may sync with it now (see
  /// [authorizedPeers]).
  Future<Peer?> _authorized(String deviceId) async {
    for (final p in await authorizedPeers(db)) {
      if (p.deviceId == deviceId) return p;
    }
    return null;
  }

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

  /// Pulls the [domain] sync from [deviceId], or every sync that is on:
  /// changes, then (music) files. The syncs run side by side, each on its
  /// own. At most one run per peer and sync at a time; a request during a
  /// run makes it run once more after.
  Future<void> syncPeer(String deviceId, {SyncDomain? domain}) async {
    await _prefsLoaded();
    await Future.wait([
      for (final d in domain == null ? SyncDomain.values : [domain])
        if (isEnabled(d)) _syncDomain(deviceId, d),
    ]);
  }

  Future<void> _syncDomain(String deviceId, SyncDomain d) {
    final key = _key(deviceId, d);
    final running = _running[key];
    if (running != null) {
      _again.add(key);
      return running;
    }
    final f = MobileBackground.run(() => _syncLoop(deviceId, d));
    _running[key] = f;
    return f.whenComplete(() => _running.remove(key));
  }

  Future<void> _syncLoop(String deviceId, SyncDomain d) async {
    final key = _key(deviceId, d);
    do {
      _again.remove(key);
      await _syncOnce(deviceId, d);
    } while (_again.contains(key) && _started);
  }

  Future<void> _syncOnce(String deviceId, SyncDomain d) async {
    final peer = await peers.peer(deviceId);
    if (peer == null) return;
    if (!isEnabled(d)) {
      _setStatus(d, deviceId, const PeerStatus(PeerState.off));
      return;
    }
    final resting = _restingStatus(peer, d);
    if (resting.state == PeerState.paused) {
      _setStatus(d, deviceId, resting);
      return;
    }
    // Unpaired, or trusted again with a certificate other than the one
    // pinned here: not until it is paired again in person.
    if (await _authorized(deviceId) == null) {
      _setStatus(d, deviceId,
          const PeerStatus(PeerState.paused, reason: PauseReason.revoked));
      return;
    }
    final hostPort = peer.lastHost;
    if (hostPort == null) {
      _setStatus(d, deviceId, const PeerStatus(PeerState.offline));
      return;
    }
    final (host, port) = ManualPeers.split(hostPort);
    final link = _linkFactory(host, port, peer.certFingerprint);
    _setStatus(d, deviceId, const PeerStatus(PeerState.syncing));
    var received = 0, futureRows = 0;
    try {
      var after = await peers.seqFromThem(deviceId, d.wire);
      while (true) {
        final page =
            await link.fetchChanges(after, domain: d, nowMillis: _now());
        // A device on 0.7.9 or older sends every row: keep this sync's. The
        // other sync's rows come through its own pull, from its own
        // position, so none is lost.
        final legacy = page.domain == null;
        if (!legacy && page.domain != d.wire) {
          throw PeerException('asked for ${d.wire}, got ${page.domain}');
        }
        final rows = legacy
            ? [
                for (final c in page.changes)
                  if (d.carries.contains(c.entity)) c
              ]
            : page.changes;
        final future = [
          for (final r in page.rejected)
            if (r.reason == RejectReason.future &&
                (!legacy || d.carries.contains(r.entity)))
              r
        ];
        futureRows += future.length;
        final r = await merger.apply(rows,
            fromPeer: deviceId, lastPage: !page.more, domain: d);
        if (r.paused) {
          final p = await peers.peer(deviceId);
          _setStatus(d, deviceId,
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
            await peers.setSeqFromThem(deviceId, d.wire, firstFuture - 1);
          }
          break;
        }
        after = page.nextAfter;
        await peers.setSeqFromThem(deviceId, d.wire, after);
        if (!page.more) break;
      }
      // Files are music's: the Anime sync carries no files (episodes are
      // copied when played, see [copyEpisode]).
      final music = d == SyncDomain.music;
      final fr = music
          ? await files.download(link.downloadFile,
              onProgress: (done, total) => _setStatus(d, deviceId,
                  PeerStatus(PeerState.syncing, done: done, total: total)))
          : FileSyncResult();
      final removed = music ? await files.removeDeleted() : 0;
      await peers.markSeen(deviceId, hostPort);
      final what = d.label;
      if (received > 0 || fr.downloaded > 0) {
        await peers.log(
            SyncLogKind.received,
            '$what from ${peer.name}: $received change(s)'
            '${fr.downloaded > 0 ? ', ${fr.downloaded} file(s)' : ''}'
            '${removed > 0 ? ', $removed file(s) removed' : ''}',
            peerId: deviceId,
            domain: d.wire);
      }
      if (fr.corrupt > 0) {
        await peers.log(SyncLogKind.error,
            '${fr.corrupt} file(s) from ${peer.name} were damaged in transfer',
            peerId: deviceId, domain: d.wire);
      }
      if (futureRows > 0) {
        await peers.log(SyncLogKind.error,
            '${peer.name}: $futureRows change(s) dated more than a day ahead '
            'of this device; check the date and time on both devices. They '
            'arrive once the clocks agree',
            peerId: deviceId, domain: d.wire);
        _setStatus(
            d, deviceId, const PeerStatus(PeerState.error, reason: 'clock'));
      } else if (fr.failed > 0) {
        _setStatus(d, deviceId, PeerStatus(PeerState.error,
            reason: '${fr.failed} file(s) not downloaded'));
      } else {
        await peers.markSynced(deviceId, d.wire);
        _setStatus(d, deviceId, const PeerStatus(PeerState.upToDate));
      }
    } on DomainOffException {
      _setStatus(d, deviceId,
          const PeerStatus(PeerState.paused, reason: kOffThere));
    } on DomainUnknownException {
      // Not a failure: it starts once that device is updated.
      _setStatus(d, deviceId,
          const PeerStatus(PeerState.paused, reason: kTooOldThere));
    } on NotPairedThereException {
      _log.warning('${peer.name} does not know this device');
      _setStatus(d, deviceId,
          const PeerStatus(PeerState.error, reason: kNotPairedThere));
    } on SocketException catch (e) {
      _log.fine('${peer.name} unreachable: $e');
      _setStatus(d, deviceId, const PeerStatus(PeerState.offline));
    } on TimeoutException {
      _setStatus(d, deviceId, const PeerStatus(PeerState.offline));
    } on HandshakeException catch (e) {
      // It refused this device's certificate: it doesn't know this device
      // (its side of the pairing was never confirmed, or it unpaired it).
      _log.warning('${peer.name}: TLS refused: $e');
      _setStatus(d, deviceId,
          const PeerStatus(PeerState.error, reason: kNotPairedThere));
    } on Object catch (e, st) {
      _log.warning('${d.wire} sync with ${peer.name} failed', e, st);
      await peers.log(SyncLogKind.error,
          '${d.label} sync with ${peer.name} failed: $e',
          peerId: deviceId, domain: d.wire);
      _setStatus(d, deviceId, PeerStatus(PeerState.error, reason: '$e'));
    } finally {
      link.close();
    }
  }

  void _setStatus(SyncDomain d, String deviceId, PeerStatus status) {
    // A run that ends after its sync was turned off doesn't show.
    final s = isEnabled(d) ? status : const PeerStatus(PeerState.off);
    _statuses[d]![deviceId] = PeerStatus(s.state,
        done: s.done, total: s.total, reason: s.reason, at: _now());
    if (!_statusController.isClosed) _statusController.add(d);
  }

  static String _hostPort(String host, int port) =>
      host.contains(':') ? '[$host]:$port' : '$host:$port';

  // ------------------------------------------------------------ user actions

  /// The bulk-deletion guard watches music: approving or rejecting is about
  /// the Music sync only.
  Future<void> approveDeletes(String deviceId) async {
    await merger.approveDeletes(deviceId);
    await syncPeer(deviceId, domain: SyncDomain.music);
  }

  Future<void> rejectDeletes(String deviceId) async {
    await merger.rejectDeletes(deviceId);
    _setStatus(SyncDomain.music, deviceId, const PeerStatus(PeerState.paused,
        reason: PauseReason.bulkDeleteRejected));
  }

  /// Records a finished pairing and syncs with the new device.
  Future<void> addPairedDevice(PairedDevice device) async {
    await savePairing(device, peers: peers, repo: repo, server: server);
    final port = server.port;
    if (port != null) await discovery.advertise(port);
    await _prefsLoaded();
    for (final d in SyncDomain.values) {
      _setStatus(d, device.deviceId,
          PeerStatus(isEnabled(d) ? PeerState.idle : PeerState.off));
    }
    unawaited(syncPeer(device.deviceId));
  }

  /// The host side of pairing (the device showing the code).
  PairingHost pairingHost() {
    unawaited(_refreshLocalAddresses());
    return PairingHost(
      credentials: credentials,
      deviceId: clock.deviceId,
      deviceName: deviceName,
      mainPort: () => server.port ?? 0,
      address: serverAddress,
      localAddresses: () => _localAddresses,
    );
  }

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
      confirmationCode(
          credentials.fingerprint, device.fingerprint, device.token);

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
    if (keep) unawaited(syncAll(domain: SyncDomain.music));
  }

  /// "Don't keep on this device" for a playlist, or keep it again.
  Future<void> setPlaylistKept(String playlistId, bool keep) async {
    await optOut.setPlaylistKept(playlistId, keep);
    if (keep) unawaited(syncAll(domain: SyncDomain.music));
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
    for (final d in SyncDomain.values) {
      _setStatus(d, deviceId,
          const PeerStatus(PeerState.paused, reason: PauseReason.revoked));
    }
  }
}
