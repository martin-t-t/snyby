import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/episode_files.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

AnimeShow _show(int id, String title) => AnimeShow(
      id: '$id',
      hlc: '',
      deleted: false,
      mediaId: id,
      titleRomaji: title,
      synonyms: '[]',
      episodes: 12,
      mediaStatus: 'RELEASING',
      progress: 0,
      listStatus: 'CURRENT',
      updatedAt: 0,
      onList: true,
    );

AnimeEpisode _file(int mediaId, int ep,
        {String device = 'pc', int size = 100, bool deleted = false}) =>
    AnimeEpisode(
      id: '$device|$mediaId|$ep',
      hlc: '',
      deleted: deleted,
      deviceId: device,
      mediaId: mediaId,
      episode: ep,
      path: 'x$mediaId-$ep.mkv',
      size: size,
      source: 'feed',
      addedAt: 0,
    );

void main() {
  group('groupFilesByShow', () {
    test('by show title, episodes in order, this device only', () {
      final groups = groupFilesByShow([
        _file(2, 3, size: 300),
        _file(1, 2),
        _file(2, 1, size: 100),
        _file(1, 1, device: 'phone'),
        _file(1, 4, deleted: true),
        _file(3, 1, size: 50),
      ], deviceId: 'pc', shows: {
        1: _show(1, 'beta'),
        2: _show(2, 'Alpha'),
      });
      expect([for (final g in groups) g.title], ['Alpha', 'beta', 'Show 3']);
      expect([for (final f in groups[0].files) f.episode], [1, 3]);
      expect(groups[0].bytes, 400);
      expect([for (final f in groups[1].files) f.episode], [2]);
      expect(totalBytes(groups), 550);
    });

    test('nothing here: no group', () {
      expect(groupFilesByShow([_file(1, 1, device: 'phone')], deviceId: 'pc'),
          isEmpty);
      expect(totalBytes(const []), 0);
    });
  });

  group('deleteEpisodeFiles', () {
    late AppDatabase db;
    late EpisodeRepository eps;
    late Directory dir;

    setUp(() {
      db = AppDatabase.memory();
      final repo = LibraryRepository(db, HlcClock('pc'), deviceId: 'pc');
      eps = EpisodeRepository(repo);
      dir = Directory.systemTemp.createTempSync('snyby_files_');
    });
    tearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });

    Future<AnimeEpisode> add(int ep, {bool onDisk = true}) async {
      final path = p.join(dir.path, 'ep$ep.mkv');
      if (onDisk) File(path).writeAsBytesSync([1, 2, 3]);
      return eps.addEpisodeFile(
          mediaId: 7, episode: ep, path: path, size: 3,
          source: EpisodeSource.feed);
    }

    test('deletes the file and forgets it', () async {
      final a = await add(1);
      final b = await add(2);
      final failed = await deleteEpisodeFiles(eps, dir.path, [a]);
      expect(failed, isEmpty);
      expect(File(a.path).existsSync(), isFalse);
      expect(File(b.path).existsSync(), isTrue);
      expect(await eps.fileHere(7, 1), isNull);
      expect(await eps.fileHere(7, 2), isNotNull);
    });

    test('a file already gone is only forgotten', () async {
      final a = await add(1, onDisk: false);
      expect(await deleteEpisodeFiles(eps, dir.path, [a]), isEmpty);
      expect(await eps.fileHere(7, 1), isNull);
    });

    test("another device's file is left alone", () async {
      final a = await add(1);
      final theirs = a.copyWith(deviceId: 'phone', id: 'phone|7|1');
      expect(await deleteEpisodeFiles(eps, dir.path, [theirs]), isEmpty);
      expect(File(a.path).existsSync(), isTrue);
      expect(await eps.fileHere(7, 1), isNotNull);
    });

    test("a show's files all go at once", () async {
      final all = [await add(1), await add(2), await add(3)];
      expect(await deleteEpisodeFiles(eps, dir.path, all), isEmpty);
      expect(await eps.filesHere(), isEmpty);
      expect(dir.listSync(), isEmpty);
    });
  });
}
