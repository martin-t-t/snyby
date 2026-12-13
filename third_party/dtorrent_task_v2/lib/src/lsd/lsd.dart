import 'dart:async';
import 'dart:io';

import 'dart:typed_data';

import 'package:dtorrent_task_v2/src/standalone/dtorrent_common.dart';
import 'package:dtorrent_task_v2/src/lsd/lsd_events.dart';
import 'package:events_emitter2/events_emitter2.dart';
import 'package:logging/logging.dart';

var _log = Logger('lsd');

// const lsdHost = '239.192.152.143';
// const lsdPort = 6771;

class LSD with EventsEmittable<LSDEvent> {
  static final String lsdHostString = '239.192.152.143:6771\r\n';

  static final InternetAddress lsdHost =
      InternetAddress.fromRawAddress(Uint8List.fromList([239, 192, 152, 143]));
  static final lsdPort = 6771;

  static final String announceFirstLine = 'BT-SEARCH * HTTP/1.1\r\n';

  bool _closed = false;

  bool get isClosed => _closed;

  RawDatagramSocket? _socket;

  final String _infoHashHex;

  int? port;

  final String _peerId;

  LSD(this._infoHashHex, this._peerId);

  /// SnyBy patch: replaces the socket's send, for tests (e.g. a network
  /// that refuses multicast and returns 0 forever).
  static int Function(List<int> data)? debugSend;

  /// SnyBy patch: how many times a send that returned 0 is tried again.
  static const maxSendRetries = 5;

  Timer? _timer;

  Future<void> start() async {
    if (port == null) {
      throw StateError('LSD port is not set');
    }
    _socket ??= await RawDatagramSocket.bind(InternetAddress.anyIPv4, lsdPort);
    _socket?.listen((event) {
      if (event == RawSocketEvent.read) {
        var datagram = _socket?.receive();
        if (datagram != null) {
          var data = datagram.data;
          var str = String.fromCharCodes(data);
          _processReceive(str, datagram.address);
        }
      }
    }, onDone: () {
      _log.info('lsd done');
      // SnyBy patch: a closed socket can't send: stop trying.
      _socket = null;
    }, onError: (e) {
      _log.warning('lsd error', e);
    });
    await _announce();
  }

  void _fireLSDPeerEvent(InternetAddress address, int port, String infoHash) {
    var add = CompactAddress(address, port);
    events.emit(LSDNewPeer(add, infoHash));
  }

  void _processReceive(String str, InternetAddress source) {
    var strings = str.split('\r\n');
    if (strings[0] != announceFirstLine) return;
    int? port;
    String? infoHash;
    for (var i = 1; i < strings.length; i++) {
      var element = strings[i];
      if (element.startsWith('Port:')) {
        var index = element.indexOf('Port:');
        index += 5;
        var portStr = element.substring(index);
        port = int.tryParse(portStr);
      }
      if (element.startsWith('Infohash:')) {
        infoHash = element.substring(9);
      }
    }

    if (port != null && infoHash != null) {
      if (port >= 0 && port <= 63354 && infoHash.length == 40) {
        _fireLSDPeerEvent(source, port, infoHash);
      }
    }
  }

  Future<void> _announce() async {
    _timer?.cancel();
    var message = _createMessage();
    await _sendMessage(message);
    _timer = Timer(Duration(seconds: 5 * 60), () => _announce());
  }

  // SnyBy patch: the original retried a send that returned 0 with
  // Timer.run forever. On iOS (no multicast entitlement) every send fails,
  // so it spun and `TorrentTask.start()`, which awaits it, never returned.
  // Now it tries a few times, then gives up.
  Future<void> _sendMessage(String message, [Completer<void>? completer,
      int attempt = 0]) {
    completer ??= Completer<void>();
    final socket = _socket;
    if (socket == null || _closed) {
      if (!completer.isCompleted) completer.complete();
      return completer.future;
    }
    int sent;
    try {
      final send = debugSend;
      sent = send != null
          ? send(message.codeUnits)
          : socket.send(message.codeUnits, lsdHost, lsdPort);
    } catch (e) {
      _log.warning('lsd send failed', e);
      sent = -1;
    }
    if (sent == 0 && attempt < maxSendRetries) {
      Timer(const Duration(milliseconds: 200),
          () => _sendMessage(message, completer, attempt + 1));
    } else {
      if (sent <= 0) _log.warning('lsd announce not sent, giving up');
      if (!completer.isCompleted) completer.complete();
    }
    return completer.future;
  }

  /// BT-SEARCH * HTTP/1.1\r\n
  ///
  ///Host: `host`\r\n
  ///
  ///Port: `port`\r\n
  ///
  ///Infohash: `ihash`\r\n
  ///
  ///cookie: `cookie (optional)`\r\n
  ///
  ///\r\n
  ///
  ///\r\n
  String _createMessage() {
    return '${announceFirstLine}Host: ${lsdHostString}Port: $port\r\nInfohash: $_infoHashHex\r\ncookie: dt-client$_peerId\r\n\r\n\r\n';
  }

  void close() {
    if (isClosed) return;
    events.dispose();
    _closed = true;
    _socket?.close();
    _timer?.cancel();
  }
}
