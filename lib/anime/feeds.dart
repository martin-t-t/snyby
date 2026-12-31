import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/anime_video_store.dart';
import '../data/repo/episode_repository.dart';
import '../video/feed_reader.dart';
import '../video/video_feeds.dart';
import '../video/video_store.dart' show VideoFeed, VideoRef;
import 'release_name.dart';

export '../video/feed_reader.dart';

/// An item that matched a show: the episodes of it you don't have.
class FeedOffer implements VideoOffer<int> {
  const FeedOffer({
    required this.feedId,
    required this.feedName,
    required this.item,
    required this.release,
    required this.mediaId,
    required this.episodes,
  });
  final String feedId;
  final String feedName;
  @override
  final FeedItem item;
  final ReleaseName release;
  final int mediaId;
  @override
  int get show => mediaId;

  /// The episodes it would bring that you still need.
  final List<int> episodes;
}

/// The offers among [items] (E5): items of a show on your list, with
/// episodes above your AniList progress, aired, and nowhere yet (no file,
/// no download running).
List<FeedOffer> matchItems({
  required String feedId,
  required String feedName,
  required List<FeedItem> items,
  required List<AnimeShow> shows,
  required Set<(int, int)> have,
}) {
  final titles = [
    for (final s in shows)
      ShowTitles(s.mediaId, [
        s.titleRomaji,
        if (s.titleEnglish != null) s.titleEnglish!,
        if (s.titleNative != null) s.titleNative!,
        ...s.synonymList,
      ])
  ];
  final byId = {for (final s in shows) s.mediaId: s};
  final out = <FeedOffer>[];
  for (final it in items) {
    if (isSubtitlesOnly(it.title, it.size)) continue;
    final r = ReleaseName.parse(it.title);
    if (r.episodes.isEmpty) continue;
    final id = matchShow(r, titles);
    final show = id == null ? null : byId[id];
    if (show == null) continue;
    final aired = show.aired;
    final need = [
      for (final e in r.episodes)
        if (e > show.progress &&
            (aired == null || e <= aired) &&
            !have.contains((show.mediaId, e)))
          e
    ];
    if (need.isEmpty) continue;
    out.add(FeedOffer(
        feedId: feedId,
        feedName: feedName,
        item: it,
        release: r,
        mediaId: show.mediaId,
        episodes: need));
  }
  return out;
}

/// Best first: the resolution you prefer, the group you last picked for the
/// show, single episodes before batches, the newest version, then the
/// earliest episode.
List<FeedOffer> rankOffers(List<FeedOffer> offers,
    {int resolution = 1080, String? group}) {
  int score(FeedOffer o) =>
      (o.release.resolution == resolution ? 8 : 0) +
      (group != null && o.release.group == group ? 4 : 0) +
      (o.release.batch ? 0 : 2) +
      (o.release.version ?? 1);
  return [...offers]
    ..sort((a, b) {
      final c = score(b).compareTo(score(a));
      // Then in watch order.
      return c != 0 ? c : a.episodes.first.compareTo(b.episodes.first);
    });
}

/// Anime's release feeds (see [VideoFeeds]), matched to your list.
class FeedService extends VideoFeeds<int, FeedOffer> {
  FeedService({
    required this.episodes,
    required this.anime,
    super.fetch,
    super.every,
    super.deadline,
  }) : super(store: AnimeVideoStore(episodes));

  final EpisodeRepository episodes;
  final AnimeRepository anime;

  /// Device prefs: the preferred resolution, and per show the group you
  /// last picked.
  static const resolutionKey = 'anime_resolution';
  static String groupKey(int mediaId) => 'anime_group_$mediaId';

  @override
  Future<List<FeedOffer> Function(VideoFeed, List<FeedItem>)> matcher(
      Set<VideoRef> have) async {
    final shows = await anime.watchWatching().first;
    final pairs = {for (final v in have) (int.parse(v.showId), v.number)};
    return (VideoFeed feed, List<FeedItem> items) => matchItems(
        feedId: feed.id,
        feedName: feed.name,
        items: items,
        shows: shows,
        have: pairs);
  }

  @override
  Future<List<FeedOffer>> rank(int show, List<FeedOffer> offers) async =>
      rankOffers(offers,
          resolution:
              int.tryParse(await store.pref(resolutionKey) ?? '') ?? 1080,
          group: await store.pref(groupKey(show)));

  /// Your click: the download is asked for, and the group remembered.
  Future<AnimeRequest> download(FeedOffer o) async {
    if (!isFeedLink(o.item.link)) {
      throw const FeedProblem('Only web links and magnets are downloaded '
          'from a feed.');
    }
    final r = await episodes.addRequest(
      kind: o.item.kind,
      link: o.item.link,
      title: o.item.title,
      mediaId: o.mediaId,
      episodes: o.episodes,
    );
    final g = o.release.group;
    if (g != null) await episodes.repo.setPref(groupKey(o.mediaId), g);
    drop((x) =>
        x.mediaId == o.mediaId && x.episodes.every(o.episodes.contains));
    return r;
  }
}
