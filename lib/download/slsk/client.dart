import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../soulseek.dart';
import '../upgrade.dart';
import 'protocol.dart';

final _log = Logger('soulseek');

typedef SocketConnector = Future<Socket> Function(
    InternetAddress host, int port, Duration timeout);

Future<Socket> _connect(InternetAddress host, int port, Duration timeout) =>
    Socket.connect(host, port, timeout: timeout);

/// A Soulseek client in Dart (the iPhone, M3b Task 14). It searches and
/// downloads only: it shares nothing, and answers every browse or info
/// request with "0 files".
///
/// Peers are reached directly when they can be; otherwise through the
/// server ("indirect" connection: the peer connects to us, or we to it
/// with a PierceFirewall), as Nicotine+ does.
class SoulseekClient implements SoulseekSource {
  SoulseekClient({
    required this.credentials,
    this.host = 'server.slsknet.org',
    this.port = 2242,
    this.listenPort = 0,
    this.connectTimeout = const Duration(seconds: 10),
    this.peerTimeout = const Duration(seconds: 30),
    SocketConnector? connector,
    Random? random,
  })  : _connector = connector ?? _connect,
        _random = random ?? Random.secure();

  final Future<SoulseekCredentials> Function() credentials;
  final String host;
  final int port;

  /// Where peers may connect to us (0: any free port).
  final int listenPort;
  final Duration connectTimeout;

  /// How long a peer may take to answer before we give up on it.
  final Duration peerTimeout;
  final SocketConnector _connector;
  final Random _random;

  SlskConnection? _server;
  ServerSocket? _listener;
  String? _me;
  Completer<void>? _connecting;
  Timer? _ping;

  final _peerAddress = <String, Completer<(InternetAddress, int)>>{};

  /// Our ConnectToPeer requests waiting for the peer: token → (user, type).
  final _indirect = <int, Completer<SlskConnection>>{};

  /// Searches in progress: token → replies.
  final _searches = <int, List<SoulseekResponse>>{};

  /// P connections by user.
  final _peers = <String, SlskConnection>{};

  /// Events from peers, for downloads waiting on them.
  final _events = StreamController<_PeerEvent>.broadcast();

  /// F connections waiting to be claimed by their transfer token.
  final _files = <int, Completer<SlskConnection>>{};
  final _unclaimedFiles = <int, SlskConnection>{};

  bool get isConnected => _server != null && !_server!.isClosed;
  String? get username => _me;
  int? get boundPort => _listener?.port;

  int _token() => _random.nextInt(0x7fffffff);

  // ---------------------------------------------------------------- server

  /// Connects and logs in (once; later calls wait for the same login).
  Future<void> connect() async {
    if (isConnected) return;
    final pending = _connecting;
    if (pending != null) return pending.future;
    final c = _connecting = Completer<void>();
    unawaited(c.future.catchError((_) {})); // the caller sees the error
    try {
      await _login();
      c.complete();
    } on Object catch (e, st) {
      await _closeAll();
      c.completeError(e, st);
    } finally {
      _connecting = null;
    }
    return c.future;
  }

  Future<void> _login() async {
    final creds = await credentials();
    _listener ??= await ServerSocket.bind(InternetAddress.anyIPv4, listenPort,
        shared: false);
    _listener!.listen(_incoming, onError: (Object e) {
      _log.fine('listener: $e');
    });
    final addresses = await InternetAddress.lookup(host);
    if (addresses.isEmpty) throw SoulseekException('cannot find $host');
    final server = SlskConnection(
        await _connector(addresses.first, port, connectTimeout));
    _server = server;
    server.send(message(ServerCode.login, (w) => w
      ..str(creds.username)
      ..str(creds.password)
      ..u32(slskVersion)
      ..str(md5.convert(utf8.encode(creds.username + creds.password))
          .toString())
      ..u32(slskMinorVersion)));
    // The answer to Login comes first.
    final r = await server.frame(timeout: connectTimeout);
    final code = r.u32();
    if (code != ServerCode.login) {
      throw SoulseekException('unexpected answer from the server ($code)');
    }
    if (!r.boolean()) {
      final reason = r.remaining > 0 ? r.str() : 'refused';
      throw SoulseekLoginException(reason);
    }
    _me = creds.username;
    _log.info('logged in to Soulseek');
    server
      ..send(message(
          ServerCode.setWaitPort, (w) => w.u32(_listener!.port)))
      ..send(message(ServerCode.sharedFoldersFiles, (w) => w
        ..u32(0)
        ..u32(0)))
      ..send(message(ServerCode.haveNoParent, (w) => w.boolean(true)))
      ..send(message(ServerCode.setStatus, (w) => w.u32(2)));
    _ping = Timer.periodic(const Duration(minutes: 5), (_) {
      if (isConnected) _server!.send(message(ServerCode.ping));
    });
    unawaited(_serverLoop(server));
  }

  Future<void> _serverLoop(SlskConnection server) async {
    try {
      while (true) {
        final r = await server.frame();
        try {
          _onServer(r.u32(), r);
        } on FormatException catch (e) {
          _log.fine('unreadable server message: $e');
        }
      }
    } on Object catch (e) {
      if (identical(_server, server)) {
        _log.info('Soulseek server connection ended: $e');
        await _closeAll();
      }
    }
  }

  void _onServer(int code, SlskReader r) {
    switch (code) {
      case ServerCode.getPeerAddress:
        final user = r.str();
        final ip = r.ip();
        final port = r.u32();
        _peerAddress.remove(user)?.complete((ip, port));
      case ServerCode.connectToPeer:
        final user = r.str();
        final type = r.str();
        final ip = r.ip();
        final port = r.u32();
        final token = r.u32();
        unawaited(_pierce(user, type, ip, port, token));
      case ServerCode.cantConnectToPeer:
        final token = r.u32();
        _indirect.remove(token)?.completeError(
            SoulseekException('the peer cannot be reached'));
      case ServerCode.relogged:
        _log.info('logged in elsewhere: disconnecting');
        unawaited(_closeAll());
      default:
        // Room lists, privileges, parents…: not needed to search or
        // download.
        return;
    }
  }

  /// The peer asked us (through the server) to connect to it.
  Future<void> _pierce(
      String user, String type, InternetAddress ip, int port, int token) async {
    try {
      final c = SlskConnection(await _connector(ip, port, connectTimeout));
      c.send(pierceFirewall(token));
      if (type == 'P') {
        _addPeer(user, c);
      } else if (type == 'F') {
        await _fileConnection(c);
      } else {
        await c.close();
      }
    } on Object catch (e) {
      _log.fine('cannot reach $user ($type): $e');
      _server?.send(message(ServerCode.cantConnectToPeer, (w) => w
        ..u32(token)
        ..str(user)));
    }
  }

  // ------------------------------------------------------------- listener

  Future<void> _incoming(Socket s) async {
    final c = SlskConnection(s);
    try {
      final r = await c.frame(timeout: peerTimeout);
      final code = r.u8();
      if (code == InitCode.pierceFirewall) {
        final token = r.u32();
        final waiting = _indirect.remove(token);
        if (waiting == null) {
          await c.close();
        } else {
          waiting.complete(c);
        }
      } else if (code == InitCode.peerInit) {
        final user = r.str();
        final type = r.str();
        if (type == 'P') {
          _addPeer(user, c);
        } else if (type == 'F') {
          await _fileConnection(c);
        } else {
          await c.close();
        }
      } else {
        await c.close();
      }
    } on Object catch (e) {
      _log.fine('incoming connection dropped: $e');
      await c.close();
    }
  }

  /// An F connection: the uploader sends the transfer token first.
  Future<void> _fileConnection(SlskConnection c) async {
    final token = SlskReader(await c.read(4, timeout: peerTimeout)).u32();
    final waiting = _files.remove(token);
    if (waiting != null) {
      waiting.complete(c);
    } else {
      // Can arrive before the download starts waiting for it.
      _unclaimedFiles[token] = c;
      Timer(peerTimeout, () {
        if (identical(_unclaimedFiles[token], c)) {
          _unclaimedFiles.remove(token);
          unawaited(c.close());
        }
      });
    }
  }

  // ------------------------------------------------------------------ peers

  /// The newest connection is used to send; older ones keep being read
  /// until they close (messages may still come on them).
  void _addPeer(String user, SlskConnection c) {
    _peers[user] = c;
    unawaited(_peerLoop(user, c));
  }

  Future<void> _peerLoop(String user, SlskConnection c) async {
    try {
      while (true) {
        final r = await c.frame();
        try {
          _onPeer(user, c, r.u32(), r);
        } on FormatException catch (e) {
          _log.fine('unreadable message from $user: $e');
        }
      }
    } on Object catch (e) {
      _log.fine('peer $user: $e');
    } finally {
      if (identical(_peers[user], c)) _peers.remove(user);
      await c.close();
    }
  }

  void _onPeer(String user, SlskConnection c, int code, SlskReader r) {
    switch (code) {
      case PeerCode.fileSearchResponse:
        final reply = parseSearchReply(r);
        _searches[reply.token]?.add(reply.response);
      case PeerCode.transferRequest:
        final direction = r.u32();
        final token = r.u32();
        final filename = r.str();
        final size = direction == 1 && r.remaining >= 8 ? r.u64() : null;
        if (direction != 1) {
          // They want to download from us: we share nothing.
          c.send(message(PeerCode.transferResponse, (w) => w
            ..u32(token)
            ..boolean(false)
            ..str('File not shared.')));
          return;
        }
        _events.add(_PeerEvent.offer(user, c, filename, token, size));
      case PeerCode.uploadFailed:
        _events.add(_PeerEvent.failed(user, r.str(), 'upload failed'));
      case PeerCode.uploadDenied:
        final file = r.str();
        final reason = r.remaining > 0 ? r.str() : 'denied';
        _events.add(_PeerEvent.failed(user, file, reason));
      case PeerCode.placeInQueueResponse:
        final file = r.str();
        _log.fine('$user: place ${r.u32()} for ${p.basename(file)}');
      case PeerCode.sharedFileListRequest:
        // No shared folders: "0 files".
        c.send(zlibMessage(PeerCode.sharedFileListResponse, (w) => w
          ..u32(0)
          ..u32(0)
          ..u32(0)));
      case PeerCode.folderContentsRequest:
        final token = r.u32();
        final folder = r.str();
        c.send(zlibMessage(PeerCode.folderContentsResponse, (w) => w
          ..u32(token)
          ..str(folder)
          ..u32(0)));
      case PeerCode.userInfoRequest:
        c.send(message(PeerCode.userInfoResponse, (w) => w
          ..str('')
          ..boolean(false)
          ..u32(0) // upload slots
          ..u32(0) // queue size
          ..boolean(false) // free slot
          ..u32(0)));
      default:
        return; // not needed
    }
  }

  /// A P connection to [user]: the open one, else direct, else through
  /// the server (the peer connects to us).
  Future<SlskConnection> _peer(String user) async {
    final open = _peers[user];
    if (open != null && !open.isClosed) return open;
    try {
      final (ip, port) = await _address(user);
      if (port == 0) throw SoulseekException('$user is offline');
      final c = SlskConnection(await _connector(ip, port, connectTimeout));
      c.send(peerInit(_me!, 'P', _token()));
      _addPeer(user, c);
      return c;
    } on Object catch (e) {
      _log.fine('direct connection to $user failed ($e), asking the server');
    }
    final token = _token();
    final waiting = _indirect[token] = Completer<SlskConnection>();
    _server!.send(message(ServerCode.connectToPeer, (w) => w
      ..u32(token)
      ..str(user)
      ..str('P')));
    try {
      final c = await waiting.future.timeout(peerTimeout);
      _addPeer(user, c);
      return c;
    } on TimeoutException {
      throw SoulseekException('$user cannot be reached');
    } finally {
      _indirect.remove(token);
    }
  }

  Future<(InternetAddress, int)> _address(String user) {
    final c = _peerAddress.putIfAbsent(
        user, Completer<(InternetAddress, int)>.new);
    _server!.send(message(ServerCode.getPeerAddress, (w) => w.str(user)));
    return c.future.timeout(peerTimeout, onTimeout: () {
      _peerAddress.remove(user);
      throw SoulseekException('no address for $user');
    });
  }

  // ------------------------------------------------------- SoulseekSource

  @override
  Future<List<SoulseekResponse>> search(String text,
      {required Duration timeout}) async {
    await connect();
    final token = _token();
    final replies = _searches[token] = [];
    _server!.send(message(ServerCode.fileSearch, (w) => w
      ..u32(token)
      ..str(text)));
    await Future<void>.delayed(timeout);
    _searches.remove(token);
    return replies;
  }

  @override
  Future<File?> download(String username, SoulseekFile file,
      {required Directory into, required Duration timeout,
      void Function(int received, int total)? onProgress}) async {
    await connect();
    final deadline = DateTime.now().add(timeout);
    Duration left() {
      final d = deadline.difference(DateTime.now());
      return d.isNegative ? Duration.zero : d;
    }

    await into.create(recursive: true);
    final dest = File(p.join(into.path, safeLocalName(file.name)));
    final part = File('${dest.path}.part');

    // Listen before asking, so a quick answer is not missed.
    final inbox = StreamController<_PeerEvent>();
    final sub = _events.stream
        .where((e) => e.user == username && e.filename == file.filename)
        .listen(inbox.add);
    final events = StreamIterator(inbox.stream);
    try {
      final c = await _peer(username).timeout(left());
      c.send(message(PeerCode.queueUpload, (w) => w.str(file.filename)));

      // Wait for the peer's TransferRequest (it may queue us for a while).
      _PeerEvent? offer;
      while (offer == null) {
        if (!await events.moveNext().timeout(left())) return null;
        final e = events.current;
        if (e.failedReason != null) {
          _log.info('$username: ${e.failedReason}');
          return null;
        }
        offer = e;
      }
      final token = offer.token!;
      final size = offer.size ?? file.size;
      final fileConn = _files[token] = Completer<SlskConnection>();
      final early = _unclaimedFiles.remove(token);
      if (early != null) fileConn.complete(early);
      offer.connection!.send(message(PeerCode.transferResponse, (w) => w
        ..u32(token)
        ..boolean(true)));

      final SlskConnection f;
      try {
        f = await fileConn.future.timeout(left());
      } finally {
        _files.remove(token);
      }
      try {
        await _receive(f, part, size, left(), onProgress);
      } finally {
        await f.close();
      }
      if (await part.length() != size) return null;
      return await part.rename(dest.path);
    } on TimeoutException {
      _log.info('$username: took too long');
      return null;
    } on SoulseekException catch (e) {
      _log.info('$username: ${e.message}');
      return null;
    } finally {
      await sub.cancel();
      await events.cancel();
      unawaited(inbox.close());
    }
  }

  /// FileOffset (what we already have), then the bytes.
  Future<void> _receive(SlskConnection f, File part, int size, Duration left,
      void Function(int received, int total)? onProgress) async {
    final sink = await part.open(mode: FileMode.append);
    try {
      var have = await sink.length();
      if (have > size) {
        await sink.truncate(0);
        have = 0;
      }
      f.send((SlskWriter()..u64(have)).take());
      final until = DateTime.now().add(left);
      while (have < size) {
        final rest = until.difference(DateTime.now());
        if (rest.isNegative) throw TimeoutException('transfer');
        final chunk = await f.readSome(timeout: _shorter(rest, peerTimeout));
        if (chunk == null) break;
        final take = min(chunk.length, size - have);
        await sink.writeFrom(chunk, 0, take);
        have += take;
        onProgress?.call(have, size);
      }
    } finally {
      await sink.close();
    }
  }

  // ------------------------------------------------------------------ close

  /// Disconnects (the app goes to the background, or Soulseek is turned
  /// off). The next search or download connects again.
  Future<void> close() => _closeAll();

  Future<void> _closeAll() async {
    _ping?.cancel();
    _ping = null;
    final server = _server;
    _server = null;
    _me = null;
    await server?.close();
    await _listener?.close();
    _listener = null;
    for (final c in [..._peers.values, ..._unclaimedFiles.values]) {
      await c.close();
    }
    _peers.clear();
    _unclaimedFiles.clear();
    final error = SoulseekException('disconnected');
    for (final w in [..._indirect.values, ..._files.values]) {
      if (!w.isCompleted) w.completeError(error);
    }
    for (final w in _peerAddress.values) {
      if (!w.isCompleted) w.completeError(error);
    }
    _indirect.clear();
    _files.clear();
    _peerAddress.clear();
  }
}

/// The server refused the login (e.g. "INVALIDPASS": the name is taken).
class SoulseekLoginException extends SoulseekException {
  SoulseekLoginException(this.reason) : super('login refused: $reason');
  final String reason;
}

class _PeerEvent {
  _PeerEvent.offer(
      this.user, SlskConnection this.connection, this.filename, int this.token,
      this.size)
      : failedReason = null;
  _PeerEvent.failed(this.user, this.filename, String this.failedReason)
      : connection = null,
        token = null,
        size = null;

  final String user;
  final String filename;
  final SlskConnection? connection;
  final int? token;
  final int? size;
  final String? failedReason;
}

Duration _shorter(Duration a, Duration b) => a < b ? a : b;

/// A peer-chosen file name made safe to create in a job folder: control
/// characters and path or Windows-reserved characters are dropped, and an
/// empty, `.` or `..` name (a remote path ending with a separator) becomes
/// [fallback], so the file always lands inside the folder.
String safeLocalName(String name, {String fallback = 'download'}) {
  var s = name.replaceAll(RegExp(r'[\x00-\x1f\x7f<>:"/\\|?*]'), '');
  // Windows ignores trailing dots and spaces.
  s = s.trim().replaceFirst(RegExp(r'[. ]+$'), '');
  if (s.length > 200) s = s.substring(s.length - 200);
  if (s.isEmpty || s == '.' || s == '..') return fallback;
  return s;
}
