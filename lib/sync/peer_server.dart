import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import '../core/hashing.dart';
import '../core/hlc.dart';
import '../data/db/database.dart';
import '../data/repo/peer_repository.dart';
import 'change_codec.dart';
import 'credentials.dart';
import 'merger.dart';
import 'sync_domain.dart';

final _log = Logger('sync.server');

/// HTTPS server that paired devices pull from (spec §4.4):
///
/// - `GET /changes?after=<seq>&domain=<music|anime>`: this device's change
///   log after `seq`, in pages of [kChangePageSize], only the rows of that
///   sync (plus the shared trust sets; after 0.7.9). 409 with
///   `{"error": "domain_off"}` while that sync is off here. Without
///   `domain` (devices on 0.7.9 and older): the rows of every sync on here;
/// - `GET /files/<hash>`: the file of a live track, with `Range: bytes=n-`;
/// - `HEAD /files/<hash>`: 200 if this device has that file, else 404;
/// - `GET /episodes/<mediaId>/<episode>`: this device's file of an episode.
///
/// Files are music and episodes anime: while that sync is off here, they
/// get 409 like `/changes`.
/// - `POST /nudge[?domain=]`: "I have new changes" (of that sync), so the
///   caller gets pulled soon.
///
/// Mutual TLS: the TLS context trusts exactly the paired devices'
/// certificates, and every request is checked again by fingerprint against
/// the `peers` and `revoked_devices` tables. Requests from outside the local
/// network ([isAllowedPeerAddress]) are refused. The server only listens while
/// at least one device is paired.
class PeerServer {
  PeerServer({
    required this.db,
    required this.credentials,
    required this.resolvePath,
    this.address,
    this.preferredPort = 0,
    this.onNudge,
    this.resolveEpisode,
    bool Function(SyncDomain domain)? serves,
    List<InternetAddress> Function()? localAddresses,
  })  : _localAddresses = localAddresses ?? (() => const []),
        _serves = serves ?? ((_) => true),
        _peers = PeerRepository(db);

  final AppDatabase db;
  final DeviceCredentials credentials;

  /// Absolute path of a usable local copy of the content, or null.
  final Future<String?> Function(String contentHash) resolvePath;

  /// Bind address; defaults to every interface (IPv6 and IPv4).
  final InternetAddress? address;

  /// Port to try first, so peers' last known address stays valid.
  final int preferredPort;

  /// Absolute path of this device's file of an anime episode, or null
  /// (0.7.8: an iPhone copies episodes from the PC).
  final Future<String?> Function(int mediaId, int episode)? resolveEpisode;

  /// Called with the device id of a paired peer that sent `POST /nudge`,
  /// and the sync it named (null: any).
  final void Function(String deviceId, SyncDomain? domain)? onNudge;

  /// Whether a sync is on here (after 0.7.9): a peer asking for one that is off
  /// gets 409.
  final bool Function(SyncDomain domain) _serves;

  final PeerRepository _peers;

  /// This device's own addresses, for the same-prefix IPv6 rule.
  final List<InternetAddress> Function() _localAddresses;

  /// [_localAddresses] as they are now.
  List<InternetAddress> get localAddresses => _localAddresses();

  HttpServer? _server;

  bool get isListening => _server != null;

  /// The bound port, or null when not listening.
  int? get port => _server?.port;

  /// Starts listening if any device is paired; otherwise stays stopped.
  Future<void> start() => reloadTrust();

  Future<void> stop() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
  }

  /// Rebuilds the TLS context from the current pairings and restarts the
  /// listener on the same port. Call whenever a peer is paired or revoked.
  Future<void> reloadTrust() async {
    final previousPort = _server?.port;
    await stop();
    final certs = [
      for (final p in await _activePeers()) p.certDer,
    ];
    if (certs.isEmpty) {
      _log.info('no paired devices: not listening');
      return;
    }
    final ctx = credentials.securityContext(trustedCertsDer: certs);
    final bindTo = address ?? InternetAddress.anyIPv6;
    final wanted = previousPort ?? preferredPort;
    HttpServer server;
    try {
      server = await HttpServer.bindSecure(bindTo, wanted, ctx,
          requestClientCertificate: true);
    } on SocketException {
      if (wanted == 0) rethrow;
      server = await HttpServer.bindSecure(bindTo, 0, ctx,
          requestClientCertificate: true);
    }
    _server = server;
    _log.info('listening on port ${server.port} for ${certs.length} device(s)');
    server.listen(
      (req) => unawaited(_handle(req)),
      onError: (Object e) => _log.fine('connection error: $e'),
    );
  }

  Future<List<Peer>> _activePeers() => authorizedPeers(db);

  Future<Peer?> _authorize(HttpRequest req) async {
    final remote = req.connectionInfo?.remoteAddress;
    if (remote == null ||
        !isAllowedPeerAddress(remote, localAddresses: _localAddresses())) {
      return null;
    }
    final cert = req.certificate;
    if (cert == null) return null;
    final fp = DeviceCredentials.fingerprintOf(cert.der);
    for (final p in await _activePeers()) {
      if (p.certFingerprint == fp) return p;
    }
    return null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final peer = await _authorize(req);
      if (peer == null) {
        _log.warning('refused ${req.uri.path} from '
            '${req.connectionInfo?.remoteAddress.address}');
        res.statusCode = HttpStatus.forbidden;
      } else if (req.method == 'POST' && req.uri.path == '/nudge') {
        res.statusCode = HttpStatus.noContent;
        onNudge?.call(peer.deviceId,
            SyncDomain.fromWire(req.uri.queryParameters['domain']));
      } else if (req.method == 'HEAD' &&
          req.uri.pathSegments.length == 2 &&
          req.uri.pathSegments[0] == 'files') {
        final hash = req.uri.pathSegments[1];
        if (!_serves(SyncDomain.music)) {
          res.statusCode = HttpStatus.conflict;
        } else {
          final has = isHexSha256(hash) &&
              await _isLive(hash) &&
              await resolvePath(hash) != null;
          res.statusCode = has ? HttpStatus.ok : HttpStatus.notFound;
        }
      } else if (req.method != 'GET') {
        res.statusCode = HttpStatus.methodNotAllowed;
      } else {
        final segments = req.uri.pathSegments;
        if (segments.length == 1 && segments[0] == 'changes') {
          await _changes(req, peer);
        } else if (segments.length == 2 && segments[0] == 'files') {
          if (!_serves(SyncDomain.music)) {
            _domainOff(res, SyncDomain.music);
          } else {
            await _file(req, segments[1]);
            return; // _file closes the response itself
          }
        } else if (segments.length == 3 && segments[0] == 'episodes') {
          if (!_serves(SyncDomain.anime)) {
            _domainOff(res, SyncDomain.anime);
            await res.close();
            return;
          }
          final id = int.tryParse(segments[1]);
          final ep = int.tryParse(segments[2]);
          final path = id == null || ep == null
              ? null
              : await resolveEpisode?.call(id, ep);
          await _send(req, path);
          return;
        } else {
          res.statusCode = HttpStatus.notFound;
        }
      }
    } on Object catch (e, st) {
      _log.warning('request failed', e, st);
      try {
        res.statusCode = HttpStatus.internalServerError;
      } on StateError {
        // headers already sent
      }
    }
    await res.close();
  }

  Future<void> _changes(HttpRequest req, Peer peer) async {
    final after = int.tryParse(req.uri.queryParameters['after'] ?? '0');
    final asked = req.uri.queryParameters['domain'];
    final domain = SyncDomain.fromWire(asked);
    if (after == null || after < 0 || (asked != null && domain == null)) {
      req.response.statusCode = HttpStatus.badRequest;
      return;
    }
    if (domain != null && !_serves(domain)) {
      _domainOff(req.response, domain);
      return;
    }
    req.response.headers.contentType = ContentType.json;
    // Without `domain` (0.7.9 and older), every sync that is on here: a
    // sync turned off is not served to them either.
    final carries = domain != null
        ? domain.carries
        : {
            ...SyncEntity.shared,
            for (final d in SyncDomain.values)
              if (_serves(d)) ...d.entities,
          };
    final rows = await (db.select(db.changes)
          ..where((c) =>
              c.seq.isBiggerThanValue(after) & c.entity.isIn(carries))
          ..orderBy([(c) => OrderingTerm(expression: c.seq)])
          ..limit(kChangePageSize + 1))
        .get();
    // Pages also stop at about [kChangePageTargetBytes], so a page of long
    // rows stays under the client's limit.
    var count = 0;
    var bytes = 0;
    while (count < rows.length &&
        count < kChangePageSize &&
        (count == 0 || bytes < kChangePageTargetBytes)) {
      bytes += rows[count].payload.length;
      count++;
    }
    final more = rows.length > count;
    final page = rows.sublist(0, count);
    final nextAfter = page.isEmpty ? after : page.last.seq;
    // What the peer was sent, for "changes not sent yet". A device on
    // 0.7.9 or older gets everything: both syncs.
    for (final d in domain == null ? SyncDomain.values : [domain]) {
      await _peers.setSeqSent(peer.deviceId, d.wire, nextAfter);
    }
    req.response.write(ChangeCodec.encodePage(
      [for (final c in page) ChangeRow.fromChange(c)],
      nextAfter: nextAfter,
      more: more,
      domain: domain?.wire,
    ));
  }

  /// 409 `domain_off`: [domain]'s sync is off on this device.
  void _domainOff(HttpResponse res, SyncDomain domain) {
    res.statusCode = HttpStatus.conflict;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode({'error': kDomainOff, 'domain': domain.wire}));
  }

  Future<void> _file(HttpRequest req, String hash) async {
    final path = isHexSha256(hash) && await _isLive(hash)
        ? await resolvePath(hash)
        : null;
    await _send(req, path);
  }

  /// Sends the file at [path] (null or gone: 404), from a `bytes=N-` range
  /// when asked.
  Future<void> _send(HttpRequest req, String? path) async {
    final res = req.response;
    if (path == null || !File(path).existsSync()) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    final file = File(path);
    final size = await file.length();
    var start = 0;
    final range = req.headers.value(HttpHeaders.rangeHeader);
    if (range != null) {
      final m = RegExp(r'^bytes=(\d+)-$').firstMatch(range.trim());
      final from = m == null ? null : int.tryParse(m[1]!);
      if (from == null || from >= size) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
        await res.close();
        return;
      }
      start = from;
      res.statusCode = HttpStatus.partialContent;
      res.headers
          .set(HttpHeaders.contentRangeHeader, 'bytes $from-${size - 1}/$size');
    }
    res.headers.contentType = ContentType.binary;
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.contentLength = size - start;
    await res.addStream(file.openRead(start));
    await res.close();
  }

  Future<bool> _isLive(String hash) async =>
      await (db.select(db.tracks)
            ..where((t) => t.contentHash.equals(hash) & t.deleted.equals(false))
            ..limit(1))
          .getSingleOrNull() !=
      null;
}

/// Paired devices this device may sync with, both ways (the server's trust
/// store and the certificate the client pins): not unpaired (or paired again
/// since), and pinned to the certificate the group trusts for them.
///
/// A device trusted again elsewhere with another certificate is not: its
/// pinned certificate here is the old one, perhaps a stolen device's. It
/// stays out until it is paired again in person here, which pins the new
/// one. A pairing made before the trust sets (no trusted row) still counts.
Future<List<Peer>> authorizedPeers(AppDatabase db) async {
  final trusted = {
    for (final t in await db.select(db.trustedDevices).get()) t.deviceId: t,
  };
  final revoked = {
    for (final r in await db.select(db.revokedDevices).get())
      if (!trustedAfterRevoked(trusted[r.deviceId]?.hlc, r.hlc)) r.deviceId,
  };
  return [
    for (final p in await db.select(db.peers).get())
      if (!revoked.contains(p.deviceId) &&
          p.pausedReason != PauseReason.revoked &&
          (trusted[p.deviceId]?.certFingerprint ?? p.certFingerprint) ==
              p.certFingerprint)
        p,
  ];
}

/// Whether a request from [remote] may reach the sync server: loopback,
/// private IPv4 (10/8, 172.16/12, 192.168/16, 169.254/16), IPv6 link-local
/// (fe80::/10), or IPv6 in the same /64 as one of [localAddresses].
bool isAllowedPeerAddress(InternetAddress remote,
    {List<InternetAddress> localAddresses = const []}) {
  var a = remote;
  final raw = a.rawAddress;
  // IPv4-mapped IPv6 (::ffff:a.b.c.d), as seen on a dual-stack socket.
  if (a.type == InternetAddressType.IPv6 &&
      raw.sublist(0, 10).every((b) => b == 0) &&
      raw[10] == 0xff &&
      raw[11] == 0xff) {
    a = InternetAddress.fromRawAddress(raw.sublist(12));
  }
  if (a.isLoopback) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254);
  }
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10
  for (final local in localAddresses) {
    if (local.type != InternetAddressType.IPv6) continue;
    final l = local.rawAddress;
    var same = true;
    for (var i = 0; i < 8; i++) {
      if (l[i] != b[i]) {
        same = false;
        break;
      }
    }
    if (same) return true;
  }
  return false;
}
