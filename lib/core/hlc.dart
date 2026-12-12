/// Hybrid Logical Clock used to order synced writes across devices.
///
/// Serialised as `"{millis:013}-{counter:05}-{deviceId}"` so string order equals
/// [Hlc.compareTo] order.
library;

class ClockDriftException implements Exception {
  ClockDriftException(this.message);
  final String message;
  @override
  String toString() => 'ClockDriftException: $message';
}

class Hlc implements Comparable<Hlc> {
  const Hlc(this.millis, this.counter, this.deviceId);

  final int millis;
  final int counter;
  final String deviceId;

  static const maxCounter = 99999;

  static final _digits = RegExp(r'^[0-9]+$');

  /// Parses the [toString] form. Both numbers must be plain digits (no
  /// sign, no `0x`): merges compare HLCs as strings, so only the one
  /// spelling of each value is accepted.
  static Hlc parse(String s) {
    final first = s.indexOf('-');
    final second = first < 0 ? -1 : s.indexOf('-', first + 1);
    if (first != 13 ||
        second != 19 ||
        second == s.length - 1 ||
        !_digits.hasMatch(s.substring(0, first)) ||
        !_digits.hasMatch(s.substring(first + 1, second))) {
      throw FormatException('bad HLC', s);
    }
    return Hlc(
      int.parse(s.substring(0, first)),
      int.parse(s.substring(first + 1, second)),
      s.substring(second + 1),
    );
  }

  /// [parse], or null when [s] is not an HLC.
  static Hlc? tryParse(String s) {
    try {
      return parse(s);
    } on FormatException {
      return null;
    }
  }

  @override
  int compareTo(Hlc o) {
    if (millis != o.millis) return millis.compareTo(o.millis);
    if (counter != o.counter) return counter.compareTo(o.counter);
    return deviceId.compareTo(o.deviceId);
  }

  @override
  String toString() =>
      '${millis.toString().padLeft(13, '0')}-${counter.toString().padLeft(5, '0')}-$deviceId';

  @override
  bool operator ==(Object other) =>
      other is Hlc &&
      other.millis == millis &&
      other.counter == counter &&
      other.deviceId == deviceId;

  @override
  int get hashCode => Object.hash(millis, counter, deviceId);
}

class HlcClock {
  HlcClock(
    this.deviceId, {
    int Function()? nowMillis,
    this.maxDriftMillis = 24 * 3600 * 1000,
  }) : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final String deviceId;
  final int maxDriftMillis;
  final int Function() _now;
  int _millis = 0;
  int _counter = 0;

  Hlc get last => Hlc(_millis, _counter, deviceId);

  /// Clock repair only (decision D2): moves the clock back to [millis]
  /// after it was carried into the future by a wrong wall clock. Breaks
  /// monotonicity on purpose; the caller re-stamps the future rows.
  void resetTo(int millis, {int counter = 0}) {
    _millis = millis;
    _counter = counter;
  }

  /// Restore after restart from the max HLC persisted in the change log.
  void seed(Hlc h) {
    if (h.millis > _millis || (h.millis == _millis && h.counter > _counter)) {
      _millis = h.millis;
      _counter = h.counter;
    }
  }

  Hlc send() {
    final wall = _now();
    if (wall > _millis) {
      _millis = wall;
      _counter = 0;
    } else {
      _bump();
    }
    return last;
  }

  Hlc receive(Hlc remote) {
    final wall = _now();
    if (remote.millis - wall > maxDriftMillis) {
      throw ClockDriftException('remote ${remote.millis} ahead of local $wall');
    }
    if (wall > _millis && wall > remote.millis) {
      _millis = wall;
      _counter = 0;
    } else if (remote.millis > _millis) {
      _millis = remote.millis;
      _counter = remote.counter;
      _bump();
    } else if (remote.millis == _millis) {
      if (remote.counter > _counter) _counter = remote.counter;
      _bump();
    } else {
      _bump();
    }
    return last;
  }

  /// Increment the counter; on overflow advance logical millis so the 5-digit
  /// string encoding stays order-preserving.
  void _bump() {
    if (_counter >= Hlc.maxCounter) {
      _millis++;
      _counter = 0;
    } else {
      _counter++;
    }
  }
}

/// True when a device's trusted row ([trustedHlc]) is newer than its
/// revoked row ([revokedHlc]): it was paired again after being unpaired.
bool trustedAfterRevoked(String? trustedHlc, String revokedHlc) =>
    trustedHlc != null && trustedHlc.compareTo(revokedHlc) > 0;
