import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/download/fetcher.dart';

void main() {
  late HttpServer server;
  late IoFetcher fetcher;
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_fetch_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final res = req.response;
      switch (req.uri.path) {
        case '/small':
          res.write('hello');
        case '/big':
          // No Content-Length: only counting the bytes can stop it.
          res.add(List.filled(64 * 1024, 65));
        case '/big-declared':
          res.contentLength = 64 * 1024;
          res.add(List.filled(64 * 1024, 65));
        case '/to-small':
          res
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '/small');
        case '/to-file':
          res
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, 'file:///etc/passwd');
        case '/loop':
          res
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '/loop');
        default:
          res.statusCode = HttpStatus.notFound;
      }
      await res.close();
    });
    fetcher = IoFetcher(timeout: const Duration(seconds: 5));
  });
  tearDown(() async {
    fetcher.close();
    await server.close(force: true);
    await tmp.delete(recursive: true);
  });

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  test('a body under the limit is read', () async {
    expect(await fetcher.getText(url('/small'), maxBytes: 5), 'hello');
    final f = File(p.join(tmp.path, 'f'));
    await fetcher.download(url('/small'), f, maxBytes: 5);
    expect(f.readAsStringSync(), 'hello');
  });

  test('a body over the limit fails, whether declared or not', () async {
    for (final path in ['/big', '/big-declared']) {
      await expectLater(fetcher.getText(url(path), maxBytes: 1000),
          throwsA(isA<FetchException>()), reason: path);
      final f = File(p.join(tmp.path, 'f'));
      await expectLater(fetcher.download(url(path), f, maxBytes: 1000),
          throwsA(isA<FetchException>()), reason: path);
      expect(f.existsSync(), isFalse, reason: path);
    }
    // No limit: as before.
    expect((await fetcher.getText(url('/big'))).length, 64 * 1024);
  });

  test('redirects are followed, but only to http(s) and not forever',
      () async {
    expect(await fetcher.getText(url('/to-small')), 'hello');
    await expectLater(
        fetcher.getText(url('/to-file')), throwsA(isA<FetchException>()));
    await expectLater(
        fetcher.getText(url('/loop')), throwsA(isA<FetchException>()));
  });
}
