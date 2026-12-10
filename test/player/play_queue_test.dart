import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/player/play_queue.dart';

void main() {
  final ids = ['a', 'b', 'c', 'd'];

  test('from / current / hasNext / hasPrevious', () {
    final q = PlayQueue.from(ids, startIndex: 1);
    expect(q.current, 'b');
    expect(q.hasNext, isTrue);
    expect(q.hasPrevious, isTrue);
    expect(PlayQueue.from(ids, startIndex: 3).hasNext, isFalse);
  });

  test('next/previous with repeat modes', () {
    var q = PlayQueue.from(ids, startIndex: 3);
    expect(q.next().current, 'd');
    q = q.withRepeat(RepeatMode.all);
    expect(q.next().current, 'a');
    expect(PlayQueue.from(ids, repeat: RepeatMode.all).previous().current, 'd');
    final one = PlayQueue.from(ids, startIndex: 1, repeat: RepeatMode.one);
    expect(one.next(userInitiated: false).current, 'b');
    expect(one.next().current, 'c');
  });

  test('shuffle keeps current first and is deterministic; unshuffle restores', () {
    final q = PlayQueue.from(ids, startIndex: 2);
    final s1 = q.shuffle(7);
    final s2 = q.shuffle(7);
    expect(s1.order, s2.order);
    expect(s1.current, 'c');
    expect(s1.index, 0);
    expect(s1.order.toSet(), ids.toSet());
    final u = s1.next().unshuffle();
    expect(u.order, ids);
    expect(u.current, s1.next().current);
    expect(u.isShuffled, isFalse);
  });

  test('playNext / append / removeAt / move', () {
    var q = PlayQueue.from(ids, startIndex: 1);
    q = q.playNext(['x']);
    expect(q.order, ['a', 'b', 'x', 'c', 'd']);
    q = q.append(['y']);
    expect(q.order.last, 'y');
    q = q.removeAt(0);
    expect(q.current, 'b');
    expect(q.index, 0);
    q = q.move(0, 3);
    expect(q.current, 'b');
    expect(q.order, ['x', 'c', 'd', 'b', 'y']);
    q = q.move(4, 0);
    expect(q.current, 'b');
  });

  test('removing the current last item moves to the new last', () {
    final q = PlayQueue.from(['a', 'b'], startIndex: 1).removeAt(1);
    expect(q.current, 'a');
  });

  test('empty queue', () {
    expect(PlayQueue.empty.current, isNull);
    expect(PlayQueue.empty.next(), same(PlayQueue.empty));
    expect(PlayQueue.empty.append(['a']).current, 'a');
  });

  test('shuffleUpcoming mixes only what comes after the current song', () {
    final all = [for (var i = 0; i < 12; i++) 't$i'];
    final q = PlayQueue.from(all, startIndex: 3);
    final s = q.shuffleUpcoming(1);
    expect(s.order.sublist(0, 4), all.sublist(0, 4));
    expect(s.index, 3);
    expect(s.current, 't3');
    expect(s.order.sublist(4), unorderedEquals(all.sublist(4)));
    expect(s.order.sublist(4), isNot(all.sublist(4)));
    // The shuffle switch is left alone.
    expect(s.isShuffled, isFalse);
    expect(q.shuffle(2).shuffleUpcoming(3).isShuffled, isTrue);
    // Fewer than two songs left: nothing to mix.
    expect(PlayQueue.from(all, startIndex: 10).shuffleUpcoming(1).order, all);
    expect(PlayQueue.empty.shuffleUpcoming(1).isEmpty, isTrue);
  });
}
