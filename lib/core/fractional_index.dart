/// Fractional indexing over base-62 strings for conflict-free list ordering
/// (playlist items). Keys are fractions in (0, 1) written without the leading
/// "0."; they never end in the zero digit, so a key strictly between any two
/// distinct keys always exists.
library;

const _digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

int _idx(String c) {
  final i = _digits.indexOf(c);
  if (i < 0) throw ArgumentError('invalid fractional index digit: $c');
  return i;
}

/// Returns a key strictly between [a] and [b]. `null` means the open bound
/// (start for [a], end for [b]). Requires `a < b` when both are given.
String between(String? a, String? b) {
  final lo = a ?? '';
  if (b != null && lo.compareTo(b) >= 0) {
    throw ArgumentError('between($a, $b): a must be < b');
  }
  return _midpoint(lo, b);
}

String _midpoint(String a, String? b) {
  if (b != null) {
    var n = 0;
    while (n < b.length && (n < a.length ? a[n] : '0') == b[n]) {
      n++;
    }
    if (n > 0) {
      return b.substring(0, n) +
          _midpoint(n < a.length ? a.substring(n) : '', b.substring(n));
    }
  }
  final digitA = a.isEmpty ? 0 : _idx(a[0]);
  final digitB = b != null ? _idx(b[0]) : _digits.length;
  if (digitB - digitA > 1) {
    // Appending (open upper bound): step by one digit instead of halving so
    // repeated appends grow keys ~1 char per 60 instead of per 6.
    if (b == null && a.isNotEmpty) return _digits[digitA + 1];
    return _digits[(digitA + digitB) ~/ 2];
  }
  if (b != null && b.length > 1) {
    return b.substring(0, 1);
  }
  return _digits[digitA] + _midpoint(a.length > 1 ? a.substring(1) : '', null);
}
