import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/core/logging.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/peer_repository.dart';
import 'package:snyby/sync/credentials.dart';
import 'package:snyby/sync/pairing.dart';
import 'package:snyby/sync/peer_server.dart';

class Side {
  Side(this.id, this.creds) {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock(id), deviceId: id);
    peers = PeerRepository(db);
    server = PeerServer(
        db: db,
        credentials: creds,
        resolvePath: (_) async => null,
        address: InternetAddress.loopbackIPv4);
  }

  final String id;
  final DeviceCredentials creds;
  late final AppDatabase db;
  late final LibraryRepository repo;
  late final PeerRepository peers;
  late final PeerServer server;

  Future<void> dispose() async {
    await server.stop();
    await db.close();
  }
}

void main() {
  late DeviceCredentials credsA;
  late DeviceCredentials credsB;
  setUpAll(() {
    credsA = DeviceCredentials.generate('dev-a');
    credsB = DeviceCredentials.generate('dev-b');
  });

  group('payload', () {
    final payload = PairingPayload(
        deviceId: 'dev-a',
        fingerprint: 'ab' * 32,
        host: '192.168.1.20',
        port: 54321,
        token: PairingToken().value);

    test('QR URI round-trips', () {
      final uri = payload.toUri();
      expect(uri, startsWith('snyby://pair?'));
      final back = PairingPayload.parseUri(uri)!;
      expect(back.deviceId, 'dev-a');
      expect(back.fingerprint, payload.fingerprint);
      expect(back.host, '192.168.1.20');
      expect(back.port, 54321);
      expect(back.token, payload.token);
    });

    test("the QR code carries the host's other addresses", () {
      final more = PairingPayload(
          deviceId: 'dev-a',
          fingerprint: payload.fingerprint,
          host: '192.168.1.20',
          port: 54321,
          token: payload.token,
          alternates: ['10.0.0.5', '172.22.176.1']);
      final back = PairingPayload.parseUri(more.toUri())!;
      expect(back.host, '192.168.1.20');
      expect(back.alternates, ['10.0.0.5', '172.22.176.1']);
      // An older code has none.
      expect(PairingPayload.parseUri(payload.toUri())!.alternates, isEmpty);
    });

    test('IPv6 hosts survive both forms', () {
      final v6 = PairingPayload(
          deviceId: 'dev-a',
          fingerprint: payload.fingerprint,
          host: 'fe80::1',
          port: 4000,
          token: payload.token);
      expect(PairingPayload.parseUri(v6.toUri())!.host, 'fe80::1');
      expect(PairingPayload.parseTyped(v6.toTypedCode())!.port, 4000);
    });

    test('typed code: grouped, tolerant, round-trips', () {
      final typed = payload.toTypedCode();
      final lines = typed.split('\n');
      expect(lines, hasLength(3));
      expect(lines[0], matches(RegExp(r'^([A-Z2-7]{4}-){12}[A-Z2-7]{4}$')));
      expect(lines[1], '192.168.1.20:54321');
      expect(lines[2], matches(RegExp(r'^([A-Z2-7]{4}-){6}[A-Z2-7]{2}$')));
      final back = PairingPayload.parseTyped(typed.toLowerCase())!;
      expect(back.fingerprint, payload.fingerprint);
      expect(back.token, payload.token);
      expect(back.deviceId, isEmpty); // learnt from the reply
    });

    test('rejects malformed codes', () {
      for (final bad in [
        'https://pair?d=x',
        'snyby://pair?d=a&f=abc&h=1.2.3.4:5&t=${payload.token}',
        'snyby://pair?d=a&f=${'a' * 64}&h=1.2.3.4&t=${payload.token}',
        'snyby://pair?d=a&f=${'a' * 64}&h=1.2.3.4:5&t=SHORT',
        'snyby://pair?d=a&f=${'a' * 64}&h=host.lan:5&t=${payload.token}',
      ]) {
        expect(PairingPayload.parseUri(bad), isNull, reason: bad);
      }
      expect(PairingPayload.parseTyped('ABCD 1.2.3.4:5'), isNull);
    });
  });

  group('token', () {
    test('is 128 random bits, base32', () {
      final t = PairingToken().value;
      expect(t, matches(RegExp(r'^[A-Z2-7]{26}$')));
      expect(PairingToken().value, isNot(t));
    });

    test('is single-use', () {
      final t = PairingToken();
      expect(t.consume(t.value), isTrue);
      expect(t.consume(t.value), isFalse);
    });

    test('a wrong attempt is refused but leaves it usable', () {
      final t = PairingToken();
      for (var i = 0; i < kPairingMaxWrongAttempts - 1; i++) {
        expect(t.consume('A' * 26), isFalse);
      }
      expect(t.isUsable, isTrue);
      expect(t.consume(t.value), isTrue);
      expect(t.consume(t.value), isFalse);
    });

    test('is voided by too many wrong attempts', () {
      final t = PairingToken();
      for (var i = 0; i < kPairingMaxWrongAttempts; i++) {
        expect(t.consume('A' * 26), isFalse);
      }
      expect(t.isUsable, isFalse);
      expect(t.consume(t.value), isFalse);
    });

    test('expires after 2 minutes', () {
      var now = DateTime(2026, 12, 8, 10);
      final t = PairingToken(clock: () => now);
      now = now.add(const Duration(minutes: 2, seconds: 1));
      expect(t.isUsable, isFalse);
      expect(t.consume(t.value), isFalse);
    });
  });

  test('confirmation code is the same on both sides', () {
    const t = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    expect(confirmationCode(credsA.fingerprint, credsB.fingerprint, t),
        confirmationCode(credsB.fingerprint, credsA.fingerprint, t));
  });

  test('a claimed device id must be set and not our own', () {
    expect(isValidPeerId('dev-b', ownId: 'dev-a'), isTrue);
    expect(isValidPeerId('', ownId: 'dev-a'), isFalse);
    expect(isValidPeerId('  ', ownId: 'dev-a'), isFalse);
    expect(isValidPeerId('dev-a', ownId: 'dev-a'), isFalse);
    expect(isValidPeerId('x' * 201, ownId: 'dev-a'), isFalse);
  });

  group('over the network', () {
    late Side a;
    late Side b;
    late PairingHost host;

    setUp(() {
      a = Side('dev-a', credsA);
      b = Side('dev-b', credsB);
      host = PairingHost(
          credentials: credsA,
          deviceId: 'dev-a',
          deviceName: 'Office PC',
          mainPort: () => 4443,
          address: InternetAddress.loopbackIPv4);
    });
    tearDown(() async {
      await host.close();
      await a.dispose();
      await b.dispose();
    });

    Future<PairedDevice> join(PairingPayload p, {String id = 'dev-b'}) =>
        joinPairing(p,
            credentials: credsB,
            deviceId: id,
            deviceName: 'iPhone',
            mainPort: 5553);

    test('both sides show the same code, which depends on the token',
        () async {
      final payload = await host.open(advertisedHost: '127.0.0.1');
      final gotA = await join(payload);
      final gotB = (await host.result)!;
      expect(gotA.token, payload.token);
      expect(gotB.token, payload.token);
      final onB = confirmationCode(
          credsB.fingerprint, gotA.fingerprint, gotA.token);
      final onA = confirmationCode(
          credsA.fingerprint, gotB.fingerprint, gotB.token);
      expect(onA, onB);
      expect(confirmationCode(credsA.fingerprint, credsB.fingerprint, ''),
          isNot(onA));
    });

    test("a joiner claiming the host's id or none is refused", () async {
      for (final id in ['dev-a', '']) {
        final payload = await host.open(advertisedHost: '127.0.0.1');
        await expectLater(
            join(payload, id: id), throwsA(isA<PairingException>()));
        expect(await host.result, isNull, reason: id);
      }
    });

    test("a host claiming the joiner's own id is refused", () async {
      // A host that does not check, and answers with the joiner's id.
      final fake = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4, 0, credsA.securityContext());
      addTearDown(() => fake.close(force: true));
      fake.listen((req) async {
        await req.drain<void>();
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'id': 'dev-b',
          'name': 'Fake',
          'cert': credsA.certPem,
          'port': 4443,
        }));
        await req.response.close();
      });
      // A typed code carries no device id: only the reply names it.
      final payload = PairingPayload(
          deviceId: '',
          fingerprint: credsA.fingerprint,
          host: '127.0.0.1',
          port: fake.port,
          token: PairingToken().value);
      await expectLater(join(payload), throwsA(isA<PairingException>()));
    });

    test('savePairing refuses our own id or an empty one', () async {
      for (final id in ['dev-a', '']) {
        await expectLater(
            savePairing(
                PairedDevice(
                    deviceId: id,
                    name: 'X',
                    certPem: credsB.certPem,
                    host: '127.0.0.1',
                    port: 0),
                peers: a.peers,
                repo: a.repo,
                server: a.server),
            throwsA(isA<PairingException>()));
      }
      expect(await a.db.select(a.db.peers).get(), isEmpty);
      expect(await a.db.select(a.db.trustedDevices).get(), isEmpty);
    });

    test('both sides end up paired and trusting each other', () async {
      final payload = await host.open(advertisedHost: '127.0.0.1');
      final gotA = await join(payload);
      final gotB = (await host.result)!;
      expect(host.isOpen, isFalse); // one attempt per window

      expect(gotA.deviceId, 'dev-a');
      expect(gotA.name, 'Office PC');
      expect(gotA.fingerprint, credsA.fingerprint);
      expect(gotA.port, 4443);
      expect(gotB.deviceId, 'dev-b');
      expect(gotB.fingerprint, credsB.fingerprint);
      expect(gotB.port, 5553);

      await savePairing(gotB, peers: a.peers, repo: a.repo, server: a.server);
      await savePairing(gotA, peers: b.peers, repo: b.repo, server: b.server);
      expect((await a.peers.peer('dev-b'))!.certFingerprint, credsB.fingerprint);
      expect((await b.peers.peer('dev-a'))!.lastHost, '127.0.0.1:4443');
      expect(await a.repo.isTrusted('dev-b', credsB.fingerprint), isTrue);
      expect(await b.repo.isTrusted('dev-a', credsA.fingerprint), isTrue);
      expect(a.server.isListening, isTrue);
      expect(b.server.isListening, isTrue);
    });

    test("the code's address can't be reached: its others are tried",
        () async {
      // The host listens on 127.0.0.1 only: 127.0.0.2 refuses.
      final payload = await host.open(
          advertisedHost: '127.0.0.2', alternates: ['127.0.0.1']);
      expect(payload.alternates, ['127.0.0.1']);
      final got = await join(payload);
      expect(got.deviceId, 'dev-a');
      expect(got.host, '127.0.0.1');
    });

    test('a wrong token is refused; the real device can still pair',
        () async {
      final payload = await host.open(advertisedHost: '127.0.0.1');
      final wrong = PairingPayload(
          deviceId: payload.deviceId,
          fingerprint: payload.fingerprint,
          host: payload.host,
          port: payload.port,
          token: 'A' * 26);
      await expectLater(join(wrong), throwsA(isA<PairingException>()));
      expect(host.isOpen, isTrue);
      final got = await join(payload);
      expect(got.deviceId, 'dev-a');
      expect((await host.result)!.deviceId, 'dev-b');
      expect(host.isOpen, isFalse);
    });

    test('too many wrong tokens close the window', () async {
      final payload = await host.open(advertisedHost: '127.0.0.1');
      final wrong = PairingPayload(
          deviceId: payload.deviceId,
          fingerprint: payload.fingerprint,
          host: payload.host,
          port: payload.port,
          token: 'A' * 26);
      for (var i = 0; i < kPairingMaxWrongAttempts; i++) {
        await expectLater(join(wrong), throwsA(isA<PairingException>()));
      }
      expect(await host.result, isNull);
      expect(host.isOpen, isFalse);
      // The real token is useless now.
      await expectLater(join(payload), throwsA(anything));
    });

    test('a host whose certificate differs from the code is refused',
        () async {
      final payload = await host.open(advertisedHost: '127.0.0.1');
      final spoofed = PairingPayload(
          deviceId: payload.deviceId,
          fingerprint: credsB.fingerprint,
          host: payload.host,
          port: payload.port,
          token: payload.token);
      await expectLater(join(spoofed), throwsA(isA<PairingException>()));
      // The handshake failed before the token was sent: still usable.
      expect(host.isOpen, isTrue);
      await join(payload);
    });

    test('log lines never carry the token or the pairing URI', () async {
      final lines = <String>[];
      Logger.root.level = Level.ALL;
      final sub = Logger.root.onRecord.listen((r) => lines.add(r.message));
      addTearDown(sub.cancel);

      final payload = await host.open(advertisedHost: '127.0.0.1');
      final wrong = PairingPayload(
          deviceId: payload.deviceId,
          fingerprint: payload.fingerprint,
          host: payload.host,
          port: payload.port,
          token: 'B' * 26);
      await expectLater(join(wrong), throwsA(anything));
      final p2 = await host.open(advertisedHost: '127.0.0.1');
      final got = await join(p2);
      await savePairing(got, peers: b.peers, repo: b.repo, server: b.server);

      expect(lines, isNotEmpty);
      for (final l in lines) {
        expect(l, isNot(contains(payload.token)));
        expect(l, isNot(contains(p2.token)));
        expect(l, isNot(contains('snyby://')));
      }
      // And the M1 log redaction hides them if a URI is ever logged.
      final r = redact('scanned ${p2.toUri()}');
      expect(r, isNot(contains(p2.token)));
      expect(r, isNot(contains(p2.fingerprint)));
    });
  });
}
