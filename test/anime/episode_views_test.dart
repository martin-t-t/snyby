import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/episode_views.dart';
import 'package:snyby/anime/feeds.dart';
import 'package:snyby/anime/release_name.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';

AnimeShow _show({int progress = 4, int? next = 8}) => AnimeShow(
      id: '1',
      hlc: '',
      deleted: false,
      mediaId: 1,
      titleRomaji: 'Tidewater Signal',
      synonyms: '[]',
      episodes: 12,
      mediaStatus: 'RELEASING',
      nextEpisode: next,
      progress: progress,
      listStatus: 'CURRENT',
      updatedAt: 0,
      onList: true,
    );

AnimeEpisode _file(int ep, String device) => AnimeEpisode(
      id: '$device|1|$ep',
      hlc: '',
      deleted: false,
      deviceId: device,
      mediaId: 1,
      episode: ep,
      path: 'x',
      size: 1000,
      source: 'link',
      addedAt: 0,
    );

AnimeRequest _request(List<int> eps,
        {String state = 'downloading', int? size, int done = 0}) =>
    AnimeRequest(
      id: 'r${eps.join()}',
      hlc: '',
      deleted: false,
      kind: 'magnet',
      link: 'magnet:?xt=urn:btih:x',
      title: 'x',
      mediaId: 1,
      episodes: '[${eps.join(',')}]',
      state: state,
      sizeBytes: size,
      doneBytes: done,
      createdAt: 0,
      updatedAt: 0,
    );

FeedOffer _offer(int ep) => FeedOffer(
      feedId: 'f',
      feedName: 'Feed',
      item: FeedItem(
          title: '[G] Tidewater Signal - $ep (1080p).mkv',
          link: 'https://example.org/$ep.torrent',
          kind: RequestKind.torrent),
      release: ReleaseName.parse('[G] Tidewater Signal - $ep (1080p).mkv'),
      mediaId: 1,
      episodes: [ep],
    );

AnimeWatchData _watched(int ep, {bool done = true}) => AnimeWatchData(
      id: '1|$ep',
      hlc: '',
      deleted: false,
      mediaId: 1,
      episode: ep,
      positionMs: done ? 1400000 : 60000,
      durationMs: 1440000,
      watchedHere: done,
      playedAt: 0,
    );

void main() {
  test('episodes finished in SnyBy move "next" on', () {
    final positions = [_watched(5), _watched(6), _watched(7, done: false)];
    expect(progressWithWatched(_show(), positions), 6);
    final v = episodeViews(show: _show(), deviceId: 'pc', positions: positions);
    expect([for (final e in v) if (e.next) e.episode], [7]);
    expect(
        nextEpisode(
            show: _show(),
            deviceId: 'pc',
            positions: positions,
            files: [_file(7, 'pc')]),
        isA<NextReady>().having((r) => r.episode, 'episode', 7));
    // A gap doesn't count: 6 alone after progress 4 isn't the next.
    expect(progressWithWatched(_show(), [_watched(6)]), 4);
  });

  test('rows: where each episode is', () {
    final v = episodeViews(
      show: _show(),
      deviceId: 'pc',
      files: [_file(5, 'pc'), _file(3, 'phone')],
      requests: [_request([6]), _request([7], state: 'done')],
      offers: [_offer(7)],
    );
    expect(v.length, 8);
    expect(v[2].where, EpisodeWhere.elsewhere);
    expect(v[2].watchedOnAniList, isTrue);
    expect(v[4].where, EpisodeWhere.here);
    expect(v[4].next, isTrue);
    expect(v[5].where, EpisodeWhere.downloading);
    // A finished request doesn't count; the feed's offer does.
    expect(v[6].where, EpisodeWhere.offered);
    expect(v[7].aired, isFalse);
    expect(v[7].where, EpisodeWhere.none);
  });

  test('a card is drawn again only when what it says changes', () {
    NextEpisode? n(int done) => nextEpisode(
        show: _show(),
        deviceId: 'pc',
        requests: [_request([5], size: 200, done: done)]);
    expect(n(50), n(50));
    expect(n(50), isNot(n(51)));
    expect(const NextReady(5, here: true), isNot(const NextReady(6, here: true)));
    final o = _offer(5);
    expect(NextAvailable(5, o), NextAvailable(5, o));
  });

  test('the first file, download and offer of an episode count', () {
    final v = episodeViews(show: _show(), deviceId: 'pc', requests: [
      _request([5], done: 1),
      _request([5, 6], done: 2),
    ], offers: [
      _offer(6),
      _offer(6)
    ]);
    expect(v[4].request!.doneBytes, 1);
    expect(v[5].request!.doneBytes, 2);
    expect(v[5].offer, isNotNull);
  });

  test('the next episode: here, downloading, elsewhere, available', () {
    NextEpisode? n({
      List<AnimeEpisode> files = const [],
      List<AnimeRequest> requests = const [],
      List<FeedOffer> offers = const [],
    }) =>
        nextEpisode(
            show: _show(),
            deviceId: 'pc',
            files: files,
            requests: requests,
            offers: offers);

    expect(n(), isNull);
    expect(n(files: [_file(5, 'pc')]),
        isA<NextReady>().having((r) => r.here, 'here', isTrue));
    final d = n(requests: [_request([5, 6], size: 200, done: 50)]);
    expect(d, isA<NextDownloading>());
    expect((d! as NextDownloading).share, 0.25);
    expect(n(files: [_file(5, 'phone')]),
        isA<NextReady>().having((r) => r.here, 'here', isFalse));
    expect(n(offers: [_offer(5)]), isA<NextAvailable>());
    // Caught up: nothing aired to watch.
    expect(
        nextEpisode(show: _show(progress: 7), deviceId: 'pc', offers: [_offer(8)]),
        isNull);
  });
}
