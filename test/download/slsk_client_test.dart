import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/download/slsk/client.dart';
import 'package:snyby/download/slsk/protocol.dart';
import 'package:snyby/download/soulseek.dart';

final _loopback = InternetAddress.loopbackIPv4;

/// A fake Soulseek server: logs in, answers GetPeerAddress, relays
/// ConnectToPeer to the fake peers.
class FakeServer {
  late ServerSocket _socket;
  SlskConnection? client;
  final logins = <Map<String, Object>>[];
  final received = <int>[];
  final searches = <String>[];
  int? waitPort;
  List<int>? sharedCounts;
  String? refuse;
  final peers = <String, FakePeer>{};

  int get port => _socket.port;

  Future<void> start() async {
    _socket = await ServerSocket.bind(_loopback, 0);
    _socket.listen((s) => unawaited(_serve(SlskConnection(s))));
  }

  Future<void> stop() async {
    await client?.close();
    await _socket.close();
  }

  Future<void> _serve(SlskConnection c) async {
    try {
      final login = await c.frame();
      expect(login.u32(), ServerCode.login);
      final user = login.str();
      final pass = login.str();
      logins.add({
        'user': user,
        'pass': pass,
        'version': login.u32(),
        'hash': login.str(),
        'minor': login.u32(),
      });
      final why = refuse;
      if (why != null) {
        c.send(message(ServerCode.login, (w) => w
          ..boolean(false)
          ..str(why)));
        await c.socket.flush();
        await c.close();
        return;
      }
      c.send(message(ServerCode.login, (w) => w
        ..boolean(true)
        ..str('hi')
        ..ip(_loopback)
        ..str(md5.convert(utf8.encode(pass)).toString())
        ..boolean(false)));
      client = c;
      while (true) {
        final r = await c.frame();
        final code = r.u32();
        received.add(code);
        switch (code) {
          case ServerCode.setWaitPort:
            waitPort = r.u32();
          case ServerCode.sharedFoldersFiles:
            sharedCounts = [r.u32(), r.u32()];
          case ServerCode.getPeerAddress:
            final name = r.str();
            final peer = peers[name];
            c.send(message(ServerCode.getPeerAddress, (w) => w
              ..str(name)
              ..ip(_loopback)
              ..u32(peer?.reachablePort ?? 0)));
          case ServerCode.fileSearch:
            final token = r.u32();
            final text = r.str();
            searches.add(text);
            for (final peer in peers.values) {
              unawaited(peer.answerSearch(token).catchError((Object _) {}));
            }
          case ServerCode.connectToPeer:
            final token = r.u32();
            final name = r.str();
            final type = r.str();
            unawaited(peers[name]?.pierceTo(token, type));
        }
      }
    } on SoulseekException {
      // Client gone.
    }
  }

  /// Server → client ConnectToPeer: "connect to [peer], it's firewalled".
  void askClientToConnect(FakePeer peer, String type, int token) =>
      client!.send(message(ServerCode.connectToPeer, (w) => w
        ..str(peer.name)
        ..str(type)
        ..ip(_loopback)
        ..u32(peer.listenPort)
        ..u32(token)
        ..boolean(false)));
}

/// A fake peer with one file to share.
class FakePeer {
  FakePeer(this.name, this.server,
      {this.firewalled = false, this.searchDirect = true});
  final String name;
  final FakeServer server;

  /// Not reachable directly: GetPeerAddress gives a closed port and its
  /// file connection goes through the server.
  final bool firewalled;

  /// Answers searches by connecting to the client (else through the
  /// server).
  final bool searchDirect;

  late ServerSocket _listener;
  late int _closedPort;
  List<int> content = List.generate(3000, (i) => i % 241);
  final file = const SoulseekFile(
      filename: r'@@music\Artist\Album\01 Song.flac',
      size: 3000,
      bitDepth: 16,
      sampleRate: 44100,
      lengthSeconds: 200);
  String? deny;
  final offsets = <int>[];
  final queued = <String>[];
  final fromClient = <int, SlskReader>{};
  final _pierces = <int, Completer<SlskConnection>>{};
  var _nextToken = 500;
  SlskConnection? pConn;

  int get listenPort => _listener.port;
  int get reachablePort => firewalled ? _closedPort : _listener.port;
  int get _clientPort => server.waitPort!;

  Future<void> start() async {
    _listener = await ServerSocket.bind(_loopback, 0);
    _listener.listen((s) => unawaited(_incoming(SlskConnection(s))));
    final closed = await ServerSocket.bind(_loopback, 0);
    _closedPort = closed.port;
    await closed.close();
    server.peers[name] = this;
  }

  Future<void> stop() => _listener.close();

  Future<void> _incoming(SlskConnection c) async {
    try {
      final r = await c.frame();
      final code = r.u8();
      if (code == InitCode.pierceFirewall) {
        _pierces.remove(r.u32())?.complete(c);
      } else {
        r.str(); // the client's name
        if (code == InitCode.peerInit && r.str() == 'P') _loop(c);
      }
    } on SoulseekException {
      // Closed.
    }
  }

  /// The client asked the server to have us connect to it.
  Future<void> pierceTo(int token, String type) async {
    try {
      final c = SlskConnection(await Socket.connect(_loopback, _clientPort));
      c.send(pierceFirewall(token));
      _loop(c);
    } on SocketException {
      // Client gone.
    }
  }

  Future<SlskConnection> _connectToClient() async {
    if (!firewalled) {
      return SlskConnection(await Socket.connect(_loopback, _clientPort));
    }
    final t = _nextToken++;
    final waiting = _pierces[t] = Completer<SlskConnection>();
    server.askClientToConnect(this, 'P', t);
    return waiting.future;
  }

  Future<void> answerSearch(int token) async {
    final SlskConnection c;
    if (searchDirect) {
      c = SlskConnection(await Socket.connect(_loopback, _clientPort));
      c.send(peerInit(name, 'P', 0));
    } else {
      final t = _nextToken++;
      final waiting = _pierces[t] = Completer<SlskConnection>();
      server.askClientToConnect(this, 'P', t);
      c = await waiting.future;
    }
    c.send(searchReplyMessage(name, token, [file],
        freeSlot: true, speed: 900000, queue: 2));
    _loop(c);
  }

  void _loop(SlskConnection c) {
    pConn = c;
    unawaited(() async {
      try {
        while (true) {
          final r = await c.frame();
          final code = r.u32();
          fromClient[code] = r;
          switch (code) {
            case PeerCode.queueUpload:
              final f = r.str();
              queued.add(f);
              final why = deny;
              if (why != null) {
                c.send(message(PeerCode.uploadDenied, (w) => w
                  ..str(f)
                  ..str(why)));
              } else {
                c.send(message(PeerCode.transferRequest, (w) => w
                  ..u32(1)
                  ..u32(77)
                  ..str(f)
                  ..u64(content.length)));
              }
            case PeerCode.transferResponse:
              final token = r.u32();
              if (r.boolean()) {
                unawaited(_sendFile(token).catchError((Object _) {}));
              }
          }
        }
      } on SoulseekException {
        // Closed.
      }
    }());
  }

  Future<void> _sendFile(int token) async {
    final SlskConnection f;
    if (!firewalled) {
      f = SlskConnection(await Socket.connect(_loopback, _clientPort));
      f.send(peerInit(name, 'F', 0));
    } else {
      final t = _nextToken++;
      final waiting = _pierces[t] = Completer<SlskConnection>();
      server.askClientToConnect(this, 'F', t);
      f = await waiting.future;
    }
    f.send((SlskWriter()..u32(token)).take());
    final offset = SlskReader(await f.read(8)).u64();
    offsets.add(offset);
    f.send(content.sublist(offset));
    await f.socket.flush();
    await f.socket.close();
  }

  /// Asks the client what it shares, on our P connection.
  Future<void> browse() async {
    final c = pConn ?? await _connectToClient();
    c.send(message(PeerCode.sharedFileListRequest));
    c.send(message(PeerCode.userInfoRequest));
  }
}

void main() {
  late FakeServer server;
  late SoulseekClient client;
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_slsk_');
    server = FakeServer();
    await server.start();
    client = SoulseekClient(
      credentials: () async => const SoulseekCredentials('snyby-abc123', 'pw'),
      host: '127.0.0.1',
      port: server.port,
      connectTimeout: const Duration(seconds: 2),
      peerTimeout: const Duration(seconds: 2),
    );
  });
  tearDown(() async {
    await client.close();
    await server.stop();
    await tmp.delete(recursive: true);
  });

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue);
  }

  Future<FakePeer> peer(String name,
      {bool firewalled = false, bool searchDirect = true}) async {
    final peer = FakePeer(name, server,
        firewalled: firewalled, searchDirect: searchDirect);
    await peer.start();
    addTearDown(peer.stop);
    return peer;
  }

  test('logs in, shares nothing, says where peers can connect', () async {
    await client.connect();
    expect(client.isConnected, isTrue);
    final l = server.logins.single;
    expect(l['user'], 'snyby-abc123');
    expect(l['version'], slskVersion);
    expect(l['hash'], md5.convert(utf8.encode('snyby-abc123pw')).toString());
    await until(() => server.sharedCounts != null);
    expect(server.sharedCounts, [0, 0]);
    expect(server.waitPort, client.boundPort);
  });

  test('a refused login is reported', () async {
    server.refuse = 'INVALIDPASS';
    await expectLater(
        client.connect(),
        throwsA(isA<SoulseekLoginException>()
            .having((e) => e.reason, 'reason', 'INVALIDPASS')));
    expect(client.isConnected, isFalse);
  });

  test('search: answers come directly and through the server', () async {
    await peer('direct');
    await peer('hidden', searchDirect: false);
    final replies = await client.search('artist song',
        timeout: const Duration(milliseconds: 800));
    expect(server.searches, ['artist song']);
    expect(replies.map((r) => r.username), unorderedEquals(['direct', 'hidden']));
    final r = replies.first;
    expect(r.hasFreeUploadSlot, isTrue);
    expect(r.uploadSpeed, 900000);
    expect(r.queueLength, 2);
    final f = r.files.single;
    expect(f.filename, r'@@music\Artist\Album\01 Song.flac');
    expect(f.size, 3000);
    expect(f.extension, 'flac');
    expect(f.bitDepth, 16);
    expect(f.sampleRate, 44100);
    expect(f.lengthSeconds, 200);
  });

  test('download from a reachable peer, resuming a partial file', () async {
    final pr = await peer('alice');
    final into = Directory(p.join(tmp.path, 'job'));
    await into.create();
    await File(p.join(into.path, '01 Song.flac.part'))
        .writeAsBytes(pr.content.sublist(0, 1000));
    final progress = <int>[];
    final got = await client.download('alice', pr.file,
        into: into,
        timeout: const Duration(seconds: 5),
        onProgress: (n, _) => progress.add(n));
    expect(got, isNotNull);
    expect(p.basename(got!.path), '01 Song.flac');
    expect(await got.readAsBytes(), pr.content);
    expect(pr.queued, [pr.file.filename]);
    expect(pr.offsets, [1000]);
    expect(progress.last, 3000);
  });

  test('download from a firewalled peer, through the server', () async {
    final pr = await peer('bob', firewalled: true);
    final got = await client.download('bob', pr.file,
        into: Directory(p.join(tmp.path, 'job2')),
        timeout: const Duration(seconds: 5));
    expect(await got!.readAsBytes(), pr.content);
    expect(pr.offsets, [0]);
    expect(server.received, contains(ServerCode.connectToPeer));
  });

  test('a denied upload gives nothing', () async {
    final pr = await peer('carol')..deny = 'Banned';
    final got = await client.download('carol', pr.file,
        into: Directory(p.join(tmp.path, 'job3')),
        timeout: const Duration(seconds: 3));
    expect(got, isNull);
  });

  test('an offline user gives nothing', () async {
    await client.connect();
    final got = await client.download(
        'nobody',
        const SoulseekFile(filename: r'x\y.flac', size: 1),
        into: Directory(p.join(tmp.path, 'job4')),
        timeout: const Duration(seconds: 3));
    expect(got, isNull);
  });

  test('browsing SnyBy shows 0 files', () async {
    final pr = await peer('dave');
    await client.search('x', timeout: const Duration(milliseconds: 300));
    await pr.browse();
    await until(() =>
        pr.fromClient.containsKey(PeerCode.sharedFileListResponse) &&
        pr.fromClient.containsKey(PeerCode.userInfoResponse));
    final shares = inflate(pr.fromClient[PeerCode.sharedFileListResponse]!);
    expect(shares.u32(), 0); // folders
  });

  test('close disconnects; the next search logs in again', () async {
    await client.connect();
    await client.close();
    expect(client.isConnected, isFalse);
    await client.search('again', timeout: const Duration(milliseconds: 100));
    expect(server.logins, hasLength(2));
  });

  test('protocol strings, integers and IPs round-trip', () {
    final bytes = (SlskWriter()
          ..str('héllo')
          ..u32(0xfffffffe)
          ..u64(1 << 40)
          ..ip(InternetAddress('1.2.3.4')))
        .take();
    final r = SlskReader(Uint8List.fromList(bytes));
    expect(r.str(), 'héllo');
    expect(r.u32(), 0xfffffffe);
    expect(r.u64(), 1 << 40);
    expect(r.ip().address, '1.2.3.4');
    expect(() => r.u8(), throwsFormatException);
  });

  test('a compressed message may not inflate past the limit', () {
    // 1 MiB of zeros compresses to about 1 KiB.
    final z = ZLibCodec().encode(Uint8List(1024 * 1024));
    expect(z.length, lessThan(16 * 1024));
    expect(() => inflate(SlskReader(Uint8List.fromList(z)), limit: 64 * 1024),
        throwsFormatException);
    // Under the limit it inflates as before.
    expect(inflate(SlskReader(Uint8List.fromList(z))).remaining, 1024 * 1024);
  });

  test('peer file names are made safe for the job folder', () {
    expect(safeLocalName('01 Song.flac'), '01 Song.flac');
    expect(safeLocalName(''), 'download');
    expect(safeLocalName('.'), 'download');
    expect(safeLocalName('..'), 'download');
    expect(safeLocalName(' .. '), 'download');
    expect(safeLocalName('a\u0000b\nc.mp3'), 'abc.mp3');
    expect(safeLocalName('what?.mp3'), 'what.mp3');
    expect(safeLocalName('x' * 300).length, 200);
    // A remote path ending with a separator has an empty last part.
    const f = SoulseekFile(filename: r'Music\Album\', size: 1);
    expect(safeLocalName(f.name), 'download');
  });

  test('peer file names: drive letters, streams, device names', () {
    expect(safeLocalName('C:x.flac'), 'Cx.flac');
    expect(safeLocalName('x.flac:ads'), 'x.flacads');
    expect(safeLocalName('x.flac::\$DATA'), r'x.flac$DATA');
    expect(safeLocalName('CON'), 'CON_');
    expect(safeLocalName('con.flac'), 'con_.flac');
    expect(safeLocalName('Lpt9.mp3'), 'Lpt9_.mp3');
    expect(safeLocalName('song.flac. . '), 'song.flac');
    expect(safeLocalName('Console.flac'), 'Console.flac');
  });
}
