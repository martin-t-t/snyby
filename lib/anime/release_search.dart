import 'package:flutter/foundation.dart';

import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import 'feeds.dart';
import 'release_name.dart';

/// The words nyaa.si is searched for, from a show's [title]. nyaa wants
/// every word in a name, so season words ("2nd & 3rd STAGE", "Season 2",
/// "Part 2") and punctuation are left out: groups seldom write them alike.
String searchWords(String title) {
  final t = title
      .replaceAll(RegExp(r"['’`]"), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
  final drop = RegExp(
      r'^(?:\d{1,2}(?:st|nd|rd|th)|season|stage|part|cour|\d{1,2})$',
      caseSensitive: false);
  final words = [
    for (final w in t.split(' '))
      if (w.isNotEmpty && !drop.hasMatch(w)) w
  ];
  // A title made only of such words: keep it as it was.
  return words.isEmpty ? t : words.join(' ');
}

/// nyaa.si's search as RSS, in Anime › English-translated, no filter;
/// newest first, or [bySeeders] (batches, often older, come up then).
Uri nyaaSearchUrl(String words, {bool bySeeders = false}) =>
    Uri.https('nyaa.si', '/', {
      'page': 'rss',
      'q': words,
      'c': '1_2',
      'f': '0',
      if (bySeeders) ...{'s': 'seeders', 'o': 'desc'},
    });

/// The group that made a release: `[Group]` in front, else `[Group]` at
/// the end, else a scene-style `-GROUP` suffix; null when the name says
/// none.
String? releaseGroup(ReleaseName r) {
  if (r.group != null && r.group!.trim().isNotEmpty) return r.group!.trim();
  final raw = r.raw.trim();
  final tail = RegExp(r'\[([A-Za-z][\w.\- ]{0,24})\]$').firstMatch(raw);
  if (tail != null) {
    final g = tail.group(1)!.trim();
    final tag = RegExp(r'^\d{3,4}p$|^[0-9A-Fa-f]{8}$|sub|audio|dual|multi|web|'
        r'hevc|x26|weekly|batch', caseSensitive: false);
    if (!tag.hasMatch(g)) return g;
  }
  final scene = RegExp(r'-([A-Za-z][A-Za-z0-9]{1,15})(?=\s*(?:\(|\[|$))')
      .allMatches(raw)
      .toList();
  return scene.isEmpty ? null : scene.last.group(1);
}

/// One release of one episode, numbered as on AniList.
class GroupRelease {
  const GroupRelease(this.episode, this.item, this.release);

  /// The episode on AniList: the release's number less its group's
  /// offset.
  final int episode;
  final FeedItem item;
  final ReleaseName release;
}

/// One group's releases of a show at one resolution: the best of each
/// episode.
class ReleaseGroup {
  ReleaseGroup(this.name, this.resolution, this.offset, this.episodes);

  final String name;
  final int? resolution;

  /// What the group adds to AniList's numbers: groups that count from a
  /// show's first part, or by season ("S06E12"), call episode 1 of this
  /// part 2 or more.
  final int offset;
  final Map<int, GroupRelease> episodes;

  String get key => '$name|${resolution ?? ''}';

  String get label => [
        name,
        if (resolution != null) '${resolution}p',
        '${episodes.length} ${episodes.length == 1 ? 'episode' : 'episodes'}',
      ].join(' · ');

  int get seeders =>
      episodes.values.fold(0, (n, e) => n + (e.item.seeders ?? 0));
}

/// A release of several episodes: a range ("01-12"), a season pack
/// ("S01") or a complete series.
class BatchRelease {
  const BatchRelease(this.item, this.release, this.group);
  final FeedItem item;
  final ReleaseName release;
  final String group;

  /// The episodes it says it holds, by its own numbers; empty when it
  /// doesn't say (a season pack, "Complete").
  List<int> get episodes => release.episodeEnd != null ? release.episodes : const [];

  String get range => episodes.isEmpty
      ? 'all episodes'
      : 'episodes ${episodes.first}–${episodes.last}';
}

final _packWord = RegExp(
    r'\bS\d{1,2}\b(?!\s?E\d)|\bseason\s*\d|\bcomplete\b|\bbatch\b',
    caseSensitive: false);

/// Whether [r] is a release of several episodes.
bool isBatch(ReleaseName r) =>
    r.batch ||
    r.episodeEnd != null ||
    (r.episode == null && _packWord.hasMatch(r.raw));

/// The batches of [show] among [items], most seeders first (at most
/// [max]). A Season 2 show leaves out other seasons' packs.
List<BatchRelease> batchReleases({
  required AnimeShow show,
  required Iterable<FeedItem> items,
  int max = 6,
}) {
  final season = showSeason(show);
  final titles = [
    ShowTitles(show.mediaId, [
      show.titleRomaji,
      if (show.titleEnglish != null) show.titleEnglish!,
      ...show.synonymList,
    ])
  ];
  final seen = <String>{};
  final out = <BatchRelease>[
    for (final it in items)
      if (seen.add(it.link))
        if (ReleaseName.parse(it.title) case final r
            when isBatch(r) &&
                (season == null ||
                    r.season == season ||
                    matchShow(r, titles) == show.mediaId))
          BatchRelease(it, r, releaseGroup(r) ?? noGroup),
  ]..sort((a, b) => (b.item.seeders ?? 0).compareTo(a.item.seeders ?? 0));
  return out.take(max).toList();
}

/// The name groups give releases without one.
const noGroup = 'No group';

final _seasonWord = RegExp(
    r'\b(?:season\s*(\d{1,2})|(\d{1,2})(?:st|nd|rd|th)\s+season)\b',
    caseSensitive: false);

/// The season a show's titles name ("Season 2"), when more than 1.
int? showSeason(AnimeShow show) {
  for (final t in [
    show.titleRomaji,
    if (show.titleEnglish != null) show.titleEnglish!,
  ]) {
    if (_seasonWord.firstMatch(t) case final m?) {
      final n = int.parse(m.group(1) ?? m.group(2)!);
      if (n > 1) return n;
    }
  }
  return null;
}

/// Sorts nyaa.si's [items] into groups (one per group and resolution) of
/// single-episode releases of [show]; batches are left out. Most episodes
/// first, then [resolution], then the most seeders.
List<ReleaseGroup> groupReleases({
  required AnimeShow show,
  required Iterable<FeedItem> items,
  int? resolution,
}) {
  final season = showSeason(show);
  final titles = [
    ShowTitles(show.mediaId, [
      show.titleRomaji,
      if (show.titleEnglish != null) show.titleEnglish!,
      ...show.synonymList,
    ])
  ];
  final byGroup = <String, List<(FeedItem, ReleaseName)>>{};
  final names = <String, (String, int?)>{};
  for (final it in items) {
    final r = ReleaseName.parse(it.title);
    if (r.episode == null || isBatch(r)) continue;
    // A show's Season 2: another season's releases are not of it.
    if (season != null &&
        r.season != season &&
        matchShow(r, titles) != show.mediaId) {
      continue;
    }
    final g = releaseGroup(r) ?? noGroup;
    final key = '$g|${r.resolution ?? ''}';
    names[key] = (g, r.resolution);
    (byGroup[key] ??= []).add((it, r));
  }
  final last = show.aired;
  final groups = <ReleaseGroup>[];
  for (final MapEntry(:key, :value) in byGroup.entries) {
    var top = 0;
    for (final (_, r) in value) {
      if (r.episode! > top) top = r.episode!;
    }
    final offset = last != null && last > 0 && top > last ? top - last : 0;
    final best = <int, GroupRelease>{};
    for (final (it, r) in value) {
      final ep = r.episode! - offset;
      if (ep < 1) continue;
      final old = best[ep];
      if (old == null || _better(it, r, old.item, old.release)) {
        best[ep] = GroupRelease(ep, it, r);
      }
    }
    if (best.isEmpty) continue;
    final (name, res) = names[key]!;
    groups.add(ReleaseGroup(name, res, offset, best));
  }
  groups.sort((a, b) {
    final n = b.episodes.length.compareTo(a.episodes.length);
    if (n != 0) return n;
    final ra = a.resolution == resolution, rb = b.resolution == resolution;
    if (ra != rb) return ra ? -1 : 1;
    return b.seeders.compareTo(a.seeders);
  });
  return groups;
}

/// A newer version first (v2 replaces v1), then the most seeders.
bool _better(FeedItem a, ReleaseName ra, FeedItem b, ReleaseName rb) {
  final va = ra.version ?? 1, vb = rb.version ?? 1;
  if (va != vb) return va > vb;
  return (a.seeders ?? 0) > (b.seeders ?? 0);
}

String _problem(Object e) =>
    'nyaa.si didn’t answer: ${e is FeedProblem ? e.message : e}';

/// A show's releases on nyaa.si, by group, for its page: one search finds
/// the groups; picking one searches that group alone, then each aired
/// episode it still lacks (up to [maxSingle], [pause] apart, gently).
class ReleaseBrowser extends ChangeNotifier {
  ReleaseBrowser({
    required this.show,
    required this.fetch,
    this.maxSingle = 12,
    this.pause = const Duration(milliseconds: 500),
  });

  final AnimeShow show;
  final FetchText fetch;
  final int maxSingle;
  final Duration pause;

  /// When the search was made, to search again after a while.
  DateTime? startedAt;
  bool searching = false;
  String? problem;
  List<ReleaseGroup> groups = const [];

  /// Batches of every group, most seeders first.
  List<BatchRelease> batches = const [];
  String? selected;
  int? resolution;

  final _items = <String, FeedItem>{};
  final _deep = <String>{};
  String _words = '';
  bool _disposed = false;

  /// The group shown, or null.
  ReleaseGroup? get current {
    for (final g in groups) {
      if (g.key == selected) return g;
    }
    return null;
  }

  /// "only in a full season" or "only in a batch" when nobody released
  /// [episode] alone and a batch has it; null otherwise, and while the
  /// search goes on.
  String? onlyIn(int episode) {
    if (searching || groups.any((g) => g.episodes.containsKey(episode))) {
      return null;
    }
    final total = show.episodes;
    var some = false;
    for (final b in batches) {
      final held = b.episodes;
      if (held.isEmpty ||
          (total != null && held.first <= 1 && held.last >= total)) {
        return 'only in a full season';
      }
      some = some || held.contains(episode);
    }
    return some ? 'only in a batch' : null;
  }

  Future<List<FeedItem>> _search(String words, {bool bySeeders = false}) async =>
      parseFeed(await fetch(nyaaSearchUrl(words, bySeeders: bySeeders)));

  void _take(List<FeedItem> items) {
    for (final it in items) {
      if (!isSubtitlesOnly(it.title, it.size)) _items[it.link] = it;
    }
    groups =
        groupReleases(show: show, items: _items.values, resolution: resolution);
    batches = batchReleases(show: show, items: _items.values);
  }

  /// Finds the groups, and shows [group] (the one you used last for this
  /// show) at your [resolution] when it's there.
  Future<void> start({String? group, int? resolution}) async {
    this.resolution = resolution;
    startedAt = DateTime.now();
    searching = true;
    problem = null;
    _items.clear();
    _deep.clear();
    groups = const [];
    batches = const [];
    selected = null;
    _notify();
    try {
      final tries = {
        searchWords(show.titleRomaji),
        if (show.titleEnglish != null) searchWords(show.titleEnglish!),
      };
      for (final words in tries) {
        _words = words;
        _take(await _search(words));
        if (groups.isNotEmpty || batches.isNotEmpty) break;
      }
      // The most shared releases: batches, often older than the newest 75.
      try {
        _take(await _search(_words, bySeeders: true));
      } on FeedProblem {
        // The newest are enough.
      }
      _notify();
      final g = group?.toLowerCase();
      final pick = [
        for (final x in groups)
          if (x.name.toLowerCase() == g && x.resolution == resolution) x,
        for (final x in groups)
          if (x.name.toLowerCase() == g) x,
        for (final x in groups)
          if (x.resolution == resolution) x,
        ...groups,
      ].firstOrNull;
      if (pick != null) {
        selected = pick.key;
        _notify();
        await _fill(pick);
      }
    } on Object catch (e) {
      problem = _problem(e);
    } finally {
      searching = false;
      _notify();
    }
  }

  /// Shows [key]'s releases, searching that group alone the first time.
  Future<void> select(String key) async {
    selected = key;
    _notify();
    final g = current;
    if (g == null || _deep.contains(key) || searching) return;
    searching = true;
    _notify();
    try {
      await _fill(g);
    } on Object catch (e) {
      problem = _problem(e);
    } finally {
      searching = false;
      _notify();
    }
  }

  /// The group's own search, then each aired episode it still lacks.
  Future<void> _fill(ReleaseGroup g) async {
    _deep.add(g.key);
    final words = [
      _words,
      if (g.name != noGroup) g.name,
      if (g.resolution != null) '${g.resolution}p',
    ].join(' ');
    _take(await _search(words));
    _notify();
    final now = current ?? g;
    final last = show.aired ?? 0;
    final missing = [
      for (var e = 1; e <= last; e++)
        if (!now.episodes.containsKey(e)) e
    ];
    if (missing.isEmpty || missing.length > maxSingle) return;
    for (final e in missing) {
      if (_disposed) return;
      await Future<void>.delayed(pause);
      final n = (e + now.offset).toString().padLeft(2, '0');
      try {
        _take(await _search('$words $n'));
      } on FeedProblem {
        // That episode stays without a release.
      }
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
