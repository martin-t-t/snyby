import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/sync/credentials.dart';

/// Server that requires a pinned client certificate, as PeerServer will.
Future<HttpServer> _server(DeviceCredentials me, List<DeviceCredentials> peers,
    {void Function(String? fp)? onClient}) async {
  final pinned = {for (final p in peers) p.fingerprint};
  final server = await HttpServer.bindSecure(
    InternetAddress.loopbackIPv4,
    0,
    me.securityContext(trustedCertPems: [for (final p in peers) p.certPem]),
    requestClientCertificate: true,
  );
  server.listen((req) async {
    final cert = req.certificate;
    final fp = cert == null ? null : DeviceCredentials.fingerprintOf(cert.der);
    onClient?.call(fp);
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
    expect(() => a.securityContext(trustedCertPems: [b.certPem]),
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
    final c1 = confirmationCode(a.fingerprint, b.fingerprint);
    expect(c1, matches(RegExp(r'^\d{6}$')));
    expect(confirmationCode(b.fingerprint, a.fingerprint), c1);
    expect(confirmationCode(a.fingerprint, stranger.fingerprint), isNot(c1));
  });

  test('credentials are created once and reloaded', () async {
    final store = MemoryKeyStore();
    final first = await loadOrCreateCredentials(store, 'dev');
    final second = await loadOrCreateCredentials(store, 'dev');
    expect(second.fingerprint, first.fingerprint);
  });
}
