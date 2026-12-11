import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import 'feeds.dart';
import 'release_name.dart';

/// What to look for: a show's episodes [from]–[to], from one group (or
/// any) at one resolution (or any). Like nyaascraper: single episodes, not
/// batches, the best release of each.
class ReleaseQuery {
  const ReleaseQuery({
    required this.text,
    required this.from,
    required this.to,
    this.group,
    this.resolution,
  });

  /// What nyaa.si is searched for: usually the show's title.
  final String text;
  final int from;
  final int to;

  /// The release group as it appears in names ("SubsPlease"); null: any.
  final String? group;

  /// 1080, 720, 480; null: any.
  final int? resolution;

  /// The words sent to nyaa.si: the title, then the group and resolution,
  /// which nyaa matches as words too.
  String get words => [
        text.trim(),
        if (group != null && group!.trim().isNotEmpty) group!.trim(),
        if (resolution != null) '${resolution}p',
      ].join(' ');
}

/// One episode asked for: the release found for it, or none.
class EpisodeFind {
  const EpisodeFind(this.episode, {this.item, this.release});
  final int episode;
  final FeedItem? item;
  final ReleaseName? release;

  bool get found => item != null;
}

/// nyaa.si's search as RSS, in Anime › English-translated, no filter.
Uri nyaaSearchUrl(String words) => Uri.https('nyaa.si', '/', {
      'page': 'rss',
      'q': words,
      'c': '1_2',
      'f': '0',
    });

/// Searches nyaa.si for [q] and returns a row per episode of the range
/// you don't [have], with the best release found for it. An RSS answer
/// holds the latest 75 results: episodes still missing after it are
/// searched one by one (up to [maxSingle], [pause] apart, gently).
Future<List<EpisodeFind>> findReleases({
  required AnimeShow show,
  required ReleaseQuery q,
  required FetchText fetch,
  Set<int> have = const {},
  int maxSingle = 12,
  Duration pause = const Duration(milliseconds: 500),
}) async {
  final wanted = [
    for (var e = q.from; e <= q.to; e++)
      if (!have.contains(e)) e
  ];
  if (wanted.isEmpty) return const [];
  final best = <int, (FeedItem, ReleaseName)>{};
  void take(List<FeedItem> items) {
    for (final (e, it, r) in pickReleases(show: show, q: q, items: items)) {
      if (!wanted.contains(e)) continue;
      final old = best[e];
      if (old == null || _better(it, r, old.$1, old.$2)) best[e] = (it, r);
    }
  }

  take(parseFeed(await fetch(nyaaSearchUrl(q.words))));
  final missing = [
    for (final e in wanted)
      if (!best.containsKey(e)) e
  ];
  if (missing.length <= maxSingle) {
    for (final e in missing) {
      await Future<void>.delayed(pause);
      final words = '${q.words} ${e.toString().padLeft(2, '0')}';
      try {
        take(parseFeed(await fetch(nyaaSearchUrl(words))));
      } on FeedProblem {
        // That episode stays "not found".
      }
    }
  }
  return [
    for (final e in wanted)
      EpisodeFind(e, item: best[e]?.$1, release: best[e]?.$2),
  ];
}

/// The items of [items] that are one episode of [show], from the group and
/// at the resolution asked for: (episode, item, name). Batches are left
/// out.
List<(int, FeedItem, ReleaseName)> pickReleases({
  required AnimeShow show,
  required ReleaseQuery q,
  required List<FeedItem> items,
}) {
  final titles = [
    ShowTitles(show.mediaId, [
      show.titleRomaji,
      if (show.titleEnglish != null) show.titleEnglish!,
      if (show.titleNative != null) show.titleNative!,
      ...show.synonymList,
      // The text you searched for counts as one of its names.
      q.text,
    ])
  ];
  final group = q.group?.trim().toLowerCase();
  return [
    for (final it in items)
      if (ReleaseName.parse(it.title) case final r
          when r.episode != null &&
              !r.batch &&
              r.episodeEnd == null &&
              r.episode! >= q.from &&
              r.episode! <= q.to &&
              (group == null ||
                  group.isEmpty ||
                  r.group?.toLowerCase() == group) &&
              (q.resolution == null || r.resolution == q.resolution) &&
              matchShow(r, titles) == show.mediaId)
        (r.episode!, it, r),
  ];
}

/// A newer version first (v2 replaces v1), then the most seeders.
bool _better(FeedItem a, ReleaseName ra, FeedItem b, ReleaseName rb) {
  final va = ra.version ?? 1, vb = rb.version ?? 1;
  if (va != vb) return va > vb;
  return (a.seeders ?? 0) > (b.seeders ?? 0);
}
