import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:b_encode_decode/b_encode_decode.dart';
import 'package:crypto/crypto.dart';
import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';
import 'package:flutter_test/flutter_test.dart';

/// The patches SnyBy carries in third_party/dtorrent_task_v2 (see its
/// NOTICE.md).
void main() {
  String s(String v) => '${utf8.encode(v).length}:$v';

  test('the parser hashes the info dictionary as written', () {
    final info = (BytesBuilder()
          ..add(ascii.encode('d${s('length')}i10e${s('name')}${s('Show.mkv')}'
              '${s('piece length')}i16e${s('pieces')}20:'))
          ..add(List.generate(20, (i) => i.isEven ? 0x64 : 0x65))
          ..add(ascii.encode('e')))
        .takeBytes();
    final torrent = (BytesBuilder()
          ..add(ascii.encode('d${s('comment')}${s('info d e')}${s('info')}'))
          ..add(info)
          ..add(ascii.encode('e')))
        .takeBytes();
    final model = TorrentParser.parseBytes(torrent);
    expect(model.infoHashBuffer, sha1.convert(info).bytes);
  });

  test('LSD gives up when its sends go nowhere (iOS multicast)', () async {
    LSD.debugSend = (_) => 0;
    addTearDown(() => LSD.debugSend = null);
    final lsd = LSD('00' * 20, '-SB0001-123456789012')..port = 6881;
    addTearDown(lsd.close);
    // The original spun on Timer.run forever and never returned.
    await lsd.start().timeout(const Duration(seconds: 5));
  });

  test('local network discovery is off on iOS', () {
    expect(TorrentTask.localNetworkDiscovery, !Platform.isIOS);
  });

  test('DHT answers are read (y is bytes, not a String)', () async {
    final node = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(node.close);
    node.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = node.receive();
      if (d == null) return;
      final q = decode(d.data) as Map;
      final values = [
        Uint8List.fromList([10, 0, 0, 5, 0x1a, 0xe1]),
      ];
      node.send(
          encode({
            't': q['t'],
            'y': 'r',
            'r': {
              'id': Uint8List(20),
              'token': 'tk',
              if (String.fromCharCodes(q['q'] as List<int>) == 'get_peers')
                'values': values,
            },
          }),
          d.address,
          d.port);
    });
    final dht = InRepoStandaloneDHTDriver()
      ..addressFamilyMode = StandaloneDHTAddressFamilyMode.ipv4Only;
    addTearDown(dht.stop);
    final found = Completer<StandaloneDHTDriverNewPeerEvent>();
    final sub = dht.events.listen((e) {
      if (e is StandaloneDHTDriverNewPeerEvent && !found.isCompleted) {
        found.complete(e);
      }
    });
    addTearDown(sub.cancel);
    await dht.addBootstrapNode(Uri.parse('udp://127.0.0.1:${node.port}'));
    await dht.bootstrap();
    final hash = String.fromCharCodes(List.filled(20, 7));
    dht.requestPeers(hash);
    final e = await found.future.timeout(const Duration(seconds: 5));
    expect(e.infoHash, hash);
  });
}
