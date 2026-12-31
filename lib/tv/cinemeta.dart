import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import '../core/ids.dart';
import 'catalog.dart';

/// What came back from one GET.
typedef CinemetaResponse = ({int status, String body});

/// Reads one address of Cinemeta. Tests pass a fake with recorded answers.
abstract interface class CinemetaTransport {
  Future<CinemetaResponse> get(Uri url);
}

class IoCinemetaTransport implements CinemetaTransport {
  IoCinemetaTransport(
      {HttpClient? client,
      this.timeout = const Duration(seconds: 20),
      this.maxBytes = kMaxBytes,
      this.allows = isCinemetaUrl})
      : _client = client ?? HttpClient();

  /// The largest answer read. The longest series is under 1 MB.
  static const kMaxBytes = 8 * 1024 * 1024;
  static const _maxRedirects = 3;

  final HttpClient _client;
  final Duration timeout;
  final int maxBytes;

  /// Which addresses may be read, those it redirects to included.
  final bool Function(Uri url) allows;

  /// https, on Cinemeta's own domain.
  static bool isCinemetaUrl(Uri u) =>
      u.scheme == 'https' &&
      u.userInfo.isEmpty &&
      u.port == 443 &&
      u.host.endsWith('.strem.io');

  void close() => _client.close(force: true);

  @override
  Future<CinemetaResponse> get(Uri url) async {
    var at = url;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (!allows(at)) throw HttpException('address refused', uri: at);
      final req = await _client.getUrl(at).timeout(timeout);
      req.followRedirects = false;
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set(HttpHeaders.userAgentHeader, 'SnyBy');
      final res = await req.close().timeout(timeout);
      final to = res.headers.value(HttpHeaders.locationHeader);
      if (res.statusCode >= 300 && res.statusCode < 400 && to != null) {
        await res.listen(null).cancel();
        at = at.resolve(to);
        continue;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        if (bytes.length + chunk.length > maxBytes) {
          throw const HttpException('answer too large');
        }
        bytes.add(chunk);
      }
      return (
        status: res.statusCode,
        body: utf8.decode(bytes.takeBytes(), allowMalformed: true),
      );
    }
    throw const HttpException('too many redirects');
  }
}

/// Cinemeta, Stremio's public catalog: no account, no key. Only what SnyBy
/// knows is taken from an answer: checked ids, capped texts, pictures from
/// its own hosts.
class CinemetaCatalog implements TvCatalog {
  CinemetaCatalog({CinemetaTransport? transport})
      : _transport = transport ?? IoCinemetaTransport();

  final CinemetaTransport _transport;

  static const _base = 'https://v3-cinemeta.strem.io';

  /// Longest texts and lists kept.
  static const maxName = 300;
  static const maxSummary = 2000;
  static const maxEpisodes = 5000;

  @override
  Future<List<TvFound>> search(String words) async {
    final w = words.trim();
    if (w.isEmpty) return const [];
    // An IMDb link or number: that title, which the search may well miss
    // (short and small films).
    final id = RegExp(r'\btt[0-9]{5,12}\b').stringMatch(w);
    if (id != null) return _byId(id);
    // One of the two failing leaves the other's results.
    final answers = await Future.wait([
      for (final k in TvKind.values)
        _search(k, w).then<Object>((l) => l, onError: (Object e) => e),
    ]);
    final lists = answers.whereType<List<TvFound>>().toList();
    if (lists.isEmpty) throw answers.first;
    return rank(w, lists);
  }

  Future<List<TvFound>> _byId(String id) async {
    for (final k in TvKind.values) {
      final t = await title(k, id);
      if (t == null) continue;
      return [
        TvFound(
            id: id,
            kind: k,
            name: t.name,
            year: t.year,
            posterUrl: t.posterUrl,
            backgroundUrl: t.backgroundUrl),
      ];
    }
    return const [];
  }

  Future<List<TvFound>> _search(TvKind kind, String words) async {
    final json = await _read(
        '/catalog/${kind.name}/top/search=${Uri.encodeComponent(words)}.json');
    final metas = json?['metas'];
    if (metas is! List) throw const TvCatalogUnavailable('no results in it');
    final out = <TvFound>[];
    for (final m in metas) {
      if (m is! Map<String, dynamic>) continue;
      final id = m['id'];
      final name = _text(m['name'], maxName);
      if (id is! String || !_isImdb(id) || name.isEmpty) continue;
      out.add(TvFound(
        id: id,
        kind: kind,
        name: name,
        year: _year(m),
        posterUrl: _picture(m['poster']),
        backgroundUrl: _picture(m['background']),
      ));
    }
    return out;
  }

  /// [lists] as one, the closest names to [words] first: Cinemeta often
  /// puts a new title above the one that has exactly that name. Ties keep
  /// its order, one of each list in turn.
  static List<TvFound> rank(String words, List<List<TvFound>> lists) {
    final w = _plain(words);
    int closeness(TvFound f) {
      final n = _plain(f.name);
      if (n == w || '$n ${f.year}' == w) return 0;
      if (n.startsWith('$w ')) return 1;
      return ' $n '.contains(' $w ') ? 2 : 3;
    }

    final all = [
      for (final l in lists)
        for (final (i, f) in l.indexed) (closeness(f), i, f),
    ];
    // Not stable by itself: the list a title comes from settles ties.
    all.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      if (c != 0) return c;
      final i = a.$2.compareTo(b.$2);
      return i != 0 ? i : a.$3.kind.index.compareTo(b.$3.kind.index);
    });
    final seen = <String>{};
    return [
      for (final (_, _, f) in all)
        if (seen.add(f.id)) f,
    ];
  }

  @override
  Future<TvTitleInfo?> title(TvKind kind, String id) async {
    if (!_isImdb(id)) return null;
    final json = await _read('/meta/${kind.name}/$id.json');
    final m = json?['meta'];
    if (json == null || m == null || (m is Map && m.isEmpty)) return null;
    if (m is! Map<String, dynamic>) {
      throw const TvCatalogUnavailable('no title in it');
    }
    // A movie asked for as a series, or the reverse.
    if (m['type'] is String && m['type'] != kind.name) return null;
    final name = _text(m['name'], maxName);
    if (name.isEmpty || (m['id'] ?? m['imdb_id']) != id) {
      throw const TvCatalogUnavailable('another title in it');
    }
    final genres = m['genres'] ?? m['genre'];
    return TvTitleInfo(
      id: id,
      kind: kind,
      name: name,
      year: _year(m),
      posterUrl: _picture(m['poster']),
      backgroundUrl: _picture(m['background']),
      summary: _text(m['description'], maxSummary),
      genres: [
        if (genres is List)
          for (final g in genres.take(10))
            if (_text(g, 50) case final t when t.isNotEmpty) t,
      ],
      runtime: minutes(m['runtime']),
      airing: _orNull(_text(m['status'], 50)),
      country: _orNull(_text(m['country'], 200)),
      releasedAt: _date(m['released']),
      episodes: kind == TvKind.movie ? const [] : _episodes(m['videos']),
    );
  }

  static List<TvEpisodeInfo> _episodes(Object? videos) {
    if (videos is! List) return const [];
    final out = <(int, int), TvEpisodeInfo>{};
    for (final v in videos) {
      if (v is! Map<String, dynamic>) continue;
      final season = v['season'];
      final number = v['number'] ?? v['episode'];
      if (season is! int || number is! int) continue;
      if (season < 0 || season > 9999 || number < 1 || number > 99999) {
        continue;
      }
      out[(season, number)] ??= TvEpisodeInfo(
        season: season,
        number: number,
        name: _text(v['name'] ?? v['title'], maxName),
        airsAt: _date(v['released'] ?? v['firstAired']),
        pictureUrl: _picture(v['thumbnail']),
      );
    }
    int order(TvEpisodeInfo e) => e.season == 0 ? 1 << 30 : e.season;
    final list = out.values.toList()
      ..sort((a, b) {
        final s = order(a).compareTo(order(b));
        return s != 0 ? s : a.number.compareTo(b.number);
      });
    return list.length > maxEpisodes ? list.sublist(0, maxEpisodes) : list;
  }

  /// The answer at [path]; null when there is nothing there (404).
  Future<Map<String, dynamic>?> _read(String path) async {
    final CinemetaResponse res;
    try {
      res = await _transport.get(Uri.parse('$_base$path'));
    } on TimeoutException {
      throw const TvCatalogUnavailable('timed out');
    } on IOException catch (e) {
      throw TvCatalogUnavailable('$e');
    }
    if (res.status == 404) return null;
    try {
      if (res.status == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } on Object {
      // Not an answer SnyBy knows: below.
    }
    throw TvCatalogUnavailable('Cinemeta answered ${res.status}');
  }

  static bool _isImdb(String id) => id.startsWith('tt') && isTvTitleId(id);

  /// "2010", "2022–", "2008–2013": the first year.
  static int? _year(Map<String, dynamic> m) {
    final s = '${m['releaseInfo'] ?? m['year'] ?? ''}';
    return int.tryParse(RegExp(r'^\d{4}').stringMatch(s) ?? '');
  }

  /// "49 min", "1h 36min", "2 h": in minutes.
  static int? minutes(Object? v) {
    if (v is! String) return null;
    final h = RegExp(r'(\d{1,2})\s*h').firstMatch(v)?.group(1);
    final m = RegExp(r'(\d{1,4})\s*m').firstMatch(v)?.group(1);
    final n = int.parse(h ?? '0') * 60 + int.parse(m ?? '0');
    return n == 0 ? null : n;
  }

  static DateTime? _date(Object? v) =>
      v is String ? DateTime.tryParse(v)?.toUtc() : null;

  static String? _picture(Object? v) =>
      v is String && v.length <= 500 && isTvPictureUrl(v) ? v : null;

  static String? _orNull(String s) => s.isEmpty ? null : s;

  static String _text(Object? v, int max) {
    if (v is! String) return '';
    final s = v
        .replaceAllMapped(_entity, (m) => _entities[m[0]] ?? m[0]!)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s.length <= max) return s;
    // Never half of a character made of two.
    final cut = s.substring(0, max - 1);
    final last = cut.codeUnitAt(cut.length - 1);
    final whole = last >= 0xD800 && last <= 0xDBFF
        ? cut.substring(0, cut.length - 1)
        : cut;
    return '${whole.trimRight()}…';
  }

  static final _entity = RegExp(r'&[#a-z0-9]{2,6};');
  static const _entities = {
    '&amp;': '&', '&quot;': '"', '&apos;': "'", '&#39;': "'", //
    '&#x27;': "'", '&lt;': '<', '&gt;': '>', '&nbsp;': ' ',
  };

  /// Letters and digits only, in lower case, to compare names.
  static String _plain(String s) => s
      .toLowerCase()
      .replaceAll(RegExp("['’]"), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
}
