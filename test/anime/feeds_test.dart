import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/feeds.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

const _now = 1765400000000;

AniListEntry _show(int id, String title,
        {int progress = 0, int? next, int episodes = 12}) =>
    AniListEntry(
      mediaId: id,
      titleRomaji: title,
      progress: progress,
      episodes: episodes,
      nextEpisode: next,
      listStatus: 'CURRENT',
      updatedAt: DateTime.fromMillisecondsSinceEpoch(_now, isUtc: true),
    );

void main() {
  final xml = File('test/fixtures/feeds/feed.xml').readAsStringSync();

  group('parseFeed', () {
    test('items with a torrent or a magnet', () {
      final items = parseFeed(xml);
      expect(items.map((i) => i.title), [
        '[Lanterns] Tidewater Signal - 06 (1080p) [ABCD1234].mkv',
        '[Other] Tidewater Signal - 06 (720p).mkv',
        '[Lanterns] Tidewater Signal - 05 (1080p).mkv',
        '[Lanterns] Kami no Tsuki-bu - 10 (1080p).mkv',
        '[Lanterns] Some Other Show - 01 (1080p).mkv',
      ]);
      expect(items[0].kind, RequestKind.torrent);
      expect(items[0].link, 'https://example.org/download/1001.torrent');
      expect(items[0].size, (1.4 * 1024 * 1024 * 1024).round());
      expect(items[1].kind, RequestKind.magnet);
      expect(items[1].link, startsWith('magnet:?xt=urn:btih:dddd'));
      expect(items[2].link, 'https://example.org/download/1003.torrent');
      expect(items[2].size, 1300000000);
      expect(items[3].kind, RequestKind.magnet);
    });

    test('not a feed', () {
      expect(() => parseFeed('<html><body>hi</body></html>'),
          throwsA(isA<FeedProblem>()));
      expect(() => parseFeed('not xml at all <'), throwsA(isA<FeedProblem>()));
    });

    test('sizes', () {
      expect(parseSize('700 MiB'), 700 * 1024 * 1024);
      expect(parseSize('1,5 GB'), (1.5 * 1024 * 1024 * 1024).round());
      expect(parseSize('12345'), 12345);
      expect(parseSize('big'), isNull);
    });
  });

  group('with a library', () {
    late AppDatabase db;
    late EpisodeRepository eps;
    late AnimeRepository anime;

    setUp(() async {
      db = AppDatabase.memory();
      final repo = LibraryRepository(db, HlcClock('pc', nowMillis: () => _now),
          deviceId: 'pc', nowMillis: () => _now);
      eps = EpisodeRepository(repo, nowMillis: () => _now);
      anime = AnimeRepository(repo);
      await anime.saveWatching([
        // Watched up to 4; 7 aired.
        _show(1, 'Tidewater Signal', progress: 4, next: 8),
        // Watched up to 9; 11 aired.
        _show(3, 'Kami no Tsuki-bu', progress: 9, next: 12, episodes: 24),
      ]);
    });
    tearDown(() => db.close());

    Future<List<AnimeShow>> shows() => anime.watchWatching().first;

    test('matchItems keeps episodes you need', () async {
      final offers = matchItems(
          feedId: 'f',
          feedName: 'My feed',
          items: parseFeed(xml),
          shows: await shows(),
          have: {(1, 5)});
      expect([for (final o in offers) '${o.mediaId}:${o.episodes}'], [
        '1:[6]',
        '1:[6]',
        '3:[10]',
      ]);
    });

    test('ranking: resolution, then the group you picked', () async {
      final offers = matchItems(
          feedId: 'f',
          feedName: 'My feed',
          items: parseFeed(xml),
          shows: await shows(),
          have: const {});
      final six = offers.where((o) => o.episodes.contains(6)).toList();
      expect(rankOffers(six).first.release.group, 'Lanterns');
      expect(rankOffers(six, resolution: 720).first.release.group, 'Other');
    });

    test('the service checks, records, offers, and downloads on click',
        () async {
      final f = await eps.addFeed('My feed', 'https://example.org/rss');
      await eps.addFeed('Broken', 'https://example.org/broken');
      final svc = FeedService(
        episodes: eps,
        anime: anime,
        fetch: (u) async => u.path == '/rss'
            ? xml
            : throw const FeedProblem('HTTP 404'),
      );
      addTearDown(svc.dispose);
      await svc.check();
      final feeds = await eps.feeds();
      expect(feeds.firstWhere((x) => x.id == f.id).matches, 4);
      expect(feeds.firstWhere((x) => x.id != f.id).error, 'HTTP 404');

      final offers = svc.offersNow;
      expect(offers.keys, unorderedEquals([1, 3]));
      expect(offers[1]!.first.episodes, [5], reason: 'watch order');
      final best = offers[1]!.firstWhere((o) => o.episodes.contains(6));
      expect(best.release.resolution, 1080);

      final r = await svc.download(best);
      expect(r.mediaId, 1);
      expect(r.episodeList, [6]);
      expect(await eps.repo.pref(FeedService.groupKey(1)), 'Lanterns');
      expect(svc.offersNow[1]!.any((o) => o.episodes.contains(6)), isFalse);

      // Asked for: not offered again.
      await svc.check();
      expect(svc.offersNow[1]!.any((o) => o.episodes.contains(6)), isFalse);

      svc.dismiss(svc.offersNow[3]!.single);
      expect(svc.offersNow.containsKey(3), isFalse);
    });
  });
}
