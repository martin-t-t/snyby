import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:xml/xml.dart';

import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/episode_repository.dart';
import 'release_name.dart';

final _log = Logger('anime.feeds');

/// One item of a release feed.
class FeedItem {
  const FeedItem(
      {required this.title,
      required this.link,
      required this.kind,
      this.size,
      this.seeders});
  final String title;

  /// A magnet or a `.torrent` link.
  final String link;
  final RequestKind kind;
  final int? size;

  /// Peers sharing it whole, when the feed says (nyaa.si's `nyaa:seeders`).
  final int? seeders;
}

class FeedProblem implements Exception {
  const FeedProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

final _magnet = RegExp(r'magnet:\?xt=urn:btih:[^\s"<>]+', caseSensitive: false);

/// Reads an RSS 2.0 feed (plan 0.7.1, E5): items with a title and a
/// `.torrent` link (`<enclosure>`, `<link>`) or a magnet anywhere in them.
/// Items without either are left out.
List<FeedItem> parseFeed(String xml) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } on XmlException catch (e) {
    throw FeedProblem('Not an RSS feed (${e.message}).');
  }
  final items = doc.findAllElements('item').toList();
  if (items.isEmpty && doc.findAllElements('rss').isEmpty &&
      doc.findAllElements('channel').isEmpty) {
    throw const FeedProblem('Not an RSS feed.');
  }
  final out = <FeedItem>[];
  for (final it in items) {
    final title = it.getElement('title')?.innerText.trim() ?? '';
    if (title.isEmpty) continue;
    String? torrent;
    String? magnet;
    int? size;
    int? seeders;
    final enc = it.getElement('enclosure');
    final encUrl = enc?.getAttribute('url');
    if (encUrl != null) {
      if (encUrl.startsWith('magnet:')) {
        magnet = encUrl;
      } else {
        torrent = encUrl;
      }
      size = int.tryParse(enc?.getAttribute('length') ?? '');
      if (size == 0) size = null;
    }
    final link = it.getElement('link')?.innerText.trim();
    if (link != null && link.isNotEmpty) {
      if (link.startsWith('magnet:')) {
        magnet ??= link;
      } else if (torrent == null &&
          (link.toLowerCase().contains('.torrent') ||
              link.toLowerCase().contains('/download'))) {
        torrent = link;
      }
    }
    for (final e in it.descendantElements) {
      final name = e.name.local.toLowerCase();
      final text = e.innerText.trim();
      if (magnet == null) {
        final m = _magnet.firstMatch(text);
        if (m != null) magnet = m.group(0);
      }
      if (size == null && name.contains('size')) size = parseSize(text);
      if (size == null && name == 'contentlength') size = int.tryParse(text);
      if (name == 'seeders') seeders = int.tryParse(text);
    }
    final pick = torrent ?? magnet;
    if (pick == null) continue;
    out.add(FeedItem(
      title: title,
      link: pick,
      kind: torrent != null ? RequestKind.torrent : RequestKind.magnet,
      size: size,
      seeders: seeders,
    ));
  }
  return out;
}

/// "1.4 GiB", "700 MiB", "1.2 GB" or a number of bytes.
int? parseSize(String s) {
  final m = RegExp(r'^([\d.,]+)\s*([KMGT]?i?B)?$', caseSensitive: false)
      .firstMatch(s.trim());
  if (m == null) return null;
  final n = double.tryParse(m.group(1)!.replaceAll(',', '.'));
  if (n == null) return null;
  final u = (m.group(2) ?? 'B').toUpperCase();
  const k = 1024;
  final mul = switch (u[0]) {
    'K' => k,
    'M' => k * k,
    'G' => k * k * k,
    'T' => k * k * k * k,
    _ => 1,
  };
  return (n * mul).round();
}

/// An item that matched a show: the episodes of it you don't have.
class FeedOffer {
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
  final FeedItem item;
  final ReleaseName release;
  final int mediaId;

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

typedef FetchText = Future<String> Function(Uri url);

Future<String> fetchFeedOverHttp(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(url);
    req.headers.set(HttpHeaders.userAgentHeader, 'SnyBy');
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw FeedProblem('HTTP ${res.statusCode}');
    }
    return await res.transform(utf8.decoder).join();
  } on SocketException {
    throw const FeedProblem('Couldn’t reach it.');
  } on TimeoutException {
    throw const FeedProblem('It took too long to answer.');
  } finally {
    client.close(force: true);
  }
}

/// Checks your feeds every 30 min while SnyBy runs on the PC (spec §5.2)
/// and keeps what they offer, per show. Nothing downloads without your
/// click.
class FeedService {
  FeedService({
    required this.episodes,
    required this.anime,
    FetchText? fetch,
    this.every = const Duration(minutes: 30),
  }) : _fetch = fetch ?? fetchFeedOverHttp;

  final EpisodeRepository episodes;
  final AnimeRepository anime;
  final FetchText _fetch;
  final Duration every;

  Timer? _timer;
  bool _checking = false;
  var _offers = <int, List<FeedOffer>>{};
  final _hidden = <String>{};
  final _c = StreamController<Map<int, List<FeedOffer>>>.broadcast();

  /// Device prefs: the preferred resolution, and per show the group you
  /// last picked.
  static const resolutionKey = 'anime_resolution';
  static String groupKey(int mediaId) => 'anime_group_$mediaId';

  Stream<Map<int, List<FeedOffer>>> get offers => _c.stream;
  Map<int, List<FeedOffer>> get offersNow => Map.unmodifiable(_offers);

  void start() {
    _timer ??= Timer.periodic(every, (_) => unawaited(check()));
    unawaited(Future<void>.delayed(const Duration(seconds: 10), check));
  }

  void dispose() {
    _timer?.cancel();
    unawaited(_c.close());
  }

  /// Reads every feed that is on; a feed that fails keeps its error.
  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      final shows = await anime.watchWatching().first;
      final have = await _have();
      final pref = episodes.repo.pref;
      final resolution = int.tryParse(await pref(resolutionKey) ?? '') ?? 1080;
      final all = <FeedOffer>[];
      for (final f in await episodes.feeds()) {
        if (!f.enabled) continue;
        try {
          final items = parseFeed(await _fetch(Uri.parse(f.url)));
          final m = matchItems(
              feedId: f.id,
              feedName: f.name,
              items: items,
              shows: shows,
              have: have);
          all.addAll(m);
          await episodes.feedChecked(f.id, matches: m.length);
        } on Object catch (e) {
          _log.info('feed ${f.name}: $e');
          await episodes.feedChecked(f.id,
              matches: 0, error: e is FeedProblem ? e.message : '$e');
        }
      }
      final by = <int, List<FeedOffer>>{};
      for (final o in all) {
        if (_hidden.contains(o.item.link)) continue;
        (by[o.mediaId] ??= []).add(o);
      }
      for (final id in by.keys.toList()) {
        by[id] = rankOffers(by[id]!,
            resolution: resolution, group: await pref(groupKey(id)));
      }
      _offers = by;
      if (!_c.isClosed) _c.add(offersNow);
    } finally {
      _checking = false;
    }
  }

  /// (show, episode) pairs already here or on their way.
  Future<Set<(int, int)>> _have() async {
    final out = <(int, int)>{};
    for (final f in await episodes.watchAllEpisodes().first) {
      out.add((f.mediaId, f.episode));
    }
    for (final r in await episodes.requestsIn(
        {RequestState.waiting, RequestState.downloading})) {
      final id = r.mediaId;
      if (id == null) continue;
      for (final e in r.episodeList) {
        out.add((id, e));
      }
    }
    return out;
  }

  /// Your click: the download is asked for, and the group remembered.
  Future<AnimeRequest> download(FeedOffer o) async {
    final r = await episodes.addRequest(
      kind: o.item.kind,
      link: o.item.link,
      title: o.item.title,
      mediaId: o.mediaId,
      episodes: o.episodes,
    );
    final g = o.release.group;
    if (g != null) await episodes.repo.setPref(groupKey(o.mediaId), g);
    _drop((x) =>
        x.mediaId == o.mediaId && x.episodes.every(o.episodes.contains));
    return r;
  }

  /// "Not this one": hidden until SnyBy restarts.
  void dismiss(FeedOffer o) {
    _hidden.add(o.item.link);
    _drop((x) => x.item.link == o.item.link);
  }

  void _drop(bool Function(FeedOffer) gone) {
    _offers = {
      for (final e in _offers.entries)
        if (e.value.where((x) => !gone(x)).toList() case final l
            when l.isNotEmpty)
          e.key: l
    };
    if (!_c.isClosed) _c.add(offersNow);
  }
}
