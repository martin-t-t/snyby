import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anime_music.dart';
import 'package:snyby/anime/anime_themes.dart';
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/downloads.dart';

import '../import/import_service_test.dart' show TableCatalog, song;

AnimeShow animeShow({String romaji = 'Show One', String? english, String? native}) =>
    AnimeShow(
      id: '1',
      hlc: '',
      deleted: false,
      mediaId: 1,
      titleRomaji: romaji,
      titleEnglish: english,
      titleNative: native,
      synonyms: '[]',
      progress: 0,
      listStatus: 'CURRENT',
      updatedAt: 0,
      onList: true,
    );

AnimeTheme theme(int id, String title, {String artist = 'LiSA', String? alt}) =>
    AnimeTheme(
        id: id,
        kind: ThemeKind.opening,
        sequence: id,
        title: title,
        altTitle: alt,
        artists: [if (artist.isNotEmpty) artist]);

/// Albums by query; a query without any fails.
class AlbumCatalog implements Catalog {
  AlbumCatalog(this.table);
  final Map<String, List<CatalogAlbum>> table;

  @override
  Future<SearchResults> search(String query) async {
    final albums = table[query];
    if (albums == null) throw CatalogException('no answer');
    return SearchResults(albums: albums);
  }

  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late TableCatalog catalog;
  late AnimeMusic music;

  setUp(() {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('pc'), deviceId: 'pc');
    catalog = TableCatalog({
      'LiSA Gurenge': [
        song('wrong', 'Gurenge (Live)', 'LiSA', 240),
        song('gurenge', 'Gurenge', 'LiSA', 238),
      ],
      'LiSA Akeboshi': [song('akeboshi', 'Akeboshi', 'LiSA', 250)],
      'LiSA 紅蓮華': [song('kanji', '紅蓮華', 'LiSA', 238)],
      'Show One Tank!': [
        song('other', 'Tank!', 'Some Band', 200, album: 'Tanks'),
        song('tank', 'Tank!', 'SEATBELTS', 210, album: 'Show One OST'),
      ],
    });
    final d = Downloads(repo: repo, catalog: catalog, mobile: true);
    music = AnimeMusic(
        repo: repo,
        catalog: catalog,
        add: d.add,
        sourceKeysIn: d.imports.sourceKeysIn,
        pace: Duration.zero);
  });
  tearDown(() => db.close());

  test('the title and artist must match; else the Japanese title', () async {
    final show = animeShow();
    expect((await music.find(show, theme(1, 'Gurenge')))?.title, 'Gurenge');
    expect((await music.find(show, theme(1, 'Guren no Hana', alt: '紅蓮華')))
        ?.title, '紅蓮華');
    expect(await music.find(show, theme(1, 'Gurenge', artist: 'Aimer')), isNull);
  });

  test('no artist listed: only from an album named after the show', () async {
    final t = theme(1, 'Tank!', artist: '');
    expect((await music.find(animeShow(), t))?.artist, 'SEATBELTS');
    catalog.table['Show One Tank!'] = [
      song('other', 'Tank!', 'Some Band', 200, album: 'Tanks'),
    ];
    expect(await music.find(animeShow(), t), isNull);
  });

  test('add all: one playlist, and a second time only what is new', () async {
    final show = animeShow();
    final missing = <int>[];
    final r = await music.addThemes(
        show, [theme(1, 'Gurenge'), theme(2, 'Nowhere')],
        onMissing: (t) => missing.add(t.id));
    expect((r.added, r.already, r.notFound), (1, 0, 1));
    expect(r.playlist!.name, 'Show One');
    expect(missing, [2]);

    final again = await music
        .addThemes(show, [theme(1, 'Gurenge'), theme(3, 'Akeboshi')]);
    expect((again.added, again.already), (1, 1));
    expect(again.playlist!.id, r.playlist!.id);
    expect(await repo.watchPlaylists().first, hasLength(1));
    expect((await music.known([theme(1, ''), theme(2, ''), theme(3, '')])).keys,
        [1, 3]);
  });

  test('two clicks at once: one playlist, each song once', () async {
    final show = animeShow();
    final all = await Future.wait([
      music.addThemes(show, [theme(1, 'Gurenge')]),
      music.addThemes(show, [theme(1, 'Gurenge')]),
    ]);
    expect(all.map((r) => r.added), [1, 0]);
    expect(await repo.watchPlaylists().first, hasLength(1));
  });

  test("a playlist with the show's name is used; a deleted one is not",
      () async {
    final mine = await repo.createPlaylist('show one');
    final r = await music.addThemes(animeShow(), [theme(1, 'Gurenge')]);
    expect(r.playlist!.id, mine.id);
    await repo.deletePlaylist(mine.id);
    final after = await music.addThemes(animeShow(), [theme(1, 'Gurenge')]);
    expect(after.playlist!.id, isNot(mine.id));
    expect(after.added, 1);
  });

  test('nothing found: no playlist', () async {
    final r = await music.addThemes(animeShow(), [theme(1, 'Nowhere')]);
    expect(r.playlist, isNull);
    expect(r.notFound, 1);
    expect(await repo.watchPlaylists().first, isEmpty);
  });

  group('soundtrack', () {
    CatalogAlbum album(String title, [String? id]) =>
        CatalogAlbum(browseId: id ?? title, title: title);
    List<String> kept(List<String> albums, List<String> titles) => [
          for (final a in soundtrackAlbums([for (final t in albums) album(t)], titles))
            a.title,
        ];

    test("only this show's soundtracks", () {
      expect(
          kept([
            'Demon Slayer: Kimetsu no Yaiba Original Soundtrack',
            '鬼滅の刃 オリジナル・サウンドトラック',
            'Gurenge',
            'Attack on Titan OST',
            'Demon Ghost Stories',
          ], [
            'Kimetsu no Yaiba',
            'Demon Slayer',
            '鬼滅の刃'
          ]),
          [
            'Demon Slayer: Kimetsu no Yaiba Original Soundtrack',
            '鬼滅の刃 オリジナル・サウンドトラック',
          ]);
      expect(kept(['K Original Soundtrack', 'Kiss OST'], ['K']),
          ['K Original Soundtrack']);
      // Sharing one word is not enough.
      expect(
          kept([
            'Night in the Woods (Original Soundtrack, Vol. 1)',
            'Saturday Night Fever (The Original Movie Soundtrack)',
            'Fool Night (Original Soundtrack)',
          ], ['Fool Night', 'フールナイト']),
          ['Fool Night (Original Soundtrack)']);
      expect(kept(['Another World OST', 'Another Original Soundtrack'],
          ['Another']), ['Another Original Soundtrack']);
      // A season has the soundtracks of its series.
      expect(kept(['Kimetsu no Yaiba Original Soundtrack'],
          ['Kimetsu no Yaiba: Yuukaku-hen']), hasLength(1));
      expect(kept(['OVERLORD Original Soundtrack 2'], ['Overlord IV']),
          hasLength(1));
      expect(
          soundtrackAlbums([
            for (var i = 0; i < 9; i++) album('Show OST $i', 'id$i'),
            album('Show OST 0', 'id0'),
          ], ['Show']),
          hasLength(6));
    });

    test('one failed search keeps the other; both failing is an error',
        () async {
      final show = animeShow(romaji: 'Kimetsu', english: 'Demon Slayer');
      final found = await findSoundtracks(
          AlbumCatalog({
            'Demon Slayer soundtrack': [album('Demon Slayer OST')],
          }),
          show);
      expect(found.single.title, 'Demon Slayer OST');
      await expectLater(findSoundtracks(AlbumCatalog({}), show),
          throwsA(isA<CatalogException>()));
    });
  });
}
