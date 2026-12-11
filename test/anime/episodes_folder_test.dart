import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/episodes_folder.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/core/platform_paths.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

const _now = 1765400000000;

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late EpisodeRepository eps;
  late Directory tmp;

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('pc', nowMillis: () => _now),
        deviceId: 'pc', nowMillis: () => _now);
    eps = EpisodeRepository(repo, nowMillis: () => _now);
    tmp = Directory.systemTemp.createTempSync('snyby_epfolder_');
  });

  tearDown(() async {
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<File> write(String path, [int size = 10]) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsBytes(List.filled(size, 7));
    return f;
  }

  group('which folder', () {
    final lib = p.join('home', 'me', 'Music', 'SnyBy');
    final home = p.join('home', 'me');

    test('the folder chosen wins', () {
      expect(
          EpisodesFolder.pick(
              saved: p.join('D', 'Anime'),
              libraryRoot: lib,
              userProfile: home,
              downloaded: [p.join(lib, 'Anime', 'Show', 'Show - 01.mkv')]),
          p.join('D', 'Anime'));
    });

    test('a PC with episodes in the old folder keeps it', () {
      expect(
          EpisodesFolder.pick(
              saved: null,
              libraryRoot: lib,
              userProfile: home,
              downloaded: [p.join(lib, 'Anime', 'Show', 'Show - 01.mkv')]),
          p.join(lib, 'Anime'));
    });

    test('else Videos\\Anime, out of the music folder', () {
      expect(
          EpisodesFolder.pick(
              saved: '',
              libraryRoot: lib,
              userProfile: home,
              downloaded: [p.join('elsewhere', 'Show - 01.mkv')]),
          p.join(home, 'Videos', 'Anime'));
    });

    test('without a user folder, the old place', () {
      expect(
          EpisodesFolder.pick(
              saved: null, libraryRoot: lib, userProfile: '', downloaded: []),
          p.join(lib, 'Anime'));
    });

    test('decided once, from downloads only, then kept', () async {
      final libRoot = p.join(tmp.path, 'Music');
      // Your own folder's files in the old place don't count.
      await eps.addEpisodeFile(
          mediaId: 1,
          episode: 1,
          path: p.join(libRoot, 'Anime', 'Mine', 'Mine - 01.mkv'),
          size: 1,
          source: EpisodeSource.folder);
      final first = await EpisodesFolder.resolve(eps,
          libraryRoot: libRoot, userProfile: tmp.path);
      expect(first, p.join(tmp.path, 'Videos', 'Anime'));
      expect(await repo.pref(EpisodesFolder.prefKey), first);

      // A download in the old place now changes nothing: it was decided.
      await eps.addEpisodeFile(
          mediaId: 2,
          episode: 1,
          path: p.join(libRoot, 'Anime', 'Show', 'Show - 01.mkv'),
          size: 1,
          source: EpisodeSource.feed);
      expect(
          await EpisodesFolder.resolve(eps,
              libraryRoot: libRoot, userProfile: tmp.path),
          first);
    });

    test('an existing PC keeps the old folder, saved', () async {
      final libRoot = p.join(tmp.path, 'Music');
      await eps.addEpisodeFile(
          mediaId: 2,
          episode: 1,
          path: p.join(libRoot, 'Anime', 'Show', 'Show - 01.mkv'),
          size: 1,
          source: EpisodeSource.link);
      final got = await EpisodesFolder.resolve(eps,
          libraryRoot: libRoot, userProfile: tmp.path);
      expect(got, p.join(libRoot, 'Anime'));
      expect(await repo.pref(EpisodesFolder.prefKey), got);
    });

    test('PlatformPaths follows the folder set', () {
      final paths = PlatformPaths(libraryRoot: lib, appSupport: 'support');
      expect(paths.animeRoot, p.join(lib, 'Anime'));
      paths.animeRoot = p.join(home, 'Videos', 'Anime');
      expect(paths.animeRoot, p.join(home, 'Videos', 'Anime'));
    });
  });

  group('checking a folder', () {
    late String support, music, current;

    setUp(() {
      support = p.join(tmp.path, 'support');
      music = p.join(tmp.path, 'Music');
      current = p.join(music, 'Anime');
    });

    Future<String?> check(String to) => checkEpisodesFolder(to,
        from: current, appSupport: support, libraryRoot: music);

    test('a new writable folder is fine, and made', () async {
      final to = p.join(tmp.path, 'Videos', 'Anime');
      expect(await check(to), isNull);
      expect(Directory(to).existsSync(), isTrue);
      expect(Directory(to).listSync(), isEmpty);
    });

    test('the music folder itself is allowed', () async {
      expect(await check(music), isNull);
    });

    test('refused: the same, SnyBy\'s data, the song store, a drive',
        () async {
      expect(await check(current), isNotNull);
      expect(await check(support), isNotNull);
      expect(await check(p.join(support, 'anime_incoming')), isNotNull);
      expect(await check(p.join(music, 'objects', 'ab')), isNotNull);
      expect(await check(p.rootPrefix(tmp.path)), isNotNull);
    });

    test('refused: a folder SnyBy cannot write to', () async {
      // A file where the folder should be.
      final blocker = await write(p.join(tmp.path, 'file'));
      expect(await check(p.join(blocker.path, 'Anime')), isNotNull);
    });
  });

  group('moving episodes', () {
    late String from, to;

    setUp(() {
      from = p.join(tmp.path, 'Music', 'Anime');
      to = p.join(tmp.path, 'Videos', 'Anime');
    });

    Future<AnimeEpisode> saved(int ep, String path,
        {EpisodeSource source = EpisodeSource.feed, int size = 10}) async {
      await write(path, size);
      return eps.addEpisodeFile(
          mediaId: 7, episode: ep, path: path, size: size, source: source);
    }

    test('downloads move, keep their place under the show, and are '
        'recorded; your own files stay', () async {
      final a = await saved(1, p.join(from, 'Show', 'Show - 01.mkv'));
      await saved(2, p.join(from, 'Show', 'Show - 02.mkv'),
          source: EpisodeSource.link);
      final mine = await saved(3, p.join(from, 'Mine', 'Show 03.mkv'),
          source: EpisodeSource.folder);
      final other =
          await saved(4, p.join(tmp.path, 'Elsewhere', 'Show - 04.mkv'));
      // Not SnyBy's: stays.
      final stray = await write(p.join(from, 'Show', 'notes.txt'));

      final files = await eps.filesHere();
      expect(episodesIn(from, files).map((e) => e.episode), [1, 2]);
      final steps = <(int, int)>[];
      final r = await moveEpisodes(
          from: from,
          to: to,
          files: files,
          record: eps.moveEpisodeFile,
          onProgress: (d, t) => steps.add((d, t)));

      expect((r.moved, r.missing, r.failed), (2, 0, 0));
      expect(steps.last, (2, 2));
      expect(File(a.path).existsSync(), isFalse);
      final now1 = await eps.fileHere(7, 1);
      expect(now1!.path, p.join(to, 'Show', 'Show - 01.mkv'));
      expect(File(now1.path).lengthSync(), 10);
      expect(now1.source, EpisodeSource.feed.name);
      expect(now1.addedAt, a.addedAt);
      expect((await eps.fileHere(7, 2))!.path,
          p.join(to, 'Show', 'Show - 02.mkv'));
      expect((await eps.fileHere(7, 3))!.path, mine.path);
      expect(File(mine.path).existsSync(), isTrue);
      expect((await eps.fileHere(7, 4))!.path, other.path);
      expect(stray.existsSync(), isTrue);
      expect(Directory(from).existsSync(), isTrue);
    });

    test('the show folder left empty goes; the old folder stays', () async {
      await saved(1, p.join(from, 'Show', 'Show - 01.mkv'));
      await moveEpisodes(
          from: from,
          to: to,
          files: await eps.filesHere(),
          record: eps.moveEpisodeFile);
      expect(Directory(p.join(from, 'Show')).existsSync(), isFalse);
      expect(Directory(from).existsSync(), isTrue);
    });

    test('another file in the way: saved next to it as (2)', () async {
      await saved(1, p.join(from, 'Show', 'Show - 01.mkv'));
      final there =
          await write(p.join(to, 'Show', 'Show - 01.mkv'), 3);
      final r = await moveEpisodes(
          from: from,
          to: to,
          files: await eps.filesHere(),
          record: eps.moveEpisodeFile);
      expect(r.moved, 1);
      expect(there.lengthSync(), 3);
      expect((await eps.fileHere(7, 1))!.path,
          p.join(to, 'Show', 'Show - 01 (2).mkv'));
    });

    test('again after an interruption: the moved file is recorded', () async {
      final row = await saved(1, p.join(from, 'Show', 'Show - 01.mkv'));
      // Moved, but SnyBy stopped before recording it.
      await write(p.join(to, 'Show', 'Show - 01.mkv'));
      File(row.path).deleteSync();
      final r = await moveEpisodes(
          from: from,
          to: to,
          files: await eps.filesHere(),
          record: eps.moveEpisodeFile);
      expect((r.moved, r.missing), (1, 0));
      expect((await eps.fileHere(7, 1))!.path,
          p.join(to, 'Show', 'Show - 01.mkv'));
    });

    test('an identical copy already there: the original goes, once',
        () async {
      await saved(1, p.join(from, 'Show', 'Show - 01.mkv'));
      await write(p.join(to, 'Show', 'Show - 01.mkv'));
      final r = await moveEpisodes(
          from: from,
          to: to,
          files: await eps.filesHere(),
          record: eps.moveEpisodeFile);
      expect(r.moved, 1);
      expect(File(p.join(to, 'Show', 'Show - 01 (2).mkv')).existsSync(),
          isFalse);
      expect(File(p.join(from, 'Show', 'Show - 01.mkv')).existsSync(),
          isFalse);
    });

    test('a file gone from disk is left as it was', () async {
      final row = await saved(1, p.join(from, 'Show', 'Show - 01.mkv'));
      File(row.path).deleteSync();
      final r = await moveEpisodes(
          from: from,
          to: to,
          files: await eps.filesHere(),
          record: eps.moveEpisodeFile);
      expect((r.moved, r.missing), (0, 1));
      expect((await eps.fileHere(7, 1))!.path, row.path);
    });
  });
}
