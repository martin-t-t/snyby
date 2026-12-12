import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/tracker_announce.dart';

final _hash = Uint8List.fromList(List.generate(20, (i) => i * 11 % 256));
final _id = newPeerId();

AnnounceRequest _req({bool started = true}) => AnnounceRequest(
    infoHash: _hash, peerId: _id, port: 6881, left: 1000, started: started);

/// A BEP 15 tracker on 127.0.0.1 that names two peers.
Future<RawDatagramSocket> _udpTracker({bool error = false}) async {
  final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final conn = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2]);
  s.listen((e) {
    if (e != RawSocketEvent.read) return;
    final d = s.receive();
    if (d == null) return;
    final q = ByteData.sublistView(d.data);
    final action = q.getUint32(8);
    final tid = q.getUint32(12);
    if (q.lengthInBytes == 16 && q.getUint32(0) == 0x417 &&
        q.getUint32(4) == 0x27101980 && action == 0) {
      final r = ByteData(16)
        ..setUint32(0, 0)
        ..setUint32(4, tid);
      r.buffer.asUint8List().setRange(8, 16, conn);
      s.send(r.buffer.asUint8List(), d.address, d.port);
      return;
    }
    // Announce: checks the connection id, the hash and the port.
    final b = d.data;
    final ok = q.lengthInBytes >= 98 &&
        _same(b.sublist(0, 8), conn) &&
        q.getUint32(8) == 1 &&
        _same(b.sublist(16, 36), _hash) &&
        q.getUint32(80) == 2 &&
        q.getUint16(96) == 6881;
    final tid2 = q.getUint32(12);
    if (error || !ok) {
      final msg = utf8.encode('unregistered torrent');
      final r = ByteData(8 + msg.length)
        ..setUint32(0, 3)
        ..setUint32(4, tid2);
      r.buffer.asUint8List().setRange(8, 8 + msg.length, msg);
      s.send(r.buffer.asUint8List(), d.address, d.port);
      return;
    }
    final r = ByteData(32)
      ..setUint32(0, 1)
      ..setUint32(4, tid2)
      ..setUint32(8, 1800)
      ..setUint32(12, 4)
      ..setUint32(16, 9);
    r.buffer.asUint8List().setRange(
        20, 32, [10, 0, 0, 1, 0x1a, 0xe1, 10, 0, 0, 2, 0, 80]);
    s.send(r.buffer.asUint8List(), d.address, d.port);
  });
  return s;
}

bool _same(List<int> a, List<int> b) =>
    a.length == b.length &&
    Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);

void main() {
  test('compact peers, IPv4 and IPv6; port 0 is left out', () {
    final v4 = compactPeers(
        Uint8List.fromList([1, 2, 3, 4, 0x1a, 0xe1, 5, 6, 7, 8, 0, 0]),
        ipv6: false);
    expect(v4.single.address.address, '1.2.3.4');
    expect(v4.single.port, 6881);
    final v6 = compactPeers(
        Uint8List.fromList([...List.filled(15, 0), 1, 0, 80]),
        ipv6: true);
    expect(v6.single.address.address, '::1');
    expect(v6.single.port, 80);
  });

  test('an HTTP reply: compact peers, peers6, dictionary peers, failure', () {
    String s(String v) => '${v.length}:$v';
    final compact = BytesBuilder()
      ..add(ascii.encode('d${s('complete')}i5e${s('incomplete')}i2e'
          '${s('interval')}i900e${s('peers')}6:'))
      ..add([10, 0, 0, 1, 0x1a, 0xe1])
      ..add(ascii.encode('${s('peers6')}18:'))
      ..add([...List.filled(15, 0), 1, 0, 80])
      ..add(ascii.encode('e'));
    final r = parseHttpReply(compact.takeBytes());
    expect(r.peers.map((p) => '${p.address.address}:${p.port}'),
        ['10.0.0.1:6881', '::1:80']);
    expect(r.seeders, 5);
    expect(r.leechers, 2);
    expect(r.interval, 900);

    final dicts = parseHttpReply(ascii.encode(
        'd${s('peers')}ld${s('ip')}${s('10.0.0.9')}${s('port')}i51413eeee'));
    expect(dicts.peers.single.port, 51413);

    expect(() => parseHttpReply(ascii.encode('d${s('failure reason')}'
            '${s('unregistered torrent')}e')),
        throwsA(isA<TrackerError>()
            .having((e) => e.message, 'message', 'unregistered torrent')));
    expect(() => parseHttpReply(ascii.encode('<html>')),
        throwsA(isA<TrackerError>()));
  });

  test('a UDP tracker is asked as BEP 15 says', () async {
    final t = await _udpTracker();
    addTearDown(t.close);
    final r = await udpAnnounce(
        Uri.parse('udp://127.0.0.1:${t.port}/announce'), _req());
    expect(r.peers.map((p) => '${p.address.address}:${p.port}'),
        ['10.0.0.1:6881', '10.0.0.2:80']);
    expect(r.interval, 1800);
    expect(r.leechers, 4);
    expect(r.seeders, 9);
  });

  test('a UDP tracker\'s error is told', () async {
    final t = await _udpTracker(error: true);
    addTearDown(t.close);
    await expectLater(
        udpAnnounce(Uri.parse('udp://127.0.0.1:${t.port}/announce'), _req()),
        throwsA(isA<TrackerError>().having(
            (e) => e.message, 'message', 'unregistered torrent')));
  });

  test('a silent UDP tracker times out', () async {
    final t = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(t.close);
    await expectLater(
        udpAnnounce(Uri.parse('udp://127.0.0.1:${t.port}/announce'), _req(),
            timeout: const Duration(milliseconds: 200)),
        throwsA(isA<TimeoutException>()));
  });

  test('an HTTP tracker gets the hash percent-encoded', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? query;
    server.listen((req) async {
      query = req.uri.query;
      req.response.add(ascii.encode('d8:intervali60e5:peers6:'));
      req.response.add([10, 0, 0, 3, 0, 81]);
      req.response.add(ascii.encode('e'));
      await req.response.close();
    });
    final r = await httpAnnounce(
        Uri.parse('http://127.0.0.1:${server.port}/announce?pk=1'), _req());
    expect(r.peers.single.port, 81);
    final params = query!.split('&');
    expect(params.first, 'pk=1');
    final raw = params
        .firstWhere((q) => q.startsWith('info_hash='))
        .substring('info_hash='.length);
    expect(Uri.decodeQueryComponent(raw, encoding: latin1).codeUnits, _hash);
    expect(params, containsAll(['port=6881', 'left=1000', 'compact=1',
        'event=started']));
  });

  group('the announcer', () {
    test('asks each tracker, hands the peers over, counts answers', () async {
      final got = <String>[];
      final a = TrackerAnnouncer(
        trackers: [Uri.parse('udp://a:1'), Uri.parse('http://b:2/x')],
        request: _req,
        onPeers: (ps) =>
            got.addAll(ps.map((p) => '${p.address.address}:${p.port}')),
        announce: (t, r) async {
          if (t.host == 'b') throw const TrackerError('HTTP 503');
          return AnnounceReply(peers: [
            (address: InternetAddress('10.0.0.1'), port: 1),
          ]);
        },
      )..start();
      addTearDown(a.stop);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(got, ['10.0.0.1:1']);
      expect(a.answered, 1);
      expect(a.peers, 1);
      expect(trackerName(Uri.parse('http://b:2/x?passkey=s3cret')),
          'http://b:2');
    });

    test('asks again after a failure, then on the interval; "started" '
        'only the first time', () async {
      final asks = <bool>[];
      var fail = true;
      final a = TrackerAnnouncer(
        trackers: [Uri.parse('udp://a:1')],
        request: _req,
        onPeers: (_) {},
        retry: const [Duration(milliseconds: 30)],
        minInterval: const Duration(milliseconds: 30),
        announce: (t, r) async {
          asks.add(r.started);
          if (fail) {
            fail = false;
            throw TimeoutException('silent');
          }
          return const AnnounceReply(peers: [], interval: 0);
        },
      )..start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      a.stop();
      final n = asks.length;
      expect(n, greaterThanOrEqualTo(3));
      // The failed ask and the first answered one say "started".
      expect(asks.take(2), [true, true]);
      expect(asks.skip(2), everyElement(isFalse));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(asks.length, n);
    });
  });
}
