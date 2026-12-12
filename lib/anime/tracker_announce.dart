import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:b_encode_decode/b_encode_decode.dart';
import 'package:logging/logging.dart';

final _log = Logger('anime.trackers');

/// A peer a tracker named.
typedef PeerAddress = ({InternetAddress address, int port});

/// What one announce asks.
class AnnounceRequest {
  const AnnounceRequest({
    required this.infoHash,
    required this.peerId,
    required this.port,
    required this.left,
    this.downloaded = 0,
    this.started = true,
  });
  final Uint8List infoHash;

  /// 20 bytes.
  final Uint8List peerId;
  final int port;
  final int left;
  final int downloaded;
  final bool started;
}

/// What a tracker answered.
class AnnounceReply {
  const AnnounceReply(
      {required this.peers, this.interval, this.seeders, this.leechers});
  final List<PeerAddress> peers;
  final int? interval;
  final int? seeders;
  final int? leechers;
}

/// Asks one tracker; throws when it can't (the message says why).
typedef Announce = Future<AnnounceReply> Function(
    Uri tracker, AnnounceRequest request);

/// A tracker as the log shows it: no path or query, which can hold a
/// passkey.
String trackerName(Uri t) => '${t.scheme}://${t.host}:${t.port}';

/// The host's addresses, IPv4 ones first: an iPhone on a dual-stack
/// network often hears of the IPv6 one first, and many trackers only
/// answer on IPv4.
Future<List<InternetAddress>> lookupIPv4First(String host) async {
  final literal = InternetAddress.tryParse(host);
  if (literal != null) return [literal];
  final out = <InternetAddress>[];
  Object? failed;
  for (final type in [InternetAddressType.IPv4, InternetAddressType.IPv6]) {
    try {
      out.addAll(await InternetAddress.lookup(host, type: type)
          .timeout(const Duration(seconds: 10)));
    } on Object catch (e) {
      failed ??= e;
    }
  }
  if (out.isEmpty) throw SocketException('no address for $host ($failed)');
  return out;
}

/// Asks [tracker] by UDP (BEP 15) or HTTP(S) (BEP 3, 23).
Future<AnnounceReply> announceTo(Uri tracker, AnnounceRequest r,
    {Duration timeout = const Duration(seconds: 12)}) {
  return switch (tracker.scheme) {
    'udp' => udpAnnounce(tracker, r, timeout: timeout),
    'http' || 'https' => httpAnnounce(tracker, r, timeout: timeout),
    _ => Future<AnnounceReply>.error(
        UnsupportedError('${tracker.scheme} trackers')),
  };
}

final _rng = Random.secure();

/// BEP 15, over IPv4 first, then IPv6.
Future<AnnounceReply> udpAnnounce(Uri tracker, AnnounceRequest r,
    {Duration timeout = const Duration(seconds: 12)}) async {
  final addresses = await lookupIPv4First(tracker.host);
  Object? last;
  for (final a in addresses) {
    try {
      return await _udpAnnounceAt(a, tracker.port, r, timeout);
    } on Object catch (e) {
      last = e;
    }
  }
  throw last ?? StateError('no address');
}

Future<AnnounceReply> _udpAnnounceAt(InternetAddress to, int port,
    AnnounceRequest r, Duration timeout) async {
  final v6 = to.type == InternetAddressType.IPv6;
  final socket = await RawDatagramSocket.bind(
      v6 ? InternetAddress.anyIPv6 : InternetAddress.anyIPv4, 0);
  final replies = StreamController<Uint8List>();
  final sub = socket.listen((e) {
    if (e != RawSocketEvent.read) return;
    final d = socket.receive();
    if (d != null) replies.add(d.data);
  }, onError: (Object e) => replies.addError(e));
  final queue = StreamIterator(replies.stream);
  try {
    Future<ByteData> ask(Uint8List packet, int tid) async {
      // 0 means "not now" (the socket isn't ready yet): try a few times.
      var sent = socket.send(packet, to, port);
      for (var i = 0; sent == 0 && i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        sent = socket.send(packet, to, port);
      }
      if (sent == 0) throw const SocketException('could not send');
      while (true) {
        if (!await queue.moveNext().timeout(timeout)) {
          throw const SocketException('socket closed');
        }
        final reply = ByteData.sublistView(queue.current);
        if (reply.lengthInBytes < 8 || reply.getUint32(4) != tid) continue;
        if (reply.getUint32(0) == 3) {
          throw TrackerError(String.fromCharCodes(
              queue.current.sublist(8)).trim());
        }
        return reply;
      }
    }

    var tid = _rng.nextInt(1 << 32);
    final connect = ByteData(16)
      ..setUint32(0, 0x417)
      ..setUint32(4, 0x27101980)
      ..setUint32(8, 0)
      ..setUint32(12, tid);
    final c = await ask(connect.buffer.asUint8List(), tid);
    if (c.lengthInBytes < 16 || c.getUint32(0) != 0) {
      throw const TrackerError('bad connect reply');
    }
    final connectionId = Uint8List.sublistView(c, 8, 16);

    tid = _rng.nextInt(1 << 32);
    final a = ByteData(98);
    final bytes = a.buffer.asUint8List();
    bytes.setRange(0, 8, connectionId);
    a
      ..setUint32(8, 1)
      ..setUint32(12, tid);
    bytes
      ..setRange(16, 36, r.infoHash)
      ..setRange(36, 56, r.peerId);
    a
      ..setUint64(56, r.downloaded)
      ..setUint64(64, r.left)
      ..setUint64(72, 0)
      ..setUint32(80, r.started ? 2 : 0)
      ..setUint32(84, 0)
      ..setUint32(88, _rng.nextInt(1 << 32))
      ..setInt32(92, 80)
      ..setUint16(96, r.port);
    final reply = await ask(bytes, tid);
    if (reply.lengthInBytes < 20 || reply.getUint32(0) != 1) {
      throw const TrackerError('bad announce reply');
    }
    final data = Uint8List.sublistView(reply);
    return AnnounceReply(
      interval: reply.getUint32(8),
      leechers: reply.getUint32(12),
      seeders: reply.getUint32(16),
      peers: compactPeers(Uint8List.sublistView(data, 20), ipv6: v6),
    );
  } finally {
    unawaited(queue.cancel());
    await sub.cancel();
    socket.close();
    unawaited(replies.close());
  }
}

/// BEP 3 / 23, compact.
Future<AnnounceReply> httpAnnounce(Uri tracker, AnnounceRequest r,
    {Duration timeout = const Duration(seconds: 12),
    HttpClient Function()? http}) async {
  String pct(Uint8List b) => [
        for (final x in b)
          (x >= 0x30 && x <= 0x39) ||
                  (x >= 0x41 && x <= 0x5a) ||
                  (x >= 0x61 && x <= 0x7a) ||
                  x == 0x2d ||
                  x == 0x2e ||
                  x == 0x5f ||
                  x == 0x7e
              ? String.fromCharCode(x)
              : '%${x.toRadixString(16).padLeft(2, '0').toUpperCase()}'
      ].join();
  final query = [
    'info_hash=${pct(r.infoHash)}',
    'peer_id=${pct(r.peerId)}',
    'port=${r.port}',
    'uploaded=0',
    'downloaded=${r.downloaded}',
    'left=${r.left}',
    'compact=1',
    'numwant=80',
    if (r.started) 'event=started',
  ].join('&');
  final base = tracker.toString();
  final url = Uri.parse('$base${base.contains('?') ? '&' : '?'}$query');
  final client = (http ?? HttpClient.new)()..connectionTimeout = timeout;
  try {
    final req = await client.getUrl(url).timeout(timeout);
    final res = await req.close().timeout(timeout);
    final body = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(timeout)) {
      body.add(chunk);
      if (body.length > 1 << 20) throw const TrackerError('reply too large');
    }
    if (res.statusCode != 200) {
      throw TrackerError('HTTP ${res.statusCode}');
    }
    return parseHttpReply(body.takeBytes());
  } finally {
    client.close(force: true);
  }
}

/// A bencoded HTTP tracker reply.
AnnounceReply parseHttpReply(Uint8List body) {
  final Object? d;
  try {
    d = decode(body);
  } on Object {
    throw const TrackerError('not a tracker reply');
  }
  if (d is! Map) throw const TrackerError('not a tracker reply');
  String? text(Object? v) => v is List<int>
      ? String.fromCharCodes(v)
      : v is String
          ? v
          : null;
  final failure = text(d['failure reason']);
  if (failure != null) throw TrackerError(failure);
  final peers = <PeerAddress>[];
  final p4 = d['peers'];
  if (p4 is List<int>) {
    peers.addAll(compactPeers(Uint8List.fromList(p4), ipv6: false));
  } else if (p4 is List) {
    for (final e in p4) {
      if (e is! Map) continue;
      final ip = InternetAddress.tryParse(text(e['ip']) ?? '');
      final port = e['port'];
      if (ip != null && port is int && port > 0) {
        peers.add((address: ip, port: port));
      }
    }
  }
  final p6 = d['peers6'];
  if (p6 is List<int>) {
    peers.addAll(compactPeers(Uint8List.fromList(p6), ipv6: true));
  }
  int? n(Object? v) => v is int ? v : null;
  return AnnounceReply(
    peers: peers,
    interval: n(d['min interval']) ?? n(d['interval']),
    seeders: n(d['complete']),
    leechers: n(d['incomplete']),
  );
}

/// Compact peers: 6 bytes each (IPv4) or 18 (IPv6).
List<PeerAddress> compactPeers(Uint8List b, {required bool ipv6}) {
  final size = ipv6 ? 18 : 6;
  final ipLen = size - 2;
  return [
    for (var i = 0; i + size <= b.length; i += size)
      if ((b[i + ipLen] << 8 | b[i + ipLen + 1]) > 0)
        (
          address: InternetAddress.fromRawAddress(
              Uint8List.fromList(b.sublist(i, i + ipLen))),
          port: b[i + ipLen] << 8 | b[i + ipLen + 1],
        ),
  ];
}

class TrackerError implements Exception {
  const TrackerError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Asks every tracker of a torrent itself, again and again, and hands
/// the peers over. dtorrent's own trackers don't time out, send IPv4
/// sockets to IPv6 addresses and log nothing; these do all three.
class TrackerAnnouncer {
  TrackerAnnouncer({
    required this.trackers,
    required this.request,
    required this.onPeers,
    this.label = 'torrent',
    Announce? announce,
    this.retry = const [
      Duration(seconds: 20),
      Duration(minutes: 1),
      Duration(minutes: 3),
      Duration(minutes: 10),
    ],
    this.minInterval = const Duration(minutes: 2),
    this.maxInterval = const Duration(minutes: 30),
  }) : _announce = announce ?? announceTo;

  final List<Uri> trackers;

  /// The request, asked again each time (the port and what is left can
  /// change).
  final AnnounceRequest Function() request;
  final void Function(List<PeerAddress> peers) onPeers;
  final String label;
  final Announce _announce;
  final List<Duration> retry;
  final Duration minInterval, maxInterval;

  final _timers = <Uri, Timer>{};
  final _failures = <Uri, int>{};
  final _answered = <Uri>{};
  final _peers = <String>{};
  bool _stopped = false;

  /// Trackers that answered at least once.
  int get answered => _answered.length;

  /// Distinct peers named by all trackers so far.
  int get peers => _peers.length;

  void start() {
    for (final t in trackers) {
      unawaited(_ask(t));
    }
  }

  Future<void> _ask(Uri t) async {
    if (_stopped) return;
    Duration next;
    try {
      final r = request();
      final reply = await _announce(t, AnnounceRequest(
          infoHash: r.infoHash,
          peerId: r.peerId,
          port: r.port,
          left: r.left,
          downloaded: r.downloaded,
          // "started" until the tracker has heard it.
          started: !_answered.contains(t)));
      if (_stopped) return;
      _answered.add(t);
      _failures.remove(t);
      for (final p in reply.peers) {
        _peers.add('${p.address.address}:${p.port}');
      }
      _log.info('$label: tracker ${trackerName(t)} ok, '
          '${reply.peers.length} peers (seeders ${reply.seeders ?? '?'}, '
          'leechers ${reply.leechers ?? '?'})');
      if (reply.peers.isNotEmpty) onPeers(reply.peers);
      var secs = reply.interval ?? minInterval.inSeconds;
      if (secs < minInterval.inSeconds) secs = minInterval.inSeconds;
      if (secs > maxInterval.inSeconds) secs = maxInterval.inSeconds;
      next = Duration(seconds: secs);
    } on Object catch (e) {
      if (_stopped) return;
      final n = _failures[t] = (_failures[t] ?? 0) + 1;
      next = retry.isEmpty
          ? maxInterval
          : retry[n - 1 < retry.length ? n - 1 : retry.length - 1];
      _log.info('$label: tracker ${trackerName(t)} failed: '
          '${e is TimeoutException ? 'no answer' : e}');
    }
    if (_stopped) return;
    _timers[t] = Timer(next, () => _ask(t));
  }

  void stop() {
    _stopped = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
  }
}

/// A peer id for SnyBy's announces: `-SB0001-` and 12 random digits.
Uint8List newPeerId() => Uint8List.fromList([
      ...'-SB0001-'.codeUnits,
      for (var i = 0; i < 12; i++) 0x30 + _rng.nextInt(10),
    ]);
