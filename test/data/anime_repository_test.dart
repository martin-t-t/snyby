import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

const _now = 1765400000000;

AniListEntry entry(int id, String title,
        {int progress = 0, int? episodes = 12, int? next, int updated = 0}) =>
    AniListEntry(
      mediaId: id,
      titleRomaji: title,
      progress: progress,
      episodes: episodes,
      nextEpisode: next,
      listStatus: 'CURRENT',
      synonyms: const ['Alt'],
      updatedAt: DateTime.fromMillisecondsSinceEpoch(_now + updated * 1000,
          isUtc: true),
    );

class Device {
  Device(this.id) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => _now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => _now);
    anime = AnimeRepository(repo);
    merger = Merger(db, clock, nowMillis: () => _now);
  }

  final String id;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final AnimeRepository anime;
  late final Merger merger;

  Future<List<ChangeRow>> changes() async => [
        for (final c in (await db.select(db.changes).get())
          ..sort((a, b) => a.seq.compareTo(b.seq)))
          ChangeRow.fromChange(c)
      ];

  Future<void> pull(Device from) async {
    final page = ChangeCodec.decodePage(
        ChangeCodec.encodePage(await from.changes(), nextAfter: 0, more: false),
        nowMillis: _now);
    expect(page.rejected, isEmpty, reason: '${page.rejected}');
    await merger.apply(page.changes, fromPeer: from.id);
  }
}

void main() {
  late Device a;
  setUp(() => a = Device('dev-a'));
  tearDown(() => a.db.close());

  test('saves the list, newest first, and reads the views back', () async {
    await a.anime.saveWatching([
      entry(1, 'Tidewater Signal', progress: 5, next: 8, updated: 1),
      entry(2, 'Garasu no Niwa', progress: 20, episodes: 22, updated: 2),
    ]);
    final list = await a.anime.watchWatching().first;
    expect(list.map((s) => s.title), ['Garasu no Niwa', 'Tidewater Signal']);
    final tide = list[1];
    expect(tide.aired, 7);
    expect(tide.toWatch, 2);
    expect(tide.synonymList, ['Alt']);
    expect(list[0].toWatch, 2);
    expect((await a.anime.watchShow(1).first)!.progress, 5);
  });

  test('an unchanged refresh writes nothing; a change writes one row',
      () async {
    final list = [entry(1, 'A', progress: 1), entry(2, 'B', progress: 1)];
    await a.anime.saveWatching(list);
    final first = await a.db.select(a.db.changes).get();
    await a.anime.saveWatching(list);
    expect(await a.db.select(a.db.changes).get(), first);

    await a.anime.saveWatching([entry(1, 'A', progress: 2), list[1]]);
    final after = await a.db.select(a.db.changes).get();
    final changed = after.where((c) => !first.contains(c)).toList();
    expect(changed.map((c) => c.entityId), ['1']);
  });

  test('a show that stops airing loses its next episode', () async {
    await a.anime.saveWatching([entry(1, 'A', progress: 3, next: 8)]);
    expect((await a.anime.watchShow(1).first)!.nextEpisode, 8);
    await a.anime.saveWatching([entry(1, 'A', progress: 3)]);
    final s = (await a.anime.watchShow(1).first)!;
    expect(s.nextEpisode, isNull);
    expect(s.aired, 12);
  });

  test('a show that leaves the list drops off it but stays saved', () async {
    await a.anime.saveWatching([entry(1, 'A'), entry(2, 'B')]);
    await a.anime.saveWatching([entry(2, 'B')]);
    expect((await a.anime.watchWatching().first).map((s) => s.mediaId), [2]);
    expect((await a.anime.watchShow(1).first)!.onList, isFalse);
  });

  test('the username is set, trimmed, and forgetting it empties the list',
      () async {
    expect(await a.anime.userName(), isNull);
    await a.anime.setUserName('  kaito ');
    expect(await a.anime.userName(), 'kaito');
    await a.anime.saveWatching([entry(1, 'A')]);
    await a.anime.setUserName(null);
    expect(await a.anime.userName(), isNull);
    expect(await a.anime.watchWatching().first, isEmpty);
  });

  test('a show found by a search is kept off the list; one on it keeps its '
      'progress', () async {
    await a.anime.saveWatching([entry(1, 'A', progress: 3)]);
    await a.anime.keepFound(entry(2, 'B'));
    await a.anime.keepFound(entry(1, 'A', episodes: 13));
    final list = await a.anime.watchWatching().first;
    expect(list.map((s) => (s.mediaId, s.progress, s.episodes)), [(1, 3, 13)]);
    final b = (await a.anime.watchShow(2).first)!;
    expect(b.onList, isFalse);

    // Nothing new: nothing written, nothing to sync.
    final before = (await a.changes()).length;
    final seq = (await a.changes()).last.seq;
    await a.anime.keepFound(entry(2, 'B'));
    expect((await a.changes()).length, before);
    expect((await a.changes()).last.seq, seq);

    // Added to the list on AniList: on it at the next refresh.
    await a.anime.saveWatching([entry(1, 'A', progress: 3), entry(2, 'B')]);
    expect((await a.anime.watchWatching().first).map((s) => s.mediaId),
        unorderedEquals([1, 2]));
  });

  test('two devices share the username and the list through sync',
      () async {
    final b = Device('dev-b');
    addTearDown(b.db.close);
    await a.anime.setUserName('kaito');
    await a.anime.saveWatching([entry(1, 'A', progress: 3)]);
    await b.pull(a);
    expect(await b.anime.userName(), 'kaito');
    expect((await b.anime.watchWatching().first).single.progress, 3);

    // B refreshes later and sees more progress: A takes it.
    b.clock.receive(Hlc.parse((await a.changes()).last.hlc));
    await b.anime.saveWatching([entry(1, 'A', progress: 4)]);
    await a.pull(b);
    expect((await a.anime.watchWatching().first).single.progress, 4);
  });
}
