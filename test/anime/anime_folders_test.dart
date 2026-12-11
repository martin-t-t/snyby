import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/anime_folders.dart';
import 'package:snyby/anime/release_name.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

const _now = 1765400000000;

AniListEntry _show(int id, String romaji, {String? english, List<String> synonyms = const []}) =>
    AniListEntry(
      mediaId: id,
      titleRomaji: romaji,
      titleEnglish: english,
      synonyms: synonyms,
      progress: 0,
      episodes: 12,
      listStatus: 'CURRENT',
      updatedAt: DateTime.fromMillisecondsSinceEpoch(_now, isUtc: true),
    );

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late EpisodeRepository eps;
  late AnimeRepository anime;
  late Map<String, List<FoundFile>> disk;
  late AnimeFolders folders;

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('pc', nowMillis: () => _now),
        deviceId: 'pc', nowMillis: () => _now);
    eps = EpisodeRepository(repo, nowMillis: () => _now);
    anime = AnimeRepository(repo);
    await anime.saveWatching([
      _show(1, 'Shiosai no Shingou', english: 'Tidewater Signal'),
      _show(2, 'Shiosai no Shingou 2nd Season', english: 'Tidewater Signal 2'),
      _show(3, 'Kami no Tsuki-bu', synonyms: ['PMC']),
    ]);
    disk = {};
    folders = AnimeFolders(repo, eps, list: (f) async => disk[f] ?? const []);
  });
  tearDown(() => db.close());

  Future<List<AnimeShow>> shows() => anime.watchWatching().first;

  test('folders are kept per device, without doubles', () async {
    await folders.addFolder(r'D:\Anime');
    await folders.addFolder(r'D:\Anime');
    await folders.addFolder(r'E:\More');
    expect(await folders.folders(), [r'D:\Anime', r'E:\More']);
    await folders.removeFolder(r'D:\Anime');
    expect(await folders.folders(), [r'E:\More']);
  });

  test('files are matched by name, folder name and season', () async {
    await folders.addFolder('A');
    disk['A'] = const [
      FoundFile('A/[G] Tidewater Signal - 03 [1080p].mkv', 100),
      FoundFile('A/Paper/[G] PMC - 07.mkv', 100),
      FoundFile('A/Kami no Tsuki-bu/08.mkv', 100),
      FoundFile('A/Tidewater Signal/Season 2/04.mkv', 100),
      FoundFile('A/[G] Unknown Show - 01.mkv', 100),
      FoundFile('A/[G] Tidewater Signal (01-12) [Batch].mkv', 100),
    ];
    final scan = await folders.scan(await shows());
    final got = {
      for (final m in scan.matched) m.file.path: (m.mediaId, m.episode)
    };
    expect(got['A/[G] Tidewater Signal - 03 [1080p].mkv'], (1, 3));
    expect(got['A/Paper/[G] PMC - 07.mkv'], (3, 7));
    expect(got['A/Kami no Tsuki-bu/08.mkv'], (3, 8));
    expect(got['A/Tidewater Signal/Season 2/04.mkv'], (2, 4));
    expect([for (final f in scan.unmatched) f.path], [
      'A/[G] Unknown Show - 01.mkv',
      'A/[G] Tidewater Signal (01-12) [Batch].mkv',
    ]);
  });

  test('a rescan records matches, keeps downloads and forgets gone files',
      () async {
    await folders.addFolder('A');
    disk['A'] = const [
      FoundFile('A/[G] Tidewater Signal - 03.mkv', 100),
      FoundFile('A/[G] Tidewater Signal - 04.mkv', 100),
    ];
    // Episode 4 was downloaded: the folder doesn't replace it.
    await eps.addEpisodeFile(
        mediaId: 1, episode: 4, path: 'store/4.mkv', size: 9,
        source: EpisodeSource.link);
    await folders.rescan(await shows());
    expect((await eps.fileHere(1, 3))!.source, 'folder');
    expect((await eps.fileHere(1, 4))!.path, 'store/4.mkv');

    final before = (await db.select(db.changes).get()).length;
    await folders.rescan(await shows());
    expect((await db.select(db.changes).get()).length, before,
        reason: 'an unchanged folder writes nothing');

    disk['A'] = const [];
    await folders.rescan(await shows());
    expect(await eps.fileHere(1, 3), isNull);
    expect(await eps.fileHere(1, 4), isNotNull);
  });

  test('a file matched by hand stays matched', () async {
    await folders.addFolder('A');
    disk['A'] = const [FoundFile('A/odd name 2.mkv', 5)];
    var scan = await folders.rescan(await shows());
    expect(scan.unmatched, hasLength(1));
    await folders.matchByHand('A/odd name 2.mkv', 3, 2);
    scan = await folders.rescan(await shows());
    expect(scan.unmatched, isEmpty);
    expect(scan.matched.single.byHand, isTrue);
    expect((await eps.fileHere(3, 2))!.path, 'A/odd name 2.mkv');
  });

  test('a number alone is an episode', () {
    final r = ReleaseName.parse('05.mkv');
    expect(r.episode, 5);
    expect(r.title, '');
  });
}
