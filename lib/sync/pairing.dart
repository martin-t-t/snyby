import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:logging/logging.dart';

import '../core/base32.dart';
import '../core/hashing.dart';
import '../data/db/tables.dart';
import '../data/repo/library_repository.dart';
import '../data/repo/peer_repository.dart';
import 'credentials.dart';
import 'der.dart';
import 'merger.dart' show PauseReason;
import 'peer_server.dart';

final _log = Logger('sync.pairing');

/// How long a pairing window stays open.
const kPairingWindow = Duration(minutes: 2);

/// What the device showing the code (the host) gives the joining device:
/// who it is, the fingerprint to pin, where to connect, and a one-time token
/// (spec §4.4, decision D4).
class PairingPayload {
  const PairingPayload({
    required this.deviceId,
    required this.fingerprint,
    required this.host,
    required this.port,
    required this.token,
    this.alternates = const [],
  });

  final String deviceId;

  /// Lowercase hex SHA-256 of the host's certificate.
  final String fingerprint;
  final String host;
  final int port;

  /// 26 base32 characters (128 random bits).
  final String token;

  /// The host's other addresses (same port), tried when [host] can't be
  /// reached. Only in the QR code.
  final List<String> alternates;

  String get _hostPort => host.contains(':') ? '[$host]:$port' : '$host:$port';

  /// `snyby://pair?d=<id>&f=<fp>&h=<ip:port>&t=<token>`, shown as a QR code.
  String toUri() => Uri(scheme: 'snyby', host: 'pair', queryParameters: {
        'd': deviceId,
        'f': fingerprint,
        'h': _hostPort,
        't': token,
        if (alternates.isNotEmpty) 'a': alternates.join(','),
      }).toString();

  /// The typed form for PC ↔ PC: fingerprint (base32), address and token,
  /// one per line, letters grouped by 4.
  String toTypedCode() => '${groupCode(fingerprintToBase32(fingerprint))}\n'
      '$_hostPort\n'
      '${groupCode(token)}';

  static PairingPayload? parseUri(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'snyby' || uri.host != 'pair') {
      return null;
    }
    final q = uri.queryParameters;
    final id = q['d'], fp = q['f'], h = q['h'], t = q['t'];
    if (id == null || id.isEmpty || fp == null || h == null || t == null) {
      return null;
    }
    final p = _build(id, fp, h, t);
    if (p == null) return null;
    final alternates = [
      for (final a in (q['a'] ?? '').split(','))
        if (InternetAddress.tryParse(a.trim()) case final ip?)
          if (ip.address != p.host) ip.address
    ];
    return PairingPayload(
        deviceId: p.deviceId,
        fingerprint: p.fingerprint,
        host: p.host,
        port: p.port,
        token: p.token,
        alternates: alternates);
  }

  /// Parses [toTypedCode]'s three parts (any whitespace between them). The
  /// device id is not typed: it comes back in the pairing reply.
  static PairingPayload? parseTyped(String text) {
    final parts = text.trim().split(RegExp(r'\s+'));
    if (parts.length != 3) return null;
    final fp = fingerprintFromBase32(parts[0]);
    if (fp == null) return null;
    return _build('', fp, parts[1], parts[2].toUpperCase().replaceAll('-', ''));
  }

  static PairingPayload? _build(String id, String fp, String hostPort, String t) {
    if (!isHexSha256(fp) || !_isToken(t)) return null;
    final m = RegExp(r'^\[?([0-9A-Fa-f:.]+?)\]?:(\d{1,5})$').firstMatch(hostPort);
    final host = m == null ? null : InternetAddress.tryParse(m[1]!);
    final port = m == null ? null : int.tryParse(m[2]!);
    if (host == null || port == null || port == 0 || port > 65535) return null;
    return PairingPayload(
        deviceId: id,
        fingerprint: fp,
        host: host.address,
        port: port,
        token: t);
  }

  static bool _isToken(String t) =>
      t.length == 26 && base32Decode(t)?.length == 16;
}

/// A device this one has just paired with.
class PairedDevice {
  PairedDevice({
    required this.deviceId,
    required this.name,
    required this.certPem,
    required this.host,
    required this.port,
    this.token = '',
  });

  final String deviceId;
  final String name;
  final String certPem;

  /// The pairing code's one-time token, which both devices know: it goes
  /// into the confirmation code (see [confirmationCode]).
  final String token;

  /// Where its sync server was, as far as the pairing could tell.
  final String host;
  final int port;

  late final List<int> certDer = Der.fromPem(certPem);
  late final String fingerprint = DeviceCredentials.fingerprintOf(certDer);
}

/// Wrong codes a pairing window takes before it closes. Enough that another
/// device on the Wi-Fi cannot close the window for the real one with a
/// single junk request; far too few to guess 128 bits.
const kPairingMaxWrongAttempts = 5;

/// Single-use pairing token: expires after [kPairingWindow] and is voided by
/// [kPairingMaxWrongAttempts] wrong attempts.
class PairingToken {
  PairingToken({DateTime Function()? clock, String? value})
      : _clock = clock ?? DateTime.now,
        value = value ?? _random() {
    _expires = _clock().add(kPairingWindow);
  }

  final String value;
  final DateTime Function() _clock;
  late final DateTime _expires;
  bool _spent = false;
  int _wrong = 0;

  bool get isUsable => !_spent && _clock().isBefore(_expires);

  /// True once, for the right token within the window. A wrong token is
  /// always refused, and the [kPairingMaxWrongAttempts]th one spends the
  /// token.
  bool consume(String candidate) {
    if (!isUsable) return false;
    if (_equal(candidate, value)) {
      _spent = true;
      return true;
    }
    if (++_wrong >= kPairingMaxWrongAttempts) _spent = true;
    return false;
  }

  static String _random() {
    final r = Random.secure();
    return base32Encode(List.generate(16, (_) => r.nextInt(256)));
  }

  static bool _equal(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

/// The host side: a short-lived TLS listener that does not ask for a client
/// certificate. The joiner proves itself with the token, and sends its
/// certificate in the request body. Closes once paired, after
/// [kPairingMaxWrongAttempts] wrong codes, or when the window runs out.
class PairingHost {
  PairingHost({
    required this.credentials,
    required this.deviceId,
    required this.deviceName,
    required this.mainPort,
    this.address,
    DateTime Function()? clock,
    List<InternetAddress> Function()? localAddresses,
  })  : _clock = clock ?? DateTime.now,
        localAddresses = localAddresses ?? (() => const []);

  final DeviceCredentials credentials;
  final String deviceId;
  final String deviceName;

  /// This device's sync server port, sent to the joiner (0 if not listening).
  final int Function() mainPort;
  final InternetAddress? address;
  final DateTime Function() _clock;

  /// This device's own addresses, for the same-/64 IPv6 rule of
  /// [isAllowedPeerAddress].
  final List<InternetAddress> Function() localAddresses;

  HttpServer? _server;
  PairingToken? _token;
  Timer? _timer;
  Completer<PairedDevice?>? _done;

  bool get isOpen => _server != null;

  /// Opens the window and returns what to show. [advertisedHost] is this
  /// device's LAN address as the other device should dial it. The returned
  /// future [result] completes with the paired device, or null when the
  /// window closes without one.
  Future<PairingPayload> open(
      {required String advertisedHost,
      List<String> alternates = const []}) async {
    await close();
    final server = await HttpServer.bindSecure(
        address ?? InternetAddress.anyIPv6, 0, credentials.securityContext());
    _server = server;
    _token = PairingToken(clock: _clock);
    _done = Completer<PairedDevice?>();
    _timer = Timer(kPairingWindow, close);
    server.listen((req) => unawaited(_handle(req)),
        onError: (Object e) => _log.fine('pairing connection error: $e'));
    _log.info('pairing window open on port ${server.port}');
    return PairingPayload(
        deviceId: deviceId,
        fingerprint: credentials.fingerprint,
        host: advertisedHost,
        port: server.port,
        token: _token!.value,
        alternates: [
          for (final a in alternates)
            if (a != advertisedHost) a
        ]);
  }

  Future<PairedDevice?> get result =>
      _done?.future ?? Future<PairedDevice?>.value();

  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    final s = _server;
    _server = null;
    _token = null;
    await s?.close(force: true);
    final d = _done;
    if (d != null && !d.isCompleted) d.complete(null);
    if (s != null) _log.info('pairing window closed');
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final remote = req.connectionInfo?.remoteAddress;
    PairedDevice? paired;
    try {
      if (req.method != 'POST' || req.uri.path != '/pair') {
        res.statusCode = HttpStatus.notFound;
      } else if (remote == null ||
          !isAllowedPeerAddress(remote,
              localAddresses: localAddresses())) {
        res.statusCode = HttpStatus.forbidden;
      } else {
        final body = jsonDecode(utf8.decode(await _readLimited(req)))
            as Map<String, dynamic>;
        final token = _token;
        if (token == null || !token.consume('${body['token']}')) {
          _log.warning('pairing refused: wrong or expired code');
          res.statusCode = HttpStatus.forbidden;
        } else {
          paired = PairedDevice(
              deviceId: body['id'] as String,
              name: body['name'] as String,
              certPem: body['cert'] as String,
              host: remote.address,
              port: body['port'] as int? ?? 0,
              token: token.value);
          if (!isHexSha256(paired.fingerprint)) {
            throw const FormatException('bad certificate');
          }
          if (!isValidPeerId(paired.deviceId, ownId: deviceId)) {
            throw const FormatException('bad device id');
          }
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({
            'id': deviceId,
            'name': deviceName,
            'cert': credentials.certPem,
            'port': mainPort(),
          }));
        }
      }
    } on Object catch (e) {
      _log.warning('pairing request rejected: ${e.runtimeType}');
      paired = null;
      res.statusCode = HttpStatus.badRequest;
    }
    await res.close();
    // The window closes once the code has been used, or wrongly tried too
    // often; a wrong attempt before that leaves it open for the real device.
    final current = _token;
    if (paired != null || (current != null && !current.isUsable)) {
      final d = _done;
      if (d != null && !d.isCompleted) d.complete(paired);
      unawaited(close());
    }
  }
}

/// The request body, refusing anything over 64 KiB.
Future<List<int>> _readLimited(Stream<List<int>> s) async {
  final out = <int>[];
  await for (final chunk in s) {
    out.addAll(chunk);
    if (out.length > 64 * 1024) {
      throw const FormatException('pairing request too large');
    }
  }
  return out;
}

/// Whether [id], the device id another device claims while pairing, can be
/// recorded on the device whose own id is [ownId]: not empty, not too long,
/// and not [ownId] (a device pairing as this one would take over its rows).
/// An id already paired with another certificate is fine: [savePairing]
/// revokes the old one.
bool isValidPeerId(String id, {required String ownId}) =>
    id.trim().isNotEmpty && id.length <= 200 && id != ownId;

class PairingException implements Exception {
  PairingException(this.message);
  final String message;
  @override
  String toString() => 'PairingException: $message';
}

/// The joiner side: connects to [payload]'s host, pinning its fingerprint,
/// and exchanges certificates.
Future<PairedDevice> joinPairing(
  PairingPayload payload, {
  required DeviceCredentials credentials,
  required String deviceId,
  required String deviceName,
  required int mainPort,
}) async {
  // The code's address, then the host's others: a PC has several (WSL,
  // Hyper-V, a VPN…), and only one may be reachable from here.
  Object? last;
  StackTrace? lastTrace;
  for (final host in [payload.host, ...payload.alternates]) {
    try {
      return await _joinAt(host, payload,
          credentials: credentials,
          deviceId: deviceId,
          deviceName: deviceName,
          mainPort: mainPort);
    } on PairingException {
      rethrow;
    } on Object catch (e, st) {
      _log.info('pairing: $host:${payload.port} not reachable: $e');
      last = e;
      lastTrace = st;
    }
  }
  Error.throwWithStackTrace(last!, lastTrace!);
}

Future<PairedDevice> _joinAt(
  String address,
  PairingPayload payload, {
  required DeviceCredentials credentials,
  required String deviceId,
  required String deviceName,
  required int mainPort,
}) async {
  final client = HttpClient(context: credentials.securityContext())
    ..connectionTimeout = const Duration(seconds: 5)
    ..badCertificateCallback = (cert, h, p) =>
        DeviceCredentials.fingerprintOf(cert.der) == payload.fingerprint;
  try {
    final req = await client.postUrl(Uri(
        scheme: 'https', host: address, port: payload.port, path: '/pair'));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({
      'token': payload.token,
      'id': deviceId,
      'name': deviceName,
      'cert': credentials.certPem,
      'port': mainPort,
    }));
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await utf8.decodeStream(res);
    if (res.statusCode != HttpStatus.ok) {
      throw PairingException(res.statusCode == HttpStatus.forbidden
          ? 'The code was wrong or has expired'
          : 'Pairing failed (HTTP ${res.statusCode})');
    }
    final j = jsonDecode(body) as Map<String, dynamic>;
    final host = PairedDevice(
        deviceId: j['id'] as String,
        name: j['name'] as String,
        certPem: j['cert'] as String,
        host: address,
        port: j['port'] as int? ?? 0,
        token: payload.token);
    if (host.fingerprint != payload.fingerprint ||
        (payload.deviceId.isNotEmpty && host.deviceId != payload.deviceId) ||
        !isValidPeerId(host.deviceId, ownId: deviceId)) {
      throw PairingException('The other device is not the one in the code');
    }
    return host;
  } on HandshakeException {
    throw PairingException('The other device is not the one in the code');
  } finally {
    client.close(force: true);
  }
}

/// Records a finished pairing on this device: `peers` row, trusted-set entry
/// (which then syncs to the rest of the group), activity log, and a reload
/// of the sync server's trust store.
Future<void> savePairing(
  PairedDevice device, {
  required PeerRepository peers,
  required LibraryRepository repo,
  required PeerServer server,
}) async {
  if (!isValidPeerId(device.deviceId, ownId: repo.deviceId)) {
    throw PairingException('The other device sent a bad device id');
  }
  await peers.savePeer(
      deviceId: device.deviceId,
      name: device.name,
      certDer: Der.fromPem(device.certPem),
      certFingerprint: device.fingerprint);
  if (device.port > 0) {
    await peers.markSeen(device.deviceId, '${device.host}:${device.port}');
  }
  // Paired again in person with a new certificate (it lost its identity)
  // while still trusted with the old one: the old one is revoked for the
  // whole group, then the new one trusted, so no device keeps accepting the
  // old key and none mistakes the new one for a silent swap.
  final active = [
    for (final t in await repo.activeTrustedDevices())
      if (t.deviceId == device.deviceId) t,
  ];
  if (active.isNotEmpty &&
      active.first.certFingerprint != device.fingerprint) {
    await repo.revokeDevice(device.deviceId);
  }
  await repo.trustDevice(
      deviceId: device.deviceId,
      certFingerprint: device.fingerprint,
      name: device.name);
  // Paired again after being unpaired: sync with it resumes.
  if ((await peers.peer(device.deviceId))?.pausedReason ==
      PauseReason.revoked) {
    await peers.resume(device.deviceId);
  }
  await peers.log(SyncLogKind.paired, 'Paired with ${device.name}',
      peerId: device.deviceId);
  await server.reloadTrust();
  _log.info('paired with ${device.name}');
}
