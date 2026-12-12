// TEMPORARY live-network probe (iPhone torrents stuck at 0 peers).
// Skipped unless SNYBY_LIVE_TORRENT=1. Uses an Ubuntu ISO torrent only.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/phone_torrent_engine.dart';

final _live = Platform.environment['SNYBY_LIVE_TORRENT'] == '1';

const _udp = [
  'udp://open.stealth.si:80/announce',
  'udp://tracker.opentrackr.org:1337/announce',
  'udp://exodus.desync.com:6969/announce',
  'udp://tracker.torrent.eu.org:451/announce',
  'http://nyaa.tracker.wf:7777/announce',
];

const _span = Duration(seconds: 120);
const _stopAt = 300 << 20;

Future<Uint8List> _get(String url) async {
  final c = HttpClient();
  try {
    final res = await (await c.getUrl(Uri.parse(url))).close();
    final b = BytesBuilder();
    await res.forEach(b.add);
    if (res.statusCode != 200) throw StateError('$url: ${res.statusCode}');
    return b.takeBytes();
  } finally {
    c.close();
  }
}

Future<Uint8List> _ubuntu() async {
  final page = String.fromCharCodes(
      await _get('https://releases.ubuntu.com/noble/'));
  final names = RegExp(r'ubuntu-[0-9.]+-desktop-amd64\.iso\.torrent')
      .allMatches(page)
      .map((m) => m.group(0)!)
      .toSet()
      .toList()
    ..sort();
  print('ubuntu torrents: $names');
  return _get('https://releases.ubuntu.com/noble/${names.last}');
}

String _t(DateTime t0) =>
    '${DateTime.now().difference(t0).inSeconds.toString().padLeft(3)}s';

/// Watches a bare task: its trackers, its DHT and its peers.
class _Watch {
  _Watch(this.name, this.task, this.t0);
  final String name;
  final TorrentTask task;
  final DateTime t0;
  final tracker = <String, String>{};
  var dhtPeers = 0, dhtErrors = 0;

  void hook() {
    final dht = task.dht;
    if (dht != null) {
      dht.createListener()
        ..on<StandaloneDHTNewPeerEvent>((_) => dhtPeers++)
        ..on<StandaloneDHTErrorEvent>((e) {
          dhtErrors++;
          if (dhtErrors <= 5) print('[$name] dht error: ${e.message}');
        });
    }
    final dynamic tl = (task as dynamic).trackerListener;
    if (tl == null) {
      print('[$name] no tracker listener');
      return;
    }
    tl.on<AnnounceTrackerStartEvent>((AnnounceTrackerStartEvent e) {
      final u = '${(e.source as dynamic).announceUrl}';
      tracker.putIfAbsent(u, () => 'started ${_t(t0)}');
    });
    tl.on<AnnouncePeerEventEvent>((AnnouncePeerEventEvent e) {
      final u = '${(e.source as dynamic).announceUrl}';
      final ev = e.event;
      tracker[u] = 'OK ${_t(t0)} peers=${ev?.peers.length} '
          'seeders=${ev?.complete} leechers=${ev?.incomplete} '
          'interval=${ev?.interval}';
    });
    tl.on<AnnounceErrorEvent>((AnnounceErrorEvent e) {
      final u = '${(e.source as dynamic).announceUrl}';
      tracker[u] = 'ERROR ${_t(t0)} ${e.error}';
    });
    tl.on<AnnounceTrackerDisposedEvent>((AnnounceTrackerDisposedEvent e) {
      final u = '${(e.source as dynamic).announceUrl}';
      tracker[u] = '${tracker[u]} / disposed: ${e.reason}';
    });
  }

  void report() {
    final bySource = <String, int>{};
    for (final peer in task.activePeers ?? const <Peer>[]) {
      bySource[peer.source.name] = (bySource[peer.source.name] ?? 0) + 1;
    }
    print('[$name] ${_t(t0)} known=${task.allPeersNumber} '
        'connected=${task.connectedPeersNumber} '
        'seeders=${task.seederNumber} active=$bySource '
        'dhtPeers=$dhtPeers dhtErrors=$dhtErrors '
        'down=${((task.downloaded ?? 0) / 1048576).toStringAsFixed(1)}MB '
        'speed=${(task.currentDownloadSpeed * 1000 / 1024).round()}KB/s');
  }

  void trackers() {
    for (final e in tracker.entries) {
      print('[$name] tracker ${e.key}: ${e.value}');
    }
  }
}

void main() {
  test('live torrent probe', skip: !_live, timeout: const Timeout(Duration(minutes: 6)),
      () async {
    hierarchicalLoggingEnabled = true;
    Logger.root.level = Level.INFO;
    var logged = 0;
    Logger.root.onRecord.listen((r) {
      if (r.level >= Level.WARNING && logged++ < 60) {
        print('log ${r.loggerName} ${r.level.name}: ${r.message} ${r.error ?? ''}');
      }
    });

    for (final host in ['tracker.opentrackr.org', 'open.stealth.si',
        'router.bittorrent.com', 'torrent.ubuntu.com']) {
      try {
        final ips = await InternetAddress.lookup(host);
        print('dns $host: ${ips.map((a) => '${a.type.name}:${a.address}').join(', ')}');
      } on Object catch (e) {
        print('dns $host: $e');
      }
    }

    final bytes = await _ubuntu();
    final pkg = TorrentParser.parseBytes(bytes);
    final model = parseTorrent(bytes);
    print('torrent ${model.name}: ${model.files.length} file(s), '
        '${model.length} bytes, announces=${model.announces}, '
        'nodes=${model.nodes}');
    print('HASH package=${pkg.infoHash} true=${model.infoHash}');

    final tmp = await Directory.systemTemp.createTemp('snyby_probe_');
    final t0 = DateTime.now();

    // A: bare task, the torrent's own trackers + the package's DHT.
    final a = TorrentTask.newTask(pkg, p.join(tmp.path, 'a'));
    await Directory(p.join(tmp.path, 'a')).create();
    final wa = _Watch('A bare pkg-hash', a, t0);
    for (final u in _udp) {
      a.startAnnounceUrl(Uri.parse(u), pkg.infoHashBuffer);
    }
    print('A start: ${await a.start()}');
    wa.hook();

    // C: bare + UDP/HTTP public trackers + DHT asked again every 10 s.
    final c = TorrentTask.newTask(parseTorrent(bytes), p.join(tmp.path, 'c'));
    await Directory(p.join(tmp.path, 'c')).create();
    final wc = _Watch('C true-hash trackers+dht', c, t0);
    await c.start();
    wc.hook();
    for (final u in _udp) {
      c.startAnnounceUrl(Uri.parse(u), model.infoHashBuffer);
    }
    for (final u in PhoneTorrentEngine.defaultPublicTrackers) {
      c.startAnnounceUrl(u, model.infoHashBuffer);
    }
    final again = Timer.periodic(
        const Duration(seconds: 10), (_) => c.requestPeersFromDHT());

    // D: standalone DHT: once, then asked again every 5 s after 40 s.
    final dht = StandaloneDHT();
    final ih = String.fromCharCodes(model.infoHashBuffer);
    var dPeers = 0, dPeersOnce = 0;
    dht.createListener().on<StandaloneDHTNewPeerEvent>((e) {
      if (e.infoHash == ih) dPeers++;
    });
    print('D dht port ${await dht.bootstrap()}');
    dht.announce(ih, 6881);
    Timer? dAgain;
    Timer(const Duration(seconds: 40), () {
      dPeersOnce = dPeers;
      print('D one get_peers round after 40 s: $dPeersOnce peers');
      dAgain = Timer.periodic(
          const Duration(seconds: 5), (_) => dht.requestPeers(ih));
    });

    // B: SnyBy's own path (PhoneTorrentEngine, file chosen, unpaused).
    final engine = PhoneTorrentEngine(metadataCache: p.join(tmp.path, 'meta'));
    final gid = await engine.addTorrent(bytes, {'dir': p.join(tmp.path, 'b')});
    await engine.selectFiles(gid, [1]);
    await engine.unpause(gid);

    // E: a magnet with UDP trackers only (nyaa-like), through the engine.
    final hex = model.infoHash;
    final magnet = 'magnet:?xt=urn:btih:$hex&dn=probe'
        '${_udp.map((u) => '&tr=${Uri.encodeComponent(u)}').join()}';
    final gidE = await engine.addUri([magnet], {'dir': p.join(tmp.path, 'e')});
    var eBecame = '';

    final stopped = <String>{};
    while (DateTime.now().difference(t0) < _span) {
      await Future<void>.delayed(const Duration(seconds: 10));
      for (final w in [wa, wc]) {
        if (stopped.contains(w.name)) continue;
        w.report();
        if ((w.task.downloaded ?? 0) > _stopAt) {
          stopped.add(w.name);
          await w.task.stop();
          print('[${w.name}] stopped at ${_t(t0)}: over 300 MB');
        }
      }
      if (!stopped.contains('B')) {
        final st = await engine.tellStatus(gid);
        print('[B snyby] ${_t(t0)} status=${st.status} '
            'connections=${st.connections} seeders=${st.numSeeders} '
            'done=${(st.completedLength / 1048576).toStringAsFixed(1)}MB '
            'speed=${st.downloadSpeed ~/ 1024}KB/s err=${st.errorMessage}');
        if (st.completedLength > _stopAt) {
          stopped.add('B');
          await engine.remove(gid);
        }
      }
      final se = await engine.tellStatus(gidE);
      if (eBecame.isEmpty && se.files.isNotEmpty) eBecame = _t(t0);
      print('[E magnet] ${_t(t0)} status=${se.status} '
          'connections=${se.connections} files=${se.files.length} '
          'metadata=${eBecame.isEmpty ? 'not yet' : 'at $eBecame'} '
          'err=${se.errorMessage}');
      print('[D dht] ${_t(t0)} peers=$dPeers');
    }
    wa.trackers();
    wc.trackers();
    print('SUMMARY dht standalone: once=$dPeersOnce, with repeats=$dPeers');
    again.cancel();
    dAgain?.cancel();
    await dht.stop();
    for (final t in [a, c]) {
      try {
        await t.stop().timeout(const Duration(seconds: 10));
      } on Object catch (e) {
        print('stop: $e');
      }
    }
    await engine.close();
    try {
      await tmp.delete(recursive: true);
    } on Object catch (e) {
      print('cleanup: $e');
    }
  });
}
