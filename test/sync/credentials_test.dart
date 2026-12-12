import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/sync/credentials.dart';

/// Server that requires a pinned client certificate, as PeerServer will.
Future<HttpServer> _server(DeviceCredentials me, List<DeviceCredentials> peers,
    {void Function(String? fp)? onClient,
    void Function(X509Certificate cert)? onCert}) async {
  final pinned = {for (final p in peers) p.fingerprint};
  final server = await HttpServer.bindSecure(
    InternetAddress.loopbackIPv4,
    0,
    me.securityContext(trustedCertsDer: [for (final p in peers) p.certDer]),
    requestClientCertificate: true,
  );
  server.listen((req) async {
    final cert = req.certificate;
    final fp = cert == null ? null : DeviceCredentials.fingerprintOf(cert.der);
    onClient?.call(fp);
    if (cert != null) onCert?.call(cert);
    if (fp == null || !pinned.contains(fp)) {
      req.response.statusCode = HttpStatus.forbidden;
    } else {
      req.response.write(jsonEncode({'ok': true, 'client': fp}));
    }
    await req.response.close();
  });
  return server;
}

/// Client that presents [me] and accepts only [serverFp].
HttpClient _client(DeviceCredentials? me, String serverFp) {
  final ctx = me?.securityContext() ?? SecurityContext(withTrustedRoots: false);
  return HttpClient(context: ctx)
    ..connectionTimeout = const Duration(seconds: 5)
    ..badCertificateCallback = (cert, host, port) =>
        DeviceCredentials.fingerprintOf(cert.der) == serverFp;
}

Future<(int, String)> _get(HttpClient c, int port) async {
  final req = await c.getUrl(Uri.parse('https://127.0.0.1:$port/ping'));
  final res = await req.close();
  return (res.statusCode, await utf8.decodeStream(res));
}

void main() {
  late DeviceCredentials a;
  late DeviceCredentials b;
  late DeviceCredentials stranger;

  setUpAll(() {
    a = DeviceCredentials.generate('device-a');
    b = DeviceCredentials.generate('device-b');
    stranger = DeviceCredentials.generate('device-x');
  });

  test('fingerprint is 64 lowercase hex chars and stable', () {
    expect(a.fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
    final again = DeviceCredentials(certPem: a.certPem, keyPem: a.keyPem);
    expect(again.fingerprint, a.fingerprint);
    expect(a.fingerprint, isNot(b.fingerprint));
  });

  test('dart:io accepts the generated certificate and key', () {
    expect(() => a.securityContext(trustedCertsDer: [b.certDer]),
        returnsNormally);
  });

  test('paired devices talk over mutual TLS with pinned certificates',
      () async {
    String? seen;
    final server = await _server(a, [b], onClient: (fp) => seen = fp);
    final client = _client(b, a.fingerprint);
    try {
      final (status, body) = await _get(client, server.port);
      expect(status, 200);
      expect(jsonDecode(body)['client'], b.fingerprint);
      expect(seen, b.fingerprint);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('an unpaired client certificate is refused', () async {
    final seen = <String?>[];
    final server = await _server(a, [b], onClient: seen.add);
    final client = _client(stranger, a.fingerprint);
    try {
      int? status;
      try {
        status = (await _get(client, server.port)).$1;
      } on Object {
        status = null; // handshake rejected: also a refusal
      }
      expect(status == null || status == HttpStatus.forbidden, isTrue,
          reason: 'got status $status, server saw $seen');
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('a client without a certificate is refused', () async {
    final server = await _server(a, [b]);
    final client = _client(null, a.fingerprint);
    try {
      int? status;
      try {
        status = (await _get(client, server.port)).$1;
      } on Object {
        status = null;
      }
      expect(status == null || status == HttpStatus.forbidden, isTrue);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('the client refuses a server whose fingerprint is not pinned',
      () async {
    final server = await _server(a, [b]);
    final client = _client(b, stranger.fingerprint);
    try {
      await expectLater(_get(client, server.port), throwsA(anything));
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('confirmation code is 6 digits and order-independent', () {
    const token = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final c1 = confirmationCode(a.fingerprint, b.fingerprint, token);
    expect(c1, matches(RegExp(r'^\d{6}$')));
    expect(confirmationCode(b.fingerprint, a.fingerprint, token), c1);
    expect(confirmationCode(a.fingerprint, stranger.fingerprint, token),
        isNot(c1));
  });

  test('confirmation code changes with each pairing (its token)', () {
    // Not worked out ahead of time from the two certificates alone.
    final codes = {
      for (var i = 0; i < 20; i++)
        confirmationCode(a.fingerprint, b.fingerprint, 'TOKEN$i'),
    };
    expect(codes.length, greaterThan(15));
  });

  test('the certificate names the device and lasts 20 years', () async {
    X509Certificate? seen;
    final server = await _server(a, [b], onCert: (c) => seen = c);
    final client = _client(b, a.fingerprint);
    try {
      await _get(client, server.port);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
    expect(seen!.subject, contains('CN=device-b'));
    final years = seen!.endValidity.difference(seen!.startValidity).inDays / 365.25;
    expect(years, closeTo(20, 0.1));
    expect(seen!.startValidity.isBefore(DateTime.now()), isTrue);
  });

  test('base32 fingerprint round-trips and tolerates typing', () {
    final b32 = fingerprintToBase32(a.fingerprint);
    expect(b32, matches(RegExp(r'^[A-Z2-7]{52}$')));
    expect(fingerprintFromBase32(b32), a.fingerprint);
    final typed = b32.toLowerCase().replaceAllMapped(
        RegExp(r'.{4}'), (m) => '${m[0]}-');
    expect(fingerprintFromBase32(typed), a.fingerprint);
    expect(fingerprintFromBase32(b32.substring(1)), isNull);
    expect(fingerprintFromBase32('${b32.substring(1)}1'), isNull);
  });

  group('loadOrCreateCredentials', () {
    late Directory dir;
    late File certFile;
    late MemoryKeyStore keys;
    final warnings = <String>[];

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('snyby_cred_');
      certFile = File('${dir.path}/device_cert.pem');
      keys = MemoryKeyStore();
      warnings.clear();
    });
    tearDown(() => dir.delete(recursive: true));

    Future<DeviceCredentials> load() => loadOrCreateCredentials(
        keys: keys,
        certFile: certFile,
        deviceId: 'dev',
        onWarning: warnings.add);

    test('first launch stores the key securely and the cert as a file',
        () async {
      final first = await load();
      expect(keys.values.values.single, first.keyPem);
      expect(keys.values.values.single, contains('PRIVATE KEY'));
      expect(await certFile.readAsString(), first.certPem);
      expect(first.certPem, isNot(contains('PRIVATE KEY')));
      final second = await load();
      expect(second.fingerprint, first.fingerprint);
      expect(warnings, isEmpty);
    });

    test('a lost private key regenerates both and warns', () async {
      final first = await load();
      keys.values.clear();
      final second = await load();
      expect(second.fingerprint, isNot(first.fingerprint));
      expect(await certFile.readAsString(), second.certPem);
      expect(warnings.single, contains('pair again'));
    });

    test('a lost certificate regenerates both and warns', () async {
      final first = await load();
      await certFile.delete();
      final second = await load();
      expect(second.fingerprint, isNot(first.fingerprint));
      expect(keys.values.values.single, second.keyPem);
      expect(warnings, hasLength(1));
    });
  });
}
