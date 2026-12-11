import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/aria2.dart';

void main() {
  test('RPC calls carry their length: aria2 cannot read a chunked body',
      () async {
    // Answers like aria2: a body without a length is a parse error.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <Map<String, dynamic>>[];
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      final Object reply;
      if (req.headers.contentLength < 0) {
        reply = {
          'id': null,
          'jsonrpc': '2.0',
          'error': {'code': -32700, 'message': 'Parse error.'},
        };
      } else {
        final j = jsonDecode(body) as Map<String, dynamic>;
        seen.add(j);
        reply = {
          'id': j['id'],
          'jsonrpc': '2.0',
          'result': {'version': '1.37.0'},
        };
      }
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(reply));
      await req.response.close();
    });
    final rpc = HttpAria2Rpc(server.port, 's3cret');
    try {
      expect(await Aria2Client(rpc).version(), '1.37.0');
      expect(seen.single['method'], 'aria2.getVersion');
      expect(seen.single['params'], ['token:s3cret']);
    } finally {
      rpc.close();
      await server.close(force: true);
    }
  });
}
