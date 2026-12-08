/// Unpadded RFC 4648 base32, for codes people read and type.
library;

const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
final _ignored = RegExp(r'[\s-]');

String base32Encode(List<int> bytes) {
  final out = StringBuffer();
  var buffer = 0, bits = 0;
  for (final b in bytes) {
    buffer = (buffer << 8) | (b & 0xff);
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out.write(_alphabet[(buffer >> bits) & 31]);
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits > 0) out.write(_alphabet[(buffer << (5 - bits)) & 31]);
  return out.toString();
}

/// Decodes [input], ignoring case, spaces and dashes. Returns null for a
/// character outside the alphabet or non-zero padding bits.
List<int>? base32Decode(String input) {
  final s = input.toUpperCase().replaceAll(_ignored, '');
  final out = <int>[];
  var buffer = 0, bits = 0;
  for (var i = 0; i < s.length; i++) {
    final v = _alphabet.indexOf(s[i]);
    if (v < 0) return null;
    buffer = (buffer << 5) | v;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      out.add((buffer >> bits) & 0xff);
      buffer &= (1 << bits) - 1;
    }
  }
  if (buffer != 0) return null;
  return out;
}

/// [s] in dash-separated groups of [size] characters, for reading aloud.
String groupCode(String s, {int size = 4}) => [
      for (var i = 0; i < s.length; i += size)
        s.substring(i, i + size > s.length ? s.length : i + size),
    ].join('-');
