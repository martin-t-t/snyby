import 'dart:async';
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

    test('only web links and magnets: never a path or a share', () {
      const feed = '''<rss><channel>
<item><title>[G] A - 01.mkv</title>
  <enclosure url="C:\\Users\\me\\evil.torrent" length="10"/></item>
<item><title>[G] A - 02.mkv</title>
  <link>\\\\server\\share\\x.torrent</link></item>
<item><title>[G] A - 03.mkv</title>
  <link>file:///etc/x.torrent</link></item>
<item><title>[G] A - 04.mkv</title>
  <link>//server/share/download/x.torrent</link></item>
<item><title>[G] A - 05.mkv</title>
  <enclosure url="/home/me/x.torrent"/>
  <link>HTTPS://example.org/download/5.torrent</link></item>
<item><title>[G] A - 06.mkv</title>
  <enclosure url="ftp://example.org/6.torrent"/>
  <link>MAGNET:?xt=urn:btih:ffffffffffffffffffffffffffffffffffffffff</link></item>
</channel></rss>''';
      final items = parseFeed(feed);
      expect(items.map((i) => i.title),
          ['[G] A - 05.mkv', '[G] A - 06.mkv']);
      expect(items[0].link, 'HTTPS://example.org/download/5.torrent');
      expect(items[0].kind, RequestKind.torrent);
      expect(items[1].kind, RequestKind.magnet);
      expect(isFeedLink(r'C:\x.torrent'), isFalse);
      expect(isFeedLink(r'\\host\x.torrent'), isFalse);
      expect(isFeedLink('http://example.org/x.torrent'), isTrue);
      expect(isFeedLink('magnet:?xt=urn:btih:abc'), isTrue);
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

    test('a feed that never answers fails, and checks go on', () async {
      final f = await eps.addFeed('Endless', 'https://example.org/slow');
      var calls = 0;
      final svc = FeedService(
        episodes: eps,
        anime: anime,
        deadline: const Duration(milliseconds: 100),
        fetch: (u) {
          calls++;
          return Completer<String>().future;
        },
      );
      addTearDown(svc.dispose);
      await svc.check();
      expect((await eps.feeds()).firstWhere((x) => x.id == f.id).error,
          contains('too long'));
      // Not stuck "checking": the next check runs.
      await svc.check();
      expect(calls, 2);
    });
  });

  group('fetchFeedOverHttp', () {
    late HttpServer server;
    late String base;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        final res = req.response;
        try {
          switch (req.uri.path) {
            case '/rss':
              res.write('<rss><channel></channel></rss>');
            case '/big':
              res.add(List.filled(4000, 0x20));
            case '/silent':
              res.bufferOutput = false;
              res.write('<rss>');
              await res.flush();
              await Future<void>.delayed(const Duration(seconds: 3));
            case '/drip':
              res.bufferOutput = false;
              for (var i = 0; i < 60; i++) {
                res.write(' ');
                await res.flush();
                await Future<void>.delayed(const Duration(milliseconds: 50));
              }
            case '/404':
              res.statusCode = 404;
          }
          await res.close();
        } on Object {
          // The client went away.
        }
      });
    });
    tearDown(() => server.close(force: true));

    test('reads a feed', () async {
      expect(await fetchFeedOverHttp(Uri.parse('$base/rss')), contains('rss'));
    });

    test('a status other than 200 says so', () async {
      await expectLater(
          fetchFeedOverHttp(Uri.parse('$base/404')),
          throwsA(isA<FeedProblem>()
              .having((e) => e.message, 'message', 'HTTP 404')));
    });

    test('too much is refused', () async {
      await expectLater(
          fetchFeedOverHttp(Uri.parse('$base/big'), maxBytes: 1000),
          throwsA(isA<FeedProblem>()
              .having((e) => e.message, 'message', contains('too much'))));
    });

    test('a server that stops sending fails', () async {
      await expectLater(
          fetchFeedOverHttp(Uri.parse('$base/silent'),
              stall: const Duration(milliseconds: 200)),
          throwsA(isA<FeedProblem>()
              .having((e) => e.message, 'message', contains('too long'))));
    });

    test('a server that drips forever meets the deadline', () async {
      final sw = Stopwatch()..start();
      await expectLater(
          fetchFeedOverHttp(Uri.parse('$base/drip'),
              deadline: const Duration(milliseconds: 300)),
          throwsA(isA<FeedProblem>()
              .having((e) => e.message, 'message', contains('too long'))));
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });
}
