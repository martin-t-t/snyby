import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/credentials.dart';
import 'package:snyby/sync/peer_client.dart';
import 'package:snyby/sync/sync_domain.dart';

/// A paired device that sends more than it should.
void main() {
  late DeviceCredentials serverCreds;
  late DeviceCredentials clientCreds;

  setUpAll(() {
    serverCreds = DeviceCredentials.generate('dev-s');
    clientCreds = DeviceCredentials.generate('dev-c');
  });

  late HttpServer server;
  late PeerClient client;
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_pc_');
    server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4, 0, serverCreds.securityContext());
    server.listen((req) async {
      final res = req.response;
      final path = req.uri.path;
      if (req.uri.queryParameters['domain'] == 'anime') {
        // As a device that doesn't know this one answers.
        res.statusCode = HttpStatus.forbidden;
      } else if (req.uri.queryParameters['domain'] == 'tv') {
        // As a device on 0.9 answers to a sync it does not know.
        res.statusCode = HttpStatus.badRequest;
      } else if (path == '/changes' &&
          req.uri.queryParameters['after'] == '5') {
        // A valid page under the limit, in small chunks that split
        // multi-byte characters.
        final bytes = utf8.encode('{"changes": [], "nextAfter": 5, '
            '"more": false, "note": "${'é' * 200}"}');
        for (var i = 0; i < bytes.length; i += 7) {
          res.add(bytes.sublist(i, min(i + 7, bytes.length)));
          await res.flush();
        }
      } else if (path == '/changes') {
        res.write('{"changes": [], "nextAfter": 0, "more": false}'
            '${' ' * 5000}');
      } else if (path == '/files/declared') {
        res.contentLength = 2000;
        res.add(List.filled(2000, 1));
      } else if (path.startsWith('/files/')) {
        // No Content-Length: only counting the bytes can stop it.
        res.add(List.filled(2000, 1));
      } else {
        res.statusCode = HttpStatus.notFound;
      }
      await res.close();
    });
    client = PeerClient(
        credentials: clientCreds,
        host: '127.0.0.1',
        port: server.port,
        peerFingerprint: serverCreds.fingerprint,
        maxPageBytes: 1000);
  });
  tearDown(() async {
    client.close();
    await server.close(force: true);
    await tmp.delete(recursive: true);
  });

  test('a page under the limit is put together from its chunks', () async {
    final page = await client.fetchChanges(5);
    expect(page.nextAfter, 5);
    expect(page.changes, isEmpty);
  });

  test('pages are refused past 8 MiB, which a server page stays under', () {
    expect(kMaxChangePageBytes, 8 * 1024 * 1024);
    expect(kChangePageTargetBytes * 2, lessThanOrEqualTo(kMaxChangePageBytes));
  });

  test('a change page over the limit is refused', () async {
    await expectLater(
        client.fetchChanges(0), throwsA(isA<PeerException>()));
  });

  test('a device that does not know this one says so', () async {
    await expectLater(client.fetchChanges(0, domain: SyncDomain.anime),
        throwsA(isA<NotPairedThereException>()));
  });

  test('a device older than TV & Movies is told apart from a failure',
      () async {
    await expectLater(client.fetchChanges(0, domain: SyncDomain.tv),
        throwsA(isA<DomainUnknownException>()));
  });

  test('a file of the expected size is kept', () async {
    final dest = File(p.join(tmp.path, 'a.part'));
    await client.downloadFile('chunked', dest, maxBytes: 2000);
    expect(dest.lengthSync(), 2000);
  });

  test('a file growing past its expected size is stopped and deleted',
      () async {
    for (final name in ['chunked', 'declared']) {
      final dest = File(p.join(tmp.path, '$name.part'));
      await expectLater(client.downloadFile(name, dest, maxBytes: 1500),
          throwsA(isA<PeerException>()), reason: name);
      expect(dest.existsSync(), isFalse, reason: name);
    }
  });

  test('a partial file already past the limit starts over', () async {
    final dest = File(p.join(tmp.path, 'b.part'))
      ..writeAsBytesSync(List.filled(3000, 0));
    await client.downloadFile('chunked', dest, maxBytes: 2000);
    expect(dest.lengthSync(), 2000);
  });
}
