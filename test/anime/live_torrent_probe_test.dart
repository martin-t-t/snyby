// TEMPORARY live-network probe. Skipped unless SNYBY_LIVE_TORRENT=1.
// Uses the Ubuntu ISO torrent only, with nyaa-like trackers.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/phone_torrent_engine.dart';

final _live = Platform.environment['SNYBY_LIVE_TORRENT'] == '1';

const _nyaaLike = [
  'http://nyaa.tracker.wf:7777/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker.opentrackr.org:1337/announce',
  'udp://exodus.desync.com:6969/announce',
  'udp://tracker.torrent.eu.org:451/announce',
];

Future<Uint8List> _get(String url) async {
  final c = HttpClient();
  try {
    final res = await (await c.getUrl(Uri.parse(url))).close();
    final b = BytesBuilder();
    await res.forEach(b.add);
    return b.takeBytes();
  } finally {
    c.close();
  }
}

/// The Ubuntu torrent, its trackers swapped for nyaa-like ones.
Future<Uint8List> _torrent() async {
  final page =
      String.fromCharCodes(await _get('https://releases.ubuntu.com/noble/'));
  final names = RegExp(r'ubuntu-[0-9.]+-desktop-amd64\.iso\.torrent')
      .allMatches(page)
      .map((m) => m.group(0)!)
      .toSet()
      .toList()
    ..sort();
  final orig = await _get('https://releases.ubuntu.com/noble/${names.last}');
  final info = infoDictOf(orig);
  String s(String v) => '${utf8.encode(v).length}:$v';
  return (BytesBuilder()
        ..add(ascii.encode('d${s('announce')}${s(_nyaaLike.first)}'
            '${s('announce-list')}l${_nyaaLike.map((t) => 'l${s(t)}e').join()}e'
            '${s('info')}'))
        ..add(info)
        ..add(ascii.encode('e')))
      .takeBytes();
}

Future<void> _run(String name, Uint8List bytes, List<Uri>? public) async {
  final tmp = await Directory.systemTemp.createTemp('snyby_probe_');
  final engine = PhoneTorrentEngine(
      metadataCache: p.join(tmp.path, 'meta'), publicTrackers: public);
  final gid = await engine.addTorrent(bytes, {'dir': p.join(tmp.path, 'd')});
  await engine.selectFiles(gid, [1]);
  await engine.unpause(gid);
  final t0 = DateTime.now();
  while (DateTime.now().difference(t0) < const Duration(seconds: 90)) {
    await Future<void>.delayed(const Duration(seconds: 10));
    final st = await engine.tellStatus(gid);
    print('[$name] ${DateTime.now().difference(t0).inSeconds}s '
        'status=${st.status} connections=${st.connections} '
        'done=${(st.completedLength / 1048576).toStringAsFixed(1)}MB '
        'speed=${st.downloadSpeed ~/ 1024}KB/s note=${st.note} '
        'err=${st.errorMessage}');
    if (st.completedLength > 200 << 20) break;
  }
  await engine.close();
  try {
    await tmp.delete(recursive: true);
  } on Object catch (e) {
    print('cleanup: $e');
  }
}

void main() {
  test('live torrent probe (nyaa-like trackers)', skip: !_live,
      timeout: const Timeout(Duration(minutes: 6)), () async {
    Logger.root.level = Level.INFO;
    Logger.root.onRecord.listen((r) {
      if (r.loggerName.startsWith('anime') || r.loggerName == 'lsd' ||
          r.level >= Level.SEVERE) {
        print('LOG ${r.loggerName}: ${r.message}');
      }
    });
    final bytes = await _torrent();
    // As on the iPhone: LSD on, and every multicast send going nowhere.
    TorrentTask.localNetworkDiscovery = true;
    var lsdSends = 0;
    LSD.debugSend = (_) {
      lsdSends++;
      return 0;
    };
    print('=== L1: LSD on, its sends failing (iOS-like), own trackers only');
    await _run('L1 lsd-fail', bytes, const []);
    print('LSD sends tried: $lsdSends');
    LSD.debugSend = null;
    TorrentTask.localNetworkDiscovery = false;
    print('=== L2: LSD and port mapping off (as on iOS now), public trackers');
    await _run('L2 lsd-off', bytes, null);
  });
}
