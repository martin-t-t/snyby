import 'dart:convert';
import 'dart:typed_data';

/// Minimal DER (ASN.1) encoder: just what a self-signed X.509 certificate
/// and a PKCS#8 EC private key need.
abstract final class Der {
  static Uint8List tlv(int tag, List<int> value) {
    final b = BytesBuilder(copy: false)
      ..addByte(tag)
      ..add(_length(value.length))
      ..add(value);
    return b.takeBytes();
  }

  static List<int> _length(int n) {
    if (n < 0x80) return [n];
    final bytes = <int>[];
    var v = n;
    while (v > 0) {
      bytes.insert(0, v & 0xff);
      v >>= 8;
    }
    return [0x80 | bytes.length, ...bytes];
  }

  static Uint8List _concat(List<List<int>> parts) {
    final b = BytesBuilder(copy: false);
    for (final p in parts) {
      b.add(p);
    }
    return b.takeBytes();
  }

  static Uint8List seq(List<List<int>> items) => tlv(0x30, _concat(items));
  static Uint8List setOf(List<List<int>> items) => tlv(0x31, _concat(items));

  /// Explicit context-specific tag `[n]` (constructed).
  static Uint8List ctx(int n, List<int> inner) => tlv(0xA0 | n, inner);

  static Uint8List boolean(bool v) => tlv(0x01, [v ? 0xff : 0x00]);

  /// Non-negative INTEGER, minimal two's complement.
  static Uint8List integer(BigInt v) {
    if (v.isNegative) throw ArgumentError('negative integer');
    var bytes = unsigned(v);
    if (bytes.isEmpty) bytes = Uint8List.fromList([0]);
    if (bytes[0] & 0x80 != 0) bytes = Uint8List.fromList([0, ...bytes]);
    return tlv(0x02, bytes);
  }

  /// Big-endian unsigned bytes of [v] (no leading zeros), padded to [width].
  static Uint8List unsigned(BigInt v, {int width = 0}) {
    final out = <int>[];
    var x = v;
    while (x > BigInt.zero) {
      out.insert(0, (x & BigInt.from(0xff)).toInt());
      x >>= 8;
    }
    while (out.length < width) {
      out.insert(0, 0);
    }
    return Uint8List.fromList(out);
  }

  static Uint8List oid(String dotted) {
    final arcs = dotted.split('.').map(int.parse).toList();
    final body = <int>[40 * arcs[0] + arcs[1]];
    for (final arc in arcs.skip(2)) {
      final chunk = <int>[arc & 0x7f];
      var v = arc >> 7;
      while (v > 0) {
        chunk.insert(0, 0x80 | (v & 0x7f));
        v >>= 7;
      }
      body.addAll(chunk);
    }
    return tlv(0x06, body);
  }

  static Uint8List utf8String(String s) => tlv(0x0c, utf8.encode(s));
  static Uint8List octetString(List<int> b) => tlv(0x04, b);
  static Uint8List bitString(List<int> b) => tlv(0x03, [0, ...b]);

  /// UTCTime (valid for years 1950–2049), `YYMMDDHHMMSSZ`.
  static Uint8List utcTime(DateTime t) {
    final u = t.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final s = '${two(u.year % 100)}${two(u.month)}${two(u.day)}'
        '${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
    return tlv(0x17, ascii.encode(s));
  }

  static String pem(String label, List<int> der) {
    final b64 = base64.encode(der);
    final lines = [
      for (var i = 0; i < b64.length; i += 64)
        b64.substring(i, i + 64 > b64.length ? b64.length : i + 64),
    ];
    return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
  }

  /// Decodes the first PEM block of [pem] to DER.
  static Uint8List fromPem(String pem) {
    final body = pem
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.startsWith('-----'))
        .join();
    return base64.decode(body);
  }
}
