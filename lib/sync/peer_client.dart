import 'dart:convert';
import 'dart:io';

import 'change_codec.dart';
import 'credentials.dart';

class PeerException implements Exception {
  PeerException(this.message);
  final String message;
  @override
  String toString() => 'PeerException: $message';
}

/// What [SyncService] needs from a connection to one peer (faked in tests).
abstract class PeerLink {
  Future<ChangePage> fetchChanges(int after, {int? nowMillis});
  Future<void> downloadFile(String hash, File dest);

  /// Whether the peer has a copy of the content [hash].
  Future<bool> hasFile(String hash);

  /// Tells the peer this device has new changes.
  Future<void> nudge();
  void close();
}

/// HTTPS client to one paired device's [PeerServer]. Presents this device's
/// certificate and accepts only the server certificate pinned at pairing.
class PeerClient implements PeerLink {
  PeerClient({
    required DeviceCredentials credentials,
    required this.host,
    required this.port,
    required this.peerFingerprint,
    this.connectTimeout = const Duration(seconds: 5),
    this.idleTimeout = const Duration(seconds: 30),
  }) : _http = HttpClient(context: credentials.securityContext()) {
    _http
      ..connectionTimeout = connectTimeout
      ..idleTimeout = idleTimeout
      ..badCertificateCallback = (cert, h, p) =>
          DeviceCredentials.fingerprintOf(cert.der) == peerFingerprint;
  }

  final String host;
  final int port;
  final String peerFingerprint;
  final Duration connectTimeout;

  /// Longest wait for the next bytes of a response.
  final Duration idleTimeout;

  final HttpClient _http;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'https', host: host, port: port, path: path,
          queryParameters: query);

  @override
  Future<void> nudge() async {
    final req = await _http.postUrl(_uri('/nudge'));
    final res = await req.close().timeout(idleTimeout);
    await res.drain<void>();
    if (res.statusCode != HttpStatus.noContent) {
      throw PeerException('POST /nudge: HTTP ${res.statusCode}');
    }
  }

  /// One page of the peer's change log after [after], decoded and validated.
  @override
  Future<ChangePage> fetchChanges(int after, {int? nowMillis}) async {
    final req = await _http.getUrl(_uri('/changes', {'after': '$after'}));
    final res = await req.close().timeout(idleTimeout);
    final body = await utf8.decodeStream(res.timeout(idleTimeout));
    if (res.statusCode != HttpStatus.ok) {
      throw PeerException('GET /changes: HTTP ${res.statusCode}');
    }
    return ChangeCodec.decodePage(body,
        nowMillis: nowMillis ?? DateTime.now().millisecondsSinceEpoch);
  }

  /// Downloads the content [hash] into [dest]. If [dest] already holds the
  /// first bytes (an interrupted download), asks only for the rest.
  @override
  Future<void> downloadFile(String hash, File dest) async {
    final have = await dest.exists() ? await dest.length() : 0;
    final req = await _http.getUrl(_uri('/files/$hash'));
    if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
    final res = await req.close().timeout(idleTimeout);
    final FileMode mode;
    switch (res.statusCode) {
      case HttpStatus.partialContent:
        mode = FileMode.append;
      case HttpStatus.ok:
        mode = FileMode.write; // server ignored the range: start over
      case HttpStatus.requestedRangeNotSatisfiable:
        // Our partial file is as long as theirs (or longer): let the hash
        // check decide.
        await res.drain<void>();
        return;
      default:
        await res.drain<void>();
        throw PeerException('GET /files/$hash: HTTP ${res.statusCode}');
    }
    final sink = dest.openWrite(mode: mode);
    try {
      await sink.addStream(res.timeout(idleTimeout));
    } finally {
      await sink.close();
    }
  }

  @override
  Future<bool> hasFile(String hash) async {
    final req = await _http.headUrl(_uri('/files/$hash'));
    final res = await req.close().timeout(idleTimeout);
    await res.drain<void>();
    switch (res.statusCode) {
      case HttpStatus.ok:
        return true;
      case HttpStatus.notFound:
        return false;
      default:
        throw PeerException('HEAD /files/$hash: HTTP ${res.statusCode}');
    }
  }

  @override
  void close() => _http.close(force: true);
}

/// Connects to [host]:[port] and returns which of [fingerprints] its server
/// certificate has, or null if none (used for addresses typed by the user).
Future<String?> identifyPeer({
  required DeviceCredentials credentials,
  required String host,
  required int port,
  required Set<String> fingerprints,
}) async {
  String? matched;
  final http = HttpClient(context: credentials.securityContext())
    ..connectionTimeout = const Duration(seconds: 5)
    ..badCertificateCallback = (cert, h, p) {
      final fp = DeviceCredentials.fingerprintOf(cert.der);
      if (!fingerprints.contains(fp)) return false;
      matched = fp;
      return true;
    };
  try {
    final req = await http.postUrl(
        Uri(scheme: 'https', host: host, port: port, path: '/nudge'));
    final res = await req.close().timeout(const Duration(seconds: 10));
    await res.drain<void>();
    return res.statusCode == HttpStatus.noContent ? matched : null;
  } on Object {
    return null;
  } finally {
    http.close(force: true);
  }
}
