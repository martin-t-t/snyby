import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dtorrent_task_v2/dtorrent_task_v2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/phone_torrent_engine.dart';
import 'package:snyby/anime/tracker_announce.dart';

String _s(String v) => '${utf8.encode(v).length}:$v';

/// The info dictionary of [_batch]: three files of 10, 20 and 10 bytes
/// over 16-byte pieces; the middle file shares piece 0 with the first and
/// piece 1 with the last. Its pieces hold `d` and `e` bytes, as real ones
/// do.
Uint8List _batchInfo() {
  String file(int length, String name) =>
      'd${_s('length')}i${length}e${_s('path')}l${_s(name)}ee';
  return (BytesBuilder()
        ..add(utf8.encode('d${_s('files')}l'
            '${file(10, 'Show - 01.mkv')}${file(20, 'Show - 02.mkv')}'
            '${file(10, 'Show - 03.mkv')}e'
            '${_s('name')}${_s('Show')}'
            '${_s('piece length')}i16e${_s('pieces')}60:'))
        ..add(List.generate(60, (i) => i.isEven ? 0x64 : 0x65))
        ..add(ascii.encode('e')))
      .takeBytes();
}

Uint8List _batch() => (BytesBuilder()
      ..add(ascii.encode('d${_s('announce')}${_s('http://127.0.0.1:1/announce')}'
          '${_s('comment')}${_s('info: d and e')}${_s('info')}'))
      ..add(_batchInfo())
      ..add(ascii.encode('e')))
    .takeBytes();

/// The engine's torrent, without a network.
class _FakeTask implements TorrentTask {
  bool started = false, stopped = false;
  final priorities = <Map<int, FilePriority>>[];
  final peers = <String>[];
  int connected = 0, known = 0;

  /// Holds start() back until the test completes [pending] (made in
  /// start, so in the engine's zone, as the real engine's future is).
  bool hold = false;
  Completer<Map<dynamic, dynamic>>? pending;

  @override
  Future<Map<dynamic, dynamic>> start() {
    started = true;
    if (!hold) return Future.value({'tcp_socket': 50123});
    return (pending = Completer()).future;
  }

  @override
  void addPeer(CompactAddress address, PeerSource source,
          {PeerType? type, Socket? socket}) =>
      peers.add('${address.address.address}:${address.port} ${source.name}');

  @override
  int? get downloaded => 0;

  @override
  Future<dynamic> stop() async => stopped = true;

  @override
  void setFilePriorities(Map<int, FilePriority> priorities) =>
      this.priorities.add(priorities);

  @override
  int get connectedPeersNumber => connected;
  @override
  int get allPeersNumber => known;
  @override
  int get seederNumber => 0;
  @override
  double get currentDownloadSpeed => 0;
  @override
  double get uploadSpeed => 0;
  @override
  DownloadFileManager? get fileManager => null;
  @override
  PieceManager? get pieceManager => null;

  /// Set once "_init" is done, before start() returns.
  @override
  PeersManager? peersManager;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

void main() {
  test('extra trackers: the magnet\'s, then public ones, each once', () {
    final own = Uri.parse('udp://a:1/announce');
    final mag = Uri.parse('udp://b:2/announce');
    final pub = [Uri.parse('udp://a:1/announce'), Uri.parse('http://c/x'),
        Uri.parse('udp://b:2/announce')];
    expect(extraTrackers([own], [mag], pub), [mag, Uri.parse('http://c/x')]);
    expect(extraTrackers([], [], []), isEmpty);
  });

  test('the public trackers include UDP and HTTP ones', () {
    final schemes = PhoneTorrentEngine.defaultPublicTrackers
        .map((u) => u.scheme)
        .toSet();
    expect(schemes, containsAll(['udp', 'http']));
  });

  group('the info hash', () {
    test('is the SHA-1 of the info dictionary, as written', () {
      final want = sha1.convert(_batchInfo()).bytes;
      expect(infoDictOf(_batch()), _batchInfo());
      final model = parseTorrent(_batch());
      expect(model.infoHashBuffer, want);
      expect(model.infoDictBytes, _batchInfo());
      expect(model.name, 'Show');
      expect(model.files.length, 3);
      expect(model.announces, [Uri.parse('http://127.0.0.1:1/announce')]);
    });

    test('a damaged .torrent is refused', () {
      final b = _batch();
      expect(() => infoDictOf(Uint8List.sublistView(b, 0, b.length - 9)),
          throwsFormatException);
      expect(() => infoDictOf(ascii.encode('d3:fooi1ee')),
          throwsFormatException);
      expect(() => infoDictOf(ascii.encode('l4:infoe')), throwsFormatException);
    });
  });

  group('pieces to skip', () {
    final model = parseTorrent(_batch());

    test('a piece shared with a wanted file is kept', () {
      expect(model.files.length, 3);
      expect(piecesToSkip(model, (i) => i == 1), {2});
      expect(piecesToSkip(model, (i) => i == 0), {1, 2});
      expect(piecesToSkip(model, (i) => i == 2), {0});
    });

    test('nothing is skipped when every file is wanted', () {
      expect(piecesToSkip(model, (_) => true), isEmpty);
    });
  });

  group('a torrent on the iPhone', () {
    late Directory tmp;
    late PhoneTorrentEngine engine;
    late List<_FakeTask> tasks;
    late List<TorrentModel> models;
    late DateTime now;
    late List<(Uri, AnnounceRequest)> asked;
    late Map<String, Object> replies;
    late _FakeTask Function() nextTask;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('snyby_peers_');
      tasks = [];
      models = [];
      asked = [];
      replies = {};
      nextTask = _FakeTask.new;
      now = DateTime(2026, 12, 12, 10);
      engine = PhoneTorrentEngine(
        metadataCache: p.join(tmp.path, 'meta'),
        newTask: (model, dir) {
          models.add(model);
          final t = nextTask();
          tasks.add(t);
          return t;
        },
        peerWait: const Duration(seconds: 60),
        publicTrackers: [
          Uri.parse('udp://tracker.example:1337/announce'),
          Uri.parse('http://127.0.0.1:1/announce'),
        ],
        now: () => now,
        announce: (t, r) async {
          asked.add((t, r));
          final reply = replies['$t'];
          if (reply is AnnounceReply) return reply;
          throw TrackerError('${reply ?? 'no answer'}');
        },
      );
    });
    tearDown(() async {
      await engine.close();
      await tmp.delete(recursive: true);
    });

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    Future<String> startEpisode2() async {
      final gid = await engine.addTorrent(_batch(), {'dir': tmp.path});
      await engine.selectFiles(gid, [2]);
      await engine.unpause(gid);
      for (var i = 0; i < 50 && (tasks.isEmpty || !tasks.single.started); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await settle();
      return gid;
    }

    final peer = AnnounceReply(peers: [
      (address: InternetAddress('10.0.0.7'), port: 51413),
      (address: InternetAddress('10.0.0.8'), port: 6881),
    ], seeders: 3, leechers: 1, interval: 1800);

    test('asks every tracker itself, once each, under the true hash, and '
        'hands the peers to the engine', () async {
      replies['udp://tracker.example:1337/announce'] = peer;
      await startEpisode2();
      final t = tasks.single;
      expect(t.priorities.single, {
        0: FilePriority.skip,
        1: FilePriority.normal,
        2: FilePriority.skip,
      });
      // The torrent's own tracker and the public ones, each once.
      expect(asked.map((a) => '${a.$1}'), [
        'http://127.0.0.1:1/announce',
        'udp://tracker.example:1337/announce',
      ]);
      final r = asked.first.$2;
      expect(r.infoHash, sha1.convert(_batchInfo()).bytes);
      expect(r.port, 50123);
      expect(r.left, 20); // the chosen file only
      expect(r.peerId.length, 20);
      expect(r.started, isTrue);
      expect(t.peers, ['10.0.0.7:51413 tracker', '10.0.0.8:6881 tracker']);
      expect(models.single.infoHashBuffer, sha1.convert(_batchInfo()).bytes);
    });

    test('peers found before the engine is up wait for it', () async {
      replies['udp://tracker.example:1337/announce'] = peer;
      final slow = _FakeTask()..hold = true;
      nextTask = () => slow;
      final gid = await engine.addTorrent(_batch(), {'dir': tmp.path});
      await engine.unpause(gid);
      // Trackers are asked after 5 s even though the engine isn't up.
      await Future<void>.delayed(const Duration(milliseconds: 5100));
      expect(asked, hasLength(2));
      expect(asked.first.$2.port, 6881);
      expect(slow.peers, isEmpty);
      var st = await engine.tellStatus(gid);
      expect(st.status, 'active');
      expect(st.note, startsWith('starting · 1 of 2 trackers answered, '
          '2 peers'));
      slow.pending!.complete({'tcp_socket': 40000});
      await settle();
      expect(slow.peers, hasLength(2));
      st = await engine.tellStatus(gid);
      expect(st.note, 'looking for peers · 1 of 2 trackers answered, 2 peers');
    });

    test('peers go in once the engine has its peer manager, even while '
        'start() hangs', () async {
      replies['udp://tracker.example:1337/announce'] = peer;
      final stuck = _FakeTask()..hold = true;
      nextTask = () => stuck;
      final gid = await engine.addTorrent(_batch(), {'dir': tmp.path});
      await engine.selectFiles(gid, [2]);
      await engine.unpause(gid);
      await settle();
      expect(stuck.priorities, isEmpty);
      final pm = stuck.peersManager = PeersManager(
          '-SB0001-123456789012', parseTorrent(_batch()));
      addTearDown(pm.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      // Ready: files chosen, trackers asked, peers handed over.
      expect(stuck.priorities.single[1], FilePriority.normal);
      expect(asked, hasLength(2));
      expect(stuck.peers, hasLength(2));
      final st = await engine.tellStatus(gid);
      expect(st.status, 'active');
      expect(st.note, startsWith('looking for peers'));
      expect(stuck.pending!.isCompleted, isFalse);
    });

    test('an engine that fails to start says why', () async {
      final bad = _FakeTask()..hold = true;
      nextTask = () => bad;
      final gid = await engine.addTorrent(_batch(), {'dir': tmp.path});
      await engine.unpause(gid);
      await settle();
      bad.pending!.completeError(const SocketException('no route'));
      await settle();
      final st = await engine.tellStatus(gid);
      expect(st.status, 'error');
      expect(st.errorMessage, contains('no route'));
    });

    test('stops the torrent once removed', () async {
      final gid = await startEpisode2();
      final t = tasks.single;
      await engine.remove(gid);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(t.stopped, isTrue);
    });

    test('says what the trackers answered while no peer answers', () async {
      replies['http://127.0.0.1:1/announce'] = 'HTTP 503';
      final gid = await startEpisode2();
      final t = tasks.single;
      var st = await engine.tellStatus(gid);
      expect(st.status, 'active');
      expect(st.note,
          'looking for peers · 0 of 2 trackers answered, 0 peers');

      now = now.add(const Duration(seconds: 61));
      st = await engine.tellStatus(gid);
      expect(st.status, 'active');
      expect(st.note,
          '$noPeersNote · 0 of 2 trackers answered, 0 peers');

      t.known = 4;
      st = await engine.tellStatus(gid);
      expect(st.note, contains('4 peers found but none answers'));

      t.connected = 2;
      st = await engine.tellStatus(gid);
      expect(st.note, isNull);
      expect(st.connections, 2);

      t.connected = 0;
      st = await engine.tellStatus(gid);
      expect(st.note, startsWith('no peers right now — still looking'));
    });

    test('a waiting torrent has no note', () async {
      final gid = await engine.addTorrent(_batch(), {'dir': tmp.path});
      now = now.add(const Duration(minutes: 5));
      final st = await engine.tellStatus(gid);
      expect(st.status, 'paused');
      expect(st.note, isNull);
    });
  });
}
