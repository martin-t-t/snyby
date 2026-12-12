import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/episode_copy.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

const _now = 1765400000000;

AnimeEpisode _onPc(int ep, {int size = 10}) => AnimeEpisode(
      id: 'pc|7|$ep',
      hlc: '0',
      deleted: false,
      deviceId: 'pc',
      mediaId: 7,
      episode: ep,
      path: r'D:\Anime\Show\[Group] Show - 0' '$ep [1080p].mkv',
      size: size,
      source: 'feed',
      addedAt: _now,
    );

void main() {
  late AppDatabase db;
  late EpisodeRepository eps;
  late Directory root;

  setUp(() async {
    db = AppDatabase.memory();
    final repo = LibraryRepository(db, HlcClock('phone', nowMillis: () => _now),
        deviceId: 'phone', nowMillis: () => _now);
    eps = EpisodeRepository(repo, nowMillis: () => _now);
    root = Directory.systemTemp.createTempSync('snyby_copy_');
  });

  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });

  test('a copy lands in the show folder under its own name, and is recorded',
      () async {
    final got = <(int, int?)>[];
    final copier = EpisodeCopier(
      eps: eps,
      animeRoot: root.path,
      fetch: (device, id, ep, dest, {onProgress}) async {
        expect(device, 'pc');
        expect((id, ep), (7, 3));
        expect(dest.path, endsWith('.part'));
        await dest.writeAsBytes(List.filled(10, 1));
        onProgress?.call(10, 10);
        got.add((10, 10));
      },
    );
    await copier.copy(_onPc(3));
    final row = await eps.fileHere(7, 3);
    expect(row, isNotNull);
    expect(row!.source, EpisodeSource.copy.name);
    expect(p.basename(row.path), '[Group] Show - 03 [1080p].mkv');
    expect(File(row.path).lengthSync(), 10);
    expect(copier.copyOf(7, 3), isNull);
    expect(got, isNotEmpty);
  });

  test('a failed copy keeps its error and can be retried', () async {
    var fail = true;
    final copier = EpisodeCopier(
      eps: eps,
      animeRoot: root.path,
      fetch: (device, id, ep, dest, {onProgress}) async {
        if (fail) throw const SocketException('no route');
        await dest.writeAsBytes(List.filled(10, 1));
      },
    );
    await copier.copy(_onPc(4));
    expect(copier.copyOf(7, 4)?.error, contains('can’t be reached'));
    expect(await eps.fileHere(7, 4), isNull);
    fail = false;
    await copier.copy(_onPc(4));
    expect(copier.copyOf(7, 4), isNull);
    expect(await eps.fileHere(7, 4), isNotNull);
  });

  test('a short copy is not recorded', () async {
    final copier = EpisodeCopier(
      eps: eps,
      animeRoot: root.path,
      fetch: (device, id, ep, dest, {onProgress}) =>
          dest.writeAsBytes(List.filled(4, 1)),
    );
    await copier.copy(_onPc(5));
    expect(copier.copyOf(7, 5)?.error, isNotNull);
    expect(await eps.fileHere(7, 5), isNull);
  });

  test('removing a copy deletes the file and the record', () async {
    final copier = EpisodeCopier(
      eps: eps,
      animeRoot: root.path,
      fetch: (device, id, ep, dest, {onProgress}) =>
          dest.writeAsBytes(List.filled(10, 1)),
    );
    await copier.copy(_onPc(6));
    final row = (await eps.fileHere(7, 6))!;
    await copier.remove(row);
    expect(File(row.path).existsSync(), isFalse);
    expect(await eps.fileHere(7, 6), isNull);
  });

  test('a stale path is found again in the show folder', () async {
    final dir = Directory(showFolder(root.path, 7))..createSync();
    File(p.join(dir.path, 'ep.mkv')).writeAsStringSync('x');
    final row = _onPc(1).copyWith(path: '/old/container/Anime/7/ep.mkv');
    expect(episodeFileHere(root.path, row), p.join(dir.path, 'ep.mkv'));
    expect(episodeFileHere(root.path, row.copyWith(path: '/x/none.mkv')),
        isNull);
  });

  test('a download filed by show name is found after an iOS update', () async {
    // Filed as <root>/<Show>/<Show> - 06.mkv, in a container that moved.
    final dir = Directory(p.join(root.path, 'Tidewater Signal'))..createSync();
    final file = File(p.join(dir.path, 'Tidewater Signal - 06.mkv'))
      ..writeAsStringSync('x');
    final row = _onPc(6).copyWith(
        path: '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/'
            'Anime/Tidewater Signal/Tidewater Signal - 06.mkv');
    expect(episodeFileHere(root.path, row), file.path);
  });

  test('as a last resort, any folder right inside the root', () async {
    final dir = Directory(p.join(root.path, 'Renamed Show'))..createSync();
    final file = File(p.join(dir.path, 'Show - 02.mkv'))
      ..writeAsStringSync('x');
    final row = _onPc(2).copyWith(path: '/old/Anime/Old Name/Show - 02.mkv');
    expect(episodeFileHere(root.path, row), file.path);
    // Never outside the root, whatever the path says.
    expect(
        episodeFileHere(root.path, row.copyWith(path: '/old/Anime/../..')),
        isNull);
  });

  test('a path that still exists is kept as it is', () async {
    final file = File(p.join(root.path, 'elsewhere.mkv'))
      ..writeAsStringSync('x');
    expect(episodeFileHere(root.path, _onPc(3).copyWith(path: file.path)),
        file.path);
  });
}
