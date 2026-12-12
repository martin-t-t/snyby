import 'dart:math';

enum RepeatMode { off, all, one }

/// Immutable play queue. [order] holds track ids in play order; when shuffled,
/// [original] keeps the unshuffled order so it can be restored.
class PlayQueue {
  const PlayQueue._(this.order, this.index, this.repeat, this.original);

  /// [original]: the unshuffled order of a queue that was shuffled (a
  /// queue restored as it was saved); null for a queue in order.
  factory PlayQueue.from(List<String> ids,
          {int startIndex = 0,
          RepeatMode repeat = RepeatMode.off,
          List<String>? original}) =>
      PlayQueue._(
          List.unmodifiable(ids),
          ids.isEmpty ? -1 : startIndex.clamp(0, ids.length - 1),
          repeat,
          ids.isEmpty || original == null ? null : List.unmodifiable(original));

  static const empty = PlayQueue._([], -1, RepeatMode.off, null);

  final List<String> order;
  final int index;
  final RepeatMode repeat;
  final List<String>? original;

  bool get isShuffled => original != null;
  bool get isEmpty => order.isEmpty;
  String? get current => index >= 0 && index < order.length ? order[index] : null;

  bool get hasNext =>
      order.isNotEmpty && (index < order.length - 1 || repeat == RepeatMode.all);
  bool get hasPrevious =>
      order.isNotEmpty && (index > 0 || repeat == RepeatMode.all);

  PlayQueue _with({List<String>? order, int? index, RepeatMode? repeat,
          List<String>? original, bool clearOriginal = false}) =>
      PlayQueue._(
        order != null ? List.unmodifiable(order) : this.order,
        index ?? this.index,
        repeat ?? this.repeat,
        clearOriginal ? null : (original ?? this.original),
      );

  /// Advances. On natural track end ([userInitiated] false) repeat-one stays.
  PlayQueue next({bool userInitiated = true}) {
    if (order.isEmpty) return this;
    if (!userInitiated && repeat == RepeatMode.one) return this;
    if (index < order.length - 1) return _with(index: index + 1);
    if (repeat == RepeatMode.all) return _with(index: 0);
    return this;
  }

  PlayQueue previous() {
    if (order.isEmpty) return this;
    if (index > 0) return _with(index: index - 1);
    if (repeat == RepeatMode.all) return _with(index: order.length - 1);
    return this;
  }

  PlayQueue jumpTo(int i) =>
      order.isEmpty ? this : _with(index: i.clamp(0, order.length - 1));

  PlayQueue withRepeat(RepeatMode r) => _with(repeat: r);

  /// Shuffles keeping the current track first.
  PlayQueue shuffle([int? seed]) {
    if (order.isEmpty) return this;
    final cur = current!;
    final rest = [...order]..removeAt(index);
    rest.shuffle(Random(seed));
    return _with(order: [cur, ...rest], index: 0, original: original ?? order);
  }

  /// Mixes the songs after the current one, once ("Up next" shuffle): what
  /// was played stays, and the shuffle switch is left as it is.
  PlayQueue shuffleUpcoming([int? seed]) {
    if (index < 0 || order.length - index - 1 < 2) return this;
    final upcoming = order.sublist(index + 1)..shuffle(Random(seed));
    return _with(order: [...order.sublist(0, index + 1), ...upcoming]);
  }

  /// Restores the original order (minus removed items, plus added ones at the
  /// end) keeping the current track.
  PlayQueue unshuffle() {
    final orig = original;
    if (orig == null) return this;
    final present = order.toSet();
    final restored = [
      ...orig.where(present.contains),
      ...order.where((id) => !orig.contains(id)),
    ];
    final cur = current;
    return _with(
        order: restored,
        index: cur == null ? -1 : restored.indexOf(cur),
        clearOriginal: true);
  }

  PlayQueue playNext(List<String> ids) {
    if (order.isEmpty) return PlayQueue.from(ids, repeat: repeat);
    final o = [...order]..insertAll(index + 1, ids);
    return _with(order: o, original: original == null ? null : [...original!, ...ids]);
  }

  PlayQueue append(List<String> ids) {
    if (order.isEmpty) return PlayQueue.from(ids, repeat: repeat);
    return _with(
        order: [...order, ...ids],
        original: original == null ? null : [...original!, ...ids]);
  }

  PlayQueue removeAt(int i) {
    if (i < 0 || i >= order.length) return this;
    final o = [...order]..removeAt(i);
    var idx = index;
    if (i < index || (i == index && index == o.length)) idx--;
    if (o.isEmpty) idx = -1;
    return _with(order: o, index: idx);
  }

  PlayQueue move(int from, int to) {
    if (from < 0 || from >= order.length) return this;
    final o = [...order];
    final id = o.removeAt(from);
    final t = to.clamp(0, o.length);
    o.insert(t, id);
    final cur = current;
    // Ids may repeat; track the current slot by position arithmetic.
    var idx = index;
    if (from == index) {
      idx = t;
    } else {
      if (from < index) idx--;
      if (t <= idx) idx++;
    }
    assert(cur == null || o[idx] == cur);
    return _with(order: o, index: idx);
  }
}
