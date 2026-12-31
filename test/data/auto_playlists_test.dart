import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/auto_playlists.dart';
import 'package:snyby/data/repo/library_repository.dart';

void main() {
  var now = DateTime(2026, 12, 9, 15);
  var clock = 0;
  late AppDatabase db;
  late LibraryRepository repo;
  late AutoPlaylists auto;

  setUp(() {
    now = DateTime(2026, 12, 9, 15);
    clock = DateTime(2026).millisecondsSinceEpoch;
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('me'),
        deviceId: 'me', nowMillis: () => clock++);
    auto = AutoPlaylists(db, now: () => now);
  });
  tearDown(() => db.close());

  Future<Track> add(String title) => repo.createTrack(NewTrack(
      contentHash: title, title: title, fileExt: 'mp3', fileSize: 1));

  Future<void> play(Track t, DateTime at, {int ms = 1000}) => repo.countPlay(
      t.id,
      atMillis: at.millisecondsSinceEpoch,
      playedAt: at.millisecondsSinceEpoch,
      listenedMs: ms);

  Future<List<String>> titles(AutoPlaylist l) async =>
      [for (final t in await auto.watch(l).first) t.title];

  test('most played this month: by plays, then by time listened', () async {
    final a = await add('a'), b = await add('b'), c = await add('c');
    final gone = await add('gone');
    await add('never');
    await play(a, DateTime(2026, 12, 1), ms: 1000);
    await play(b, DateTime(2026, 12, 2));
    await play(b, DateTime(2026, 12, 3));
    await play(c, DateTime(2026, 12, 4), ms: 5000);
    await play(gone, DateTime(2026, 12, 5));
    await repo.deleteTrack(gone.id);
    for (var i = 0; i < 3; i++) {
      await play(a, DateTime(2026, 11, 30, 23, i)); // last month
    }
    expect(await titles(AutoPlaylist.mostPlayed), ['b', 'c', 'a']);
    now = DateTime(2027, 1, 1, 0, 1);
    expect(await titles(AutoPlaylist.mostPlayed), isEmpty);
  });

  test('not heard in 6 months: heard longest ago first, then never heard',
      () async {
    final may = await add('may'), april = await add('april');
    final june = await add('june'), old = await add('old');
    await add('never 1');
    await add('never 2');
    await play(may, DateTime(2026, 5, 1));
    await play(april, DateTime(2026, 4, 1));
    await play(june, DateTime(2026, 6, 10)); // less than 6 months ago
    // Played before the history existed: only its last play is known.
    await repo.markPlayed(old.id, DateTime(2026, 12, 1).millisecondsSinceEpoch);

    final list = await titles(AutoPlaylist.forgotten);
    expect(list.take(2), ['april', 'may']);
    expect(list.skip(2), unorderedEquals(['never 1', 'never 2']));
    expect(await titles(AutoPlaylist.forgotten), list,
        reason: 'the same all day');
  });

  test('the never heard change each day; a song heard leaves the others '
      'in place', () async {
    final all = [for (var i = 0; i < 12; i++) await add('$i')];
    final today = await titles(AutoPlaylist.forgotten);
    await play(all.first, now);
    expect(await titles(AutoPlaylist.forgotten), [...today]..remove('0'));
    now = now.add(const Duration(days: 1));
    expect(await titles(AutoPlaylist.forgotten),
        isNot([...today]..remove('0')));
  });

  test('added recently: newest first, a hundred at most', () async {
    for (var i = 0; i < AutoPlaylists.size + 5; i++) {
      await add('$i');
    }
    final list = await titles(AutoPlaylist.recent);
    expect(list, hasLength(AutoPlaylists.size));
    expect(list.first, '${AutoPlaylists.size + 4}');
  });

  test('a list follows what is played', () async {
    final a = await add('a');
    final seen = expectLater(
        auto.watch(AutoPlaylist.mostPlayed).map((l) => l.length),
        emitsInOrder([0, emitsThrough(1)]));
    await pumpEventQueue();
    await play(a, now);
    await seen;
  });
}
