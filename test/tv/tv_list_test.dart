// Your list of series and movies: adding, changing, removing, by hand or
// from the catalog, alone and on two devices, with and without the catalog.
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/tv_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';
import 'package:snyby/tv/catalog.dart';
import 'package:snyby/tv/tv_service.dart';

import 'tv_rows.dart';

class _Catalog implements TvCatalog {
  final titles = <String, TvTitleInfo>{};
  bool offline = false;
  final read = <String>[];

  @override
  Future<List<TvFound>> search(String words) async => const [];

  @override
  Future<TvTitleInfo?> title(TvKind kind, String id) async {
    read.add(id);
    if (offline) throw const TvCatalogUnavailable('offline');
    return titles[id];
  }
}

class _Device {
  _Device(this.id, this.catalog) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    tv = TvRepository(repo, nowMillis: () => now);
    service = newService();
    merger = Merger(db, clock, nowMillis: () => now);
  }

  final String id;
  final _Catalog catalog;
  int now = 1767200000000;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final TvRepository tv;
  late TvService service;
  late final Merger merger;

  TvService newService() => TvService(
      tv: tv,
      catalog: catalog,
      now: () => DateTime.fromMillisecondsSinceEpoch(now));

  Future<List<ChangeRow>> changes() async => [
        for (final c in await db.select(db.changes).get()
          ..sort((x, y) => x.seq.compareTo(y.seq)))
          ChangeRow.fromChange(c),
      ];

  Future<void> pull(_Device from) async {
    // Over the wire, with its checks.
    final page = ChangeCodec.decodePage(
        ChangeCodec.encodePage(await from.changes(), nextAfter: 1, more: false),
        nowMillis: now);
    expect(page.rejected, isEmpty);
    await merger.apply(page.changes, fromPeer: from.id);
  }

  Future<List<String>> list() async =>
      [for (final t in await tv.list()) '${t.name} ${t.myStatus}'];
}

TvTitleInfo _harbor(int episodes, {String airing = 'Continuing'}) =>
    TvTitleInfo(
      id: 'tt11111111',
      kind: TvKind.series,
      name: 'Harbor Lights',
      year: 2024,
      airing: airing,
      summary: 'A keeper.',
      genres: const ['Drama'],
      episodes: [
        for (var n = 1; n <= episodes; n++)
          TvEpisodeInfo(season: 1, number: n, name: 'E$n'),
        const TvEpisodeInfo(season: 0, number: 1, name: 'Recap'),
      ],
    );

const _foundHarbor =
    TvFound(id: 'tt11111111', kind: TvKind.series, name: 'Harbor Lights');
const _foundSintel =
    TvFound(id: sintel, kind: TvKind.movie, name: 'Sintel', year: 2010);

void main() {
  late _Catalog catalog;
  late _Device pc;
  late _Device phone;

  setUp(() async {
    catalog = _Catalog()
      ..titles['tt11111111'] = _harbor(3)
      ..titles[sintel] = const TvTitleInfo(
          id: sintel,
          kind: TvKind.movie,
          name: 'Sintel',
          year: 2010,
          runtime: 14);
    pc = _Device('pc', catalog);
    phone = _Device('phone', catalog);
  });
  tearDown(() async {
    await pc.db.close();
    await phone.db.close();
  });

  Future<void> bothWays() async {
    await pc.pull(phone);
    await phone.pull(pc);
    await pc.pull(phone);
  }

  group('one device', () {
    test('added from a search, moved, taken off', () async {
      await pc.service.add(_foundHarbor);
      expect(await pc.list(), ['Harbor Lights toWatch']);
      final t = (await pc.tv.title('tt11111111'))!;
      expect(t.summary, 'A keeper.');
      expect(t.genreList, ['Drama']);
      expect(t.addedAt, pc.now);
      expect([
        for (final e in await pc.tv.episodes(t.id)) '${e.season}x${e.number}'
      ], ['1x1', '1x2', '1x3', '0x1']);

      pc.now += 1000;
      await pc.tv.setStatus(t.id, TvStatus.watching);
      expect(await pc.list(), ['Harbor Lights watching']);
      final moved = (await pc.tv.title(t.id))!;
      expect(moved.addedAt, t.addedAt);
      expect(moved.changedAt, pc.now);

      await pc.tv.remove(t.id);
      expect(await pc.list(), isEmpty);
      expect((await pc.tv.title(t.id))!.onList, isFalse);
      expect(await pc.tv.episodes(t.id), hasLength(4));
    });

    test('opened only: known, but not on your list', () async {
      await pc.service.open(_foundSintel);
      expect(await pc.list(), isEmpty);
      expect((await pc.tv.title(sintel))!.runtime, 14);
      await pc.service.add(_foundSintel, status: TvStatus.watched);
      expect(await pc.list(), ['Sintel watched']);
      expect(catalog.read, [sintel]); // not asked twice
    });

    test('the last changed first', () async {
      await pc.service.add(_foundHarbor);
      pc.now += 1000;
      await pc.service.add(_foundSintel);
      expect(await pc.list(), ['Sintel toWatch', 'Harbor Lights toWatch']);
      pc.now += 1000;
      await pc.tv.setStatus('tt11111111', TvStatus.watching);
      expect((await pc.list()).first, 'Harbor Lights watching');
    });

    test('by hand: added, changed, deleted', () async {
      final id = await pc.tv.addByHand(
          kind: TvKind.series, name: '  My show ', year: 2020, seasons: [2, 1]);
      expect(await pc.list(), ['My show toWatch']);
      expect(await pc.tv.episodes(id), hasLength(3));

      await pc.tv.editByHand(id, name: 'Our show', seasons: [2]);
      final t = (await pc.tv.title(id))!;
      expect((t.name, t.year, t.status), ('Our show', null, TvStatus.toWatch));
      expect(await pc.tv.episodes(id), hasLength(2));
      await pc.tv.editByHand(id, name: 'Our show');
      expect(await pc.tv.episodes(id), isEmpty);

      await pc.tv.remove(id);
      expect(await pc.tv.title(id), isNull);
      expect(await pc.list(), isEmpty);
      await expectLater(pc.tv.addByHand(kind: TvKind.movie, name: ' '),
          throwsArgumentError);
      // The catalog is never asked about it.
      expect(catalog.read, isEmpty);
    });

    test('a title from the catalog is not changed by hand', () async {
      await pc.service.add(_foundSintel);
      await pc.tv.editByHand(sintel, name: 'Other');
      expect(await pc.list(), ['Sintel toWatch']);
    });

    test('reading the same again writes nothing', () async {
      await pc.service.add(_foundHarbor);
      final before = (await pc.changes()).map((c) => c.seq).toList();
      pc.now += 1000;
      await pc.tv.keep(_harbor(3));
      expect((await pc.changes()).map((c) => c.seq), before);
      // One new episode: one row.
      await pc.tv.keep(_harbor(4));
      final after = await pc.changes();
      expect(after.last.entityId, 'tt11111111|1|4');
      expect(after, hasLength(before.length + 1));
    });

    test('an episode gone goes; an answer with none at all loses nothing',
        () async {
      await pc.tv.keep(_harbor(3));
      await pc.tv.keep(_harbor(2));
      expect(await pc.tv.episodes('tt11111111'), hasLength(3));
      await pc.tv.keep(const TvTitleInfo(
          id: 'tt11111111', kind: TvKind.series, name: 'Harbor Lights'));
      expect(await pc.tv.episodes('tt11111111'), hasLength(3));
    });
  });

  group('reading again', () {
    const day = 24 * 3600 * 1000;

    test('a running series once a day, even after a restart', () async {
      await pc.service.add(_foundHarbor);
      catalog.titles['tt11111111'] = _harbor(4);
      pc.now += day - 1000;
      await pc.service.refreshList();
      expect(catalog.read, hasLength(1));

      pc.service = pc.newService();
      await pc.service.refreshList();
      expect(catalog.read, hasLength(1));

      pc.now += 1000;
      await pc.service.refreshList();
      expect(catalog.read, hasLength(2));
      expect(await pc.tv.episodes('tt11111111'), hasLength(5));
    });

    test('movies and ended series once a month', () async {
      catalog.titles['tt11111111'] = _harbor(3, airing: 'Ended');
      await pc.service.add(_foundHarbor);
      await pc.service.add(_foundSintel);
      pc.now += 29 * day;
      await pc.service.refreshList();
      expect(catalog.read, hasLength(2));
      pc.now += day;
      await pc.service.refreshList();
      expect(catalog.read, hasLength(4));
    });

    test('titles off your list are left alone', () async {
      await pc.service.add(_foundHarbor);
      await pc.tv.remove('tt11111111');
      pc.now += 2 * day;
      await pc.service.refreshList();
      expect(catalog.read, hasLength(1));
    });

    test('without the catalog: added all the same, then read later', () async {
      catalog.offline = true;
      await pc.service.add(_foundHarbor);
      expect(await pc.list(), ['Harbor Lights toWatch']);
      expect(await pc.tv.episodes('tt11111111'), isEmpty);

      catalog.offline = false;
      await pc.service.refreshList();
      expect(await pc.tv.episodes('tt11111111'), hasLength(4));
      expect(await pc.list(), ['Harbor Lights toWatch']);
    });

    test('the catalog gone: what is saved stays, and one try is enough',
        () async {
      await pc.service.add(_foundHarbor);
      await pc.service.add(_foundSintel);
      pc.now += 40 * day;
      catalog
        ..offline = true
        ..read.clear();
      await pc.service.refreshList();
      expect(catalog.read, hasLength(1));
      expect(await pc.list(), hasLength(2));
      expect(await pc.tv.episodes('tt11111111'), hasLength(4));
    });

    test('a clock set back does not stop it', () async {
      await pc.service.add(_foundHarbor);
      pc.now -= 10 * day;
      await pc.service.refresh('tt11111111');
      expect(catalog.read, hasLength(2));
    });
  });

  group('two devices', () {
    test('what one adds, moves and removes reaches the other', () async {
      await pc.service.add(_foundHarbor);
      await phone.pull(pc);
      expect(await phone.list(), ['Harbor Lights toWatch']);
      expect(await phone.tv.episodes('tt11111111'), hasLength(4));

      phone.now += 1000;
      await phone.tv.setStatus('tt11111111', TvStatus.watching);
      await bothWays();
      expect(await pc.list(), ['Harbor Lights watching']);

      pc.now += 2000;
      await pc.tv.remove('tt11111111');
      await bothWays();
      expect(await phone.list(), isEmpty);
    });

    test('both adding the same title makes one', () async {
      await pc.service.add(_foundHarbor);
      phone.now += 1000;
      await phone.service.add(_foundHarbor, status: TvStatus.watching);
      await bothWays();
      for (final d in [pc, phone]) {
        expect(await d.list(), ['Harbor Lights watching'], reason: d.id);
      }
    });

    test('reading it again here never undoes your change there', () async {
      await pc.service.add(_foundHarbor);
      await phone.pull(pc);
      phone.now += 1000;
      await phone.tv.setStatus('tt11111111', TvStatus.watched);
      // Later, before hearing of it, the PC finds a new summary.
      pc.now += 5000;
      await pc.tv.keep(const TvTitleInfo(
          id: 'tt11111111',
          kind: TvKind.series,
          name: 'Harbor Lights',
          summary: 'New.'));
      await bothWays();
      for (final d in [pc, phone]) {
        expect(await d.list(), ['Harbor Lights watched'], reason: d.id);
        expect((await d.tv.title('tt11111111'))!.summary, 'New.',
            reason: d.id);
      }
    });

    test('only opened on one, on the list of the other: it stays there',
        () async {
      await pc.service.add(_foundSintel);
      phone.now += 5000;
      await phone.service.open(_foundSintel);
      await bothWays();
      for (final d in [pc, phone]) {
        expect(await d.list(), ['Sintel toWatch'], reason: d.id);
      }
    });

    test('deleted by hand on one, changed later on the other: deleted',
        () async {
      final id = await pc.tv.addByHand(kind: TvKind.movie, name: 'Mine');
      await phone.pull(pc);
      phone.now += 1000;
      await phone.tv.remove(id);
      pc.now += 5000;
      await pc.tv.editByHand(id, name: 'Mine too');
      await bothWays();
      for (final d in [pc, phone]) {
        expect(await d.list(), isEmpty, reason: d.id);
      }
    });

    test("no other device writes this device's files", () async {
      final forged = tvFile(phone.clock.send().toString(),
          device: 'pc', path: r'C:\Users\me\.ssh\id_rsa');
      final own = tvFile(phone.clock.send().toString(), device: 'phone');
      await pc.merger.apply([
        for (final f in [forged, own])
          ChangeRow(
              seq: 1,
              entity: SyncEntity.tvFiles,
              entityId: f.id,
              hlc: f.hlc,
              originDevice: 'phone',
              payload: f.toJson()),
      ], fromPeer: 'phone');
      expect([for (final f in await pc.db.select(pc.db.tvFiles).get()) f.deviceId],
          ['phone']);
    });
  });
}
