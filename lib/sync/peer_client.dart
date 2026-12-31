import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'change_codec.dart';
import 'credentials.dart';
import 'sync_domain.dart';

class PeerException implements Exception {
  PeerException(this.message);
  final String message;
  @override
  String toString() => 'PeerException: $message';
}

/// The peer doesn't know this device: the pairing was never confirmed
/// there (or it was unpaired there).
class NotPairedThereException extends PeerException {
  NotPairedThereException() : super('that device does not know this one');
}

/// The peer has the asked sync ([domain]) turned off (after 0.7.9).
class DomainOffException extends PeerException {
  DomainOffException(this.domain)
      : super('${domain.label} sync is off on that device');
  final SyncDomain domain;
}

/// The peer's SnyBy does not know the asked sync ([domain]): it is older.
class DomainUnknownException extends PeerException {
  DomainUnknownException(this.domain)
      : super('that device has no ${domain.label} sync yet');
  final SyncDomain domain;
}

/// Largest change page accepted from a peer. A full page of 500 rows is
/// usually well under 1 MiB, and a server stops a page at about
/// [kChangePageTargetBytes] of payload.
const kMaxChangePageBytes = 8 * 1024 * 1024;

/// Largest file accepted from a peer when its size is not known.
const kMaxPeerFileBytes = 4 * 1024 * 1024 * 1024;

/// Largest episode copied from a peer (0.7.8).
const kMaxEpisodeBytes = 40 * 1024 * 1024 * 1024;

/// Bytes received so far, and the whole size when known.
typedef CopyProgress = void Function(int received, int? total);

/// What [SyncService] needs from a connection to one peer (faked in tests).
abstract class PeerLink {
  /// One page of the peer's change log after [after]: of the [domain] sync
  /// only (after 0.7.9), or every row without it. A peer on 0.7.9 or older ignores
  /// [domain] and sends every row ([ChangePage.domain] null). Throws
  /// [DomainOffException] when that sync is off there, and
  /// [DomainUnknownException] when its SnyBy is older than that sync.
  Future<ChangePage> fetchChanges(int after,
      {SyncDomain? domain, int? nowMillis});

  /// Downloads (or resumes) the content [hash] into [dest]. A file growing
  /// past [maxBytes] (default [kMaxPeerFileBytes]) is deleted and the
  /// download fails.
  Future<void> downloadFile(String hash, File dest, {int? maxBytes});

  /// Downloads (or resumes) the peer's own file of an anime episode into
  /// [dest] (0.7.8).
  Future<void> downloadEpisode(int mediaId, int episode, File dest,
      {CopyProgress? onProgress});

  /// Whether the peer has a copy of the content [hash].
  Future<bool> hasFile(String hash);

  /// Tells the peer this device has new changes (of the [domain] sync).
  Future<void> nudge({SyncDomain? domain});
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
    this.maxPageBytes = kMaxChangePageBytes,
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

  /// Largest `GET /changes` body accepted.
  final int maxPageBytes;

  final HttpClient _http;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'https', host: host, port: port, path: path,
          queryParameters: query);

  @override
  Future<void> nudge({SyncDomain? domain}) async {
    final req = await _http.postUrl(_uri(
        '/nudge', domain == null ? null : {'domain': domain.wire}));
    final res = await req.close().timeout(idleTimeout);
    await res.drain<void>();
    if (res.statusCode != HttpStatus.noContent) {
      throw PeerException('POST /nudge: HTTP ${res.statusCode}');
    }
  }

  /// One page of the peer's change log after [after], decoded and validated.
  @override
  Future<ChangePage> fetchChanges(int after,
      {SyncDomain? domain, int? nowMillis}) async {
    final req = await _http.getUrl(_uri('/changes', {
      'after': '$after',
      if (domain != null) 'domain': domain.wire,
    }));
    final res = await req.close().timeout(idleTimeout);
    if (res.statusCode == HttpStatus.conflict && domain != null) {
      await res.drain<void>();
      throw DomainOffException(domain);
    }
    // What a device answers about a sync it has never heard of.
    if (res.statusCode == HttpStatus.badRequest && domain == SyncDomain.tv) {
      await res.drain<void>();
      throw DomainUnknownException(domain!);
    }
    if (res.statusCode == HttpStatus.forbidden) {
      await res.drain<void>();
      throw NotPairedThereException();
    }
    if (res.statusCode != HttpStatus.ok) {
      await res.drain<void>();
      throw PeerException('GET /changes: HTTP ${res.statusCode}');
    }
    if (res.contentLength > maxPageBytes) {
      await res.listen(null).cancel();
      throw PeerException('GET /changes: page too large');
    }
    // Kept as the received chunks, joined once: no list of boxed ints.
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(idleTimeout)) {
      if (bytes.length + chunk.length > maxPageBytes) {
        throw PeerException('GET /changes: page too large');
      }
      bytes.add(chunk);
    }
    final body = utf8.decode(bytes.takeBytes());
    return ChangeCodec.decodePage(body,
        nowMillis: nowMillis ?? DateTime.now().millisecondsSinceEpoch);
  }

  /// Downloads the content [hash] into [dest]. If [dest] already holds the
  /// first bytes (an interrupted download), asks only for the rest.
  @override
  Future<void> downloadFile(String hash, File dest, {int? maxBytes}) =>
      _download('/files/$hash', dest, maxBytes ?? kMaxPeerFileBytes);

  @override
  Future<void> downloadEpisode(int mediaId, int episode, File dest,
          {CopyProgress? onProgress}) =>
      _download('/episodes/$mediaId/$episode', dest, kMaxEpisodeBytes,
          onProgress: onProgress);

  Future<void> _download(String path, File dest, int limit,
      {CopyProgress? onProgress}) async {
    var have = await dest.exists() ? await dest.length() : 0;
    if (have > limit) {
      await dest.delete();
      have = 0;
    }
    final req = await _http.getUrl(_uri(path));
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
        throw PeerException('GET $path: HTTP ${res.statusCode}');
    }
    var size = mode == FileMode.append ? have : 0;
    if (res.contentLength >= 0 && size + res.contentLength > limit) {
      await res.listen(null).cancel();
      throw PeerException('GET $path: larger than expected');
    }
    final total = res.contentLength >= 0 ? size + res.contentLength : null;
    onProgress?.call(size, total);
    final sink = dest.openWrite(mode: mode);
    var tooLarge = false;
    try {
      await for (final chunk in res.timeout(idleTimeout)) {
        size += chunk.length;
        if (size > limit) {
          tooLarge = true;
          throw PeerException('GET $path: larger than expected');
        }
        sink.add(chunk);
        onProgress?.call(size, total);
      }
    } finally {
      await sink.close();
      if (tooLarge) await dest.delete();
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
