import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../soulseek.dart';

/// The Soulseek wire format (as documented by Nicotine+): little-endian
/// integers, strings as a 32-bit length then UTF-8 bytes.
///
/// Server and peer messages: `u32 length, u32 code, payload`.
/// Peer init messages: `u32 length, u8 code, payload`.

/// Server message codes SnyBy uses.
abstract final class ServerCode {
  static const login = 1;
  static const setWaitPort = 2;
  static const getPeerAddress = 3;
  static const connectToPeer = 18;
  static const fileSearch = 26;
  static const setStatus = 28;
  static const ping = 32;
  static const sharedFoldersFiles = 35;
  static const relogged = 41;
  static const haveNoParent = 71;
  static const cantConnectToPeer = 1001;
}

/// Peer message codes SnyBy uses.
abstract final class PeerCode {
  static const sharedFileListRequest = 4;
  static const sharedFileListResponse = 5;
  static const fileSearchResponse = 9;
  static const userInfoRequest = 15;
  static const userInfoResponse = 16;
  static const folderContentsRequest = 36;
  static const folderContentsResponse = 37;
  static const transferRequest = 40;
  static const transferResponse = 41;
  static const queueUpload = 43;
  static const placeInQueueResponse = 44;
  static const uploadFailed = 46;
  static const uploadDenied = 50;
  static const placeInQueueRequest = 51;
}

/// Peer init codes.
abstract final class InitCode {
  static const pierceFirewall = 0;
  static const peerInit = 1;
}

/// The protocol version SnyBy logs in with (Nicotine+ uses the same).
const slskVersion = 160;
const slskMinorVersion = 1;

/// Largest message accepted (search responses are the big ones).
const maxMessageBytes = 16 * 1024 * 1024;

class SlskWriter {
  final _b = BytesBuilder(copy: false);

  void u8(int v) => _b.addByte(v & 0xff);
  void boolean(bool v) => u8(v ? 1 : 0);

  void u32(int v) {
    final d = ByteData(4)..setUint32(0, v & 0xffffffff, Endian.little);
    _b.add(d.buffer.asUint8List());
  }

  void u64(int v) {
    final d = ByteData(8)..setUint64(0, v, Endian.little);
    _b.add(d.buffer.asUint8List());
  }

  void str(String s) {
    final bytes = utf8.encode(s);
    u32(bytes.length);
    _b.add(bytes);
  }

  void bytes(List<int> b) => _b.add(b);

  /// IPv4 as the protocol sends it: the four bytes reversed.
  void ip(InternetAddress a) => _b.add(a.rawAddress.reversed.toList());

  Uint8List take() => _b.takeBytes();
}

class SlskReader {
  SlskReader(this._data);
  final Uint8List _data;
  int _pos = 0;

  int get remaining => _data.length - _pos;

  void _need(int n) {
    if (remaining < n) throw const FormatException('Soulseek message too short');
  }

  int u8() {
    _need(1);
    return _data[_pos++];
  }

  bool boolean() => u8() != 0;

  int u32() {
    _need(4);
    final v = ByteData.sublistView(_data, _pos, _pos + 4)
        .getUint32(0, Endian.little);
    _pos += 4;
    return v;
  }

  int u64() {
    _need(8);
    final v = ByteData.sublistView(_data, _pos, _pos + 8)
        .getUint64(0, Endian.little);
    _pos += 8;
    return v;
  }

  String str() {
    final n = u32();
    _need(n);
    final s = utf8.decode(_data.sublist(_pos, _pos + n), allowMalformed: true);
    _pos += n;
    return s;
  }

  InternetAddress ip() {
    _need(4);
    final raw = _data.sublist(_pos, _pos + 4).reversed.toList();
    _pos += 4;
    return InternetAddress.fromRawAddress(Uint8List.fromList(raw));
  }

  Uint8List rest() {
    final r = _data.sublist(_pos);
    _pos = _data.length;
    return r;
  }
}

/// `u32 length, u32 code, payload` (server and peer messages).
Uint8List message(int code, [void Function(SlskWriter w)? body]) {
  final payload = SlskWriter();
  body?.call(payload);
  final p = payload.take();
  return (SlskWriter()
        ..u32(p.length + 4)
        ..u32(code)
        ..bytes(p))
      .take();
}

/// `u32 length, u8 code, payload` (peer init).
Uint8List initMessage(int code, void Function(SlskWriter w) body) {
  final payload = SlskWriter();
  body(payload);
  final p = payload.take();
  return (SlskWriter()
        ..u32(p.length + 1)
        ..u8(code)
        ..bytes(p))
      .take();
}

Uint8List pierceFirewall(int token) =>
    initMessage(InitCode.pierceFirewall, (w) => w.u32(token));

Uint8List peerInit(String username, String type, int token) =>
    initMessage(InitCode.peerInit, (w) => w
      ..str(username)
      ..str(type)
      ..u32(token));

/// A peer message with a zlib-compressed payload.
Uint8List zlibMessage(int code, void Function(SlskWriter w) body) {
  final payload = SlskWriter();
  body(payload);
  final z = ZLibCodec().encode(payload.take());
  return message(code, (w) => w.bytes(z));
}

/// Largest payload a compressed message may inflate to. Compressed frames
/// are capped at [maxMessageBytes], but zlib can expand them a thousandfold.
const maxInflatedBytes = 32 * 1024 * 1024;

/// Inflates the rest of [r], refusing ([FormatException]) output beyond
/// [limit] bytes. Stops as soon as the limit is passed, so a small "zlib
/// bomb" never gets fully expanded in memory.
SlskReader inflate(SlskReader r, {int limit = maxInflatedBytes}) {
  final out = _CappedBytes(limit);
  final input = ZLibDecoder().startChunkedConversion(out);
  input
    ..add(r.rest())
    ..close();
  return SlskReader(out.bytes.takeBytes());
}

class _CappedBytes implements Sink<List<int>> {
  _CappedBytes(this.limit);
  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > limit) {
      throw const FormatException('compressed message inflates too far');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}

// ------------------------------------------------------------ messages

/// File attribute codes in search results.
abstract final class FileAttr {
  static const bitRate = 0;
  static const length = 1;
  static const vbr = 2;
  static const sampleRate = 4;
  static const bitDepth = 5;
}

/// A peer's answer to one of our searches (peer code 9, zlib).
class SearchReply {
  const SearchReply(this.token, this.response);
  final int token;
  final SoulseekResponse response;
}

SearchReply parseSearchReply(SlskReader compressed) {
  final r = inflate(compressed);
  final user = r.str();
  final token = r.u32();
  final count = r.u32();
  if (count > 100000) throw const FormatException('too many files');
  final files = <SoulseekFile>[];
  for (var i = 0; i < count; i++) {
    r.u8(); // code, always 1
    final name = r.str();
    final size = r.u64();
    r.str(); // extension, often empty
    final attrs = <int, int>{};
    final n = r.u32();
    for (var j = 0; j < n; j++) {
      final k = r.u32();
      attrs[k] = r.u32();
    }
    files.add(SoulseekFile(
      filename: name,
      size: size,
      bitRate: attrs[FileAttr.bitRate],
      lengthSeconds: attrs[FileAttr.length],
      variableBitRate:
          attrs.containsKey(FileAttr.vbr) ? attrs[FileAttr.vbr] == 1 : null,
      sampleRate: attrs[FileAttr.sampleRate],
      bitDepth: attrs[FileAttr.bitDepth],
    ));
  }
  final free = r.remaining >= 1 && r.boolean();
  final speed = r.remaining >= 4 ? r.u32() : 0;
  final queue = r.remaining >= 4 ? r.u32() : 0;
  return SearchReply(
      token,
      SoulseekResponse(
        username: user,
        files: files,
        hasFreeUploadSlot: free,
        uploadSpeed: speed,
        queueLength: queue,
      ));
}

/// What a peer answering a search sends (for tests and fakes).
Uint8List searchReplyMessage(String user, int token, List<SoulseekFile> files,
        {bool freeSlot = true, int speed = 0, int queue = 0}) =>
    zlibMessage(PeerCode.fileSearchResponse, (w) {
      w
        ..str(user)
        ..u32(token)
        ..u32(files.length);
      for (final f in files) {
        final attrs = <int, int>{
          if (f.bitRate != null) FileAttr.bitRate: f.bitRate!,
          if (f.lengthSeconds != null) FileAttr.length: f.lengthSeconds!,
          if (f.variableBitRate != null)
            FileAttr.vbr: f.variableBitRate! ? 1 : 0,
          if (f.sampleRate != null) FileAttr.sampleRate: f.sampleRate!,
          if (f.bitDepth != null) FileAttr.bitDepth: f.bitDepth!,
        };
        w
          ..u8(1)
          ..str(f.filename)
          ..u64(f.size)
          ..str(f.extension)
          ..u32(attrs.length);
        attrs.forEach((k, v) => w
          ..u32(k)
          ..u32(v));
      }
      w
        ..boolean(freeSlot)
        ..u32(speed)
        ..u32(queue)
        ..u32(0);
    });

// ---------------------------------------------------------- connections

/// A socket read as whole messages, or as raw bytes once a file transfer
/// starts. Pauses the socket when too much is buffered.
class SlskConnection {
  SlskConnection(this.socket) {
    _sub = socket.listen(_onData,
        onError: (Object e) {
          _error = e;
          _wake();
        },
        onDone: () {
          _closed = true;
          _wake();
        },
        cancelOnError: true);
  }

  final Socket socket;
  late final StreamSubscription<Uint8List> _sub;
  final _chunks = <Uint8List>[];
  int _offset = 0; // into _chunks.first
  int _available = 0;
  Completer<void>? _waiting;
  bool _closed = false;
  Object? _error;

  static const _highWater = 4 * 1024 * 1024;

  bool get isClosed => _closed;
  int get available => _available;

  void _onData(Uint8List data) {
    if (data.isEmpty) return;
    _chunks.add(data);
    _available += data.length;
    if (_available > _highWater && !_sub.isPaused) _sub.pause();
    _wake();
  }

  void _wake() {
    final w = _waiting;
    _waiting = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _waitForData(Duration? timeout) async {
    if (_error != null) throw SoulseekException('connection failed: $_error');
    if (_closed) throw SoulseekException('connection closed');
    if (_sub.isPaused) _sub.resume();
    final w = _waiting = Completer<void>();
    if (timeout == null) {
      await w.future;
    } else {
      await w.future.timeout(timeout,
          onTimeout: () => throw SoulseekException('peer did not answer'));
    }
  }

  /// Exactly [n] bytes.
  Future<Uint8List> read(int n, {Duration? timeout}) async {
    while (_available < n) {
      await _waitForData(timeout);
    }
    final out = Uint8List(n);
    var filled = 0;
    while (filled < n) {
      final c = _chunks.first;
      final take = (c.length - _offset).clamp(0, n - filled);
      out.setRange(filled, filled + take, c, _offset);
      filled += take;
      _offset += take;
      if (_offset == c.length) {
        _chunks.removeAt(0);
        _offset = 0;
      }
    }
    _available -= n;
    if (_sub.isPaused && _available < _highWater ~/ 2) _sub.resume();
    return out;
  }

  /// What is buffered (at least one byte), or null at the end.
  Future<Uint8List?> readSome({Duration? timeout}) async {
    if (_available == 0) {
      if (_closed && _error == null) return null;
      await _waitForData(timeout).catchError((Object e) {
        if (_closed && _error == null) return;
        throw e;
      });
      if (_available == 0) return null;
    }
    return read(_available);
  }

  /// One `u32 length, …` frame, without the length.
  Future<SlskReader> frame({Duration? timeout}) async {
    final len = SlskReader(await read(4, timeout: timeout)).u32();
    if (len > maxMessageBytes) {
      throw SoulseekException('message too big ($len bytes)');
    }
    return SlskReader(await read(len, timeout: timeout));
  }

  void send(List<int> bytes) {
    if (_closed) throw SoulseekException('connection closed');
    socket.add(bytes);
  }

  Future<void> close() async {
    _closed = true;
    _wake();
    try {
      await _sub.cancel();
      socket.destroy();
    } on Object {
      // Already gone.
    }
  }
}
