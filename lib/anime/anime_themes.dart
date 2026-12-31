import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

import '../download/upgrade.dart' show normalizedWords;

final _log = Logger('anime.themes');

/// A show's openings and endings, from AnimeThemes (public, no account).
///
/// Its GraphQL API is asked by the AniList id; the videos are streamed from
/// its own server, never downloaded. (Jikan, planned as a second source,
/// stopped answering in 2026.)
///
/// Its schema changes without notice (fields were renamed in December 2026):
/// what it refuses goes to the log.

enum ThemeKind { opening, ending }

class AnimeTheme {
  const AnimeTheme({
    required this.id,
    required this.kind,
    required this.sequence,
    required this.title,
    this.altTitle,
    this.artists = const [],
    this.episodes,
    this.video,
    this.spoiler = false,
  });

  /// AnimeThemes' own id: routes and what SnyBy remembers use it.
  final int id;
  final ThemeKind kind;
  final int sequence;
  final String title;

  /// The Japanese title, when AnimeThemes has it.
  final String? altTitle;

  /// Empty when AnimeThemes has none.
  final List<String> artists;

  /// Every artist, joined with ", ".
  String get artist => artists.join(', ');

  /// "1-15, 16-21".
  final String? episodes;

  /// Null: nothing to watch.
  final Uri? video;
  final bool spoiler;

  /// "OP1", "ED2".
  String get label =>
      '${kind == ThemeKind.opening ? 'OP' : 'ED'}$sequence';
}

/// AnimeThemes could not be read (as opposed to: it has no themes).
class ThemesUnavailable implements Exception {
  ThemesUnavailable(this.message);
  final String message;
  @override
  String toString() => 'ThemesUnavailable: $message';
}

/// Sends a GraphQL body to AnimeThemes and returns its answer's body.
typedef ThemesPost = Future<String> Function(String jsonBody);

final _endpoint = Uri.parse('https://graphql.animethemes.moe/');
const _maxBytes = 2 << 20;

Future<String> postToAnimeThemes(String jsonBody) async {
  const timeout = Duration(seconds: 20);
  final client = HttpClient();
  try {
    final req = await client.postUrl(_endpoint).timeout(timeout);
    req.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.acceptHeader, 'application/json')
      ..set(HttpHeaders.userAgentHeader, 'SnyBy');
    req.add(utf8.encode(jsonBody));
    final res = await req.close().timeout(timeout);
    if (res.statusCode != 200) {
      throw ThemesUnavailable('AnimeThemes answered ${res.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in res.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) {
        throw ThemesUnavailable('AnimeThemes sent too much');
      }
    }
    return utf8.decode(bytes);
  } on TimeoutException {
    throw ThemesUnavailable('AnimeThemes did not answer in time');
  } on IOException catch (e) {
    throw ThemesUnavailable('network error: $e');
  } finally {
    client.close(force: true);
  }
}

class AnimeThemesReader {
  AnimeThemesReader({ThemesPost? post}) : _post = post ?? postToAnimeThemes;
  final ThemesPost _post;

  static const _fields = r'''
    themes {
      id
      type
      sequence
      song {
        title { romaji native }
        staff { role relevance artist { name { main } } }
      }
      entries {
        version
        episodes
        spoiler
        videos { nodes { link nc lyrics resolution } }
      }
    }
''';

  static const query = '''
query (\$id: [Int!]!) {
  filterAnimeByExternalSite(site: ANILIST, id: \$id) {
$_fields  }
}''';

  static const searchQuery = '''
query (\$title: String!) {
  animeConnection(filter: {titleLike: \$title}, pagination: {first: 15}) {
    nodes {
      year
      title { romaji english native }
$_fields
    }
  }
}''';

  /// The themes of the show with AniList id [mediaId]: openings, then
  /// endings. Empty when AnimeThemes has none.
  ///
  /// AnimeThemes links a new show to AniList only after a while: until then
  /// it is found by one of its [titles], word for word, and its [year].
  Future<List<AnimeTheme>> themes(int mediaId,
      {List<String> titles = const [], int? year}) async {
    try {
      return await _read(mediaId, titles, year);
    } on ThemesUnavailable catch (e) {
      _log.warning('themes of $mediaId: ${e.message}');
      rethrow;
    }
  }

  Future<List<AnimeTheme>> _read(
      int mediaId, List<String> titles, int? year) async {
    final linked = parseThemes(await _post(jsonEncode({
      'query': query,
      'variables': {
        'id': [mediaId]
      },
    })));
    if (linked.isNotEmpty || titles.isEmpty) return linked;
    return parseSearch(
        await _post(jsonEncode({
          'query': searchQuery,
          // Without %, only a title that is exactly this one, sign for sign.
          'variables': {'title': '%${titles.first}%'},
        })),
        titles: titles,
        year: year);
  }
}

String _cut(String s) {
  final t = s.trim();
  return t.length <= 200 ? t : t.substring(0, 200);
}

Map<String, Object?> _map(Object? v) =>
    v is Map<String, Object?> ? v : const {};
List<Object?> _list(Object? v) => v is List<Object?> ? v : const [];
String? _text(Object? v) =>
    v is String && v.trim().isNotEmpty ? _cut(v) : null;

/// AnimeThemes' answer as themes. Throws [ThemesUnavailable] when it is not
/// one.
List<AnimeTheme> parseThemes(String body) {
  final shows = _data(body)['filterAnimeByExternalSite'];
  if (shows is! List<Object?>) {
    throw ThemesUnavailable('AnimeThemes sent an unexpected answer');
  }
  return _themesOf(shows);
}

/// The themes of the one show in a search's answer called exactly one of
/// [titles], from [year] when it is known; empty when none or several are.
List<AnimeTheme> parseSearch(String body,
    {required List<String> titles, int? year}) {
  final shows = _map(_data(body)['animeConnection'])['nodes'];
  if (shows is! List<Object?>) {
    throw ThemesUnavailable('AnimeThemes sent an unexpected answer');
  }
  String name(String t) => normalizedWords(t).join(' ');
  final wanted = {for (final t in titles) name(t)}..remove('');
  final same = [
    for (final s in shows)
      if ((year == null || _map(s)['year'] == year) &&
          _map(_map(s)['title'])
              .values
              .any((t) => t is String && wanted.contains(name(t))))
        s,
  ];
  return same.length == 1 ? _themesOf(same) : const [];
}

Map<String, Object?> _data(String body) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } on FormatException {
    throw ThemesUnavailable('AnimeThemes sent an unreadable answer');
  }
  final data = _map(json)['data'];
  final errors = _list(_map(json)['errors']);
  if (data == null && errors.isNotEmpty) {
    throw ThemesUnavailable('AnimeThemes refused the question: '
        '${_text(_map(errors.first)['message']) ?? 'no reason given'}');
  }
  return _map(data);
}

List<AnimeTheme> _themesOf(List<Object?> shows) {
  // One row per song and kind: a theme listed twice (a Blu-ray group, a
  // new version) stays once, the one with a video first.
  final kept = <String, (AnimeTheme, int?)>{};
  for (final show in shows) {
    for (final raw in _list(_map(show)['themes']).take(100)) {
      final t = _map(raw);
      final id = t['id'];
      final kind = switch (t['type']) {
        'OP' => ThemeKind.opening,
        'ED' => ThemeKind.ending,
        _ => null,
      };
      final song = _map(t['song']);
      final names = _map(song['title']);
      final romaji = _text(names['romaji']);
      final native = _text(names['native']);
      final title = romaji ?? native;
      if (id is! int || kind == null || title == null) continue;
      final entries = _list(t['entries']);
      final (video, spoiler) = pickThemeVideo(entries);
      final sequence = t['sequence'];
      final theme = AnimeTheme(
        id: id,
        kind: kind,
        sequence: 0,
        title: title,
        altTitle: native == title ? null : native,
        artists: _artists(_list(song['staff'])),
        episodes: _text([
          for (final e in entries) ?_text(_map(e)['episodes']),
        ].join(', ')),
        video: video,
        spoiler: spoiler,
      );
      final words = normalizedWords(title);
      final key = '${kind.name}|${words.isEmpty ? title : words.join(' ')}|'
          '${normalizedWords(theme.artist).join(' ')}';
      final old = kept[key];
      if (old == null || (old.$1.video == null && video != null)) {
        kept[key] = (theme, sequence is int && sequence > 0 ? sequence : null);
      }
    }
  }
  final out = <AnimeTheme>[];
  for (final kind in ThemeKind.values) {
    final mine = [
      for (final k in kept.values)
        if (k.$1.kind == kind) k,
    ];
    final used = {for (final (_, n) in mine) ?n};
    final numbered = <AnimeTheme>[];
    for (final (t, n) in mine) {
      // A lone opening has no number there: it takes the first free one.
      var number = n ?? 1;
      if (n == null) {
        while (used.contains(number)) {
          number++;
        }
        used.add(number);
      }
      numbered.add(AnimeTheme(
          id: t.id,
          kind: t.kind,
          sequence: number,
          title: t.title,
          altTitle: t.altTitle,
          artists: t.artists,
          episodes: t.episodes,
          video: t.video,
          spoiler: t.spoiler));
    }
    // Ids break ties, so the order never changes between two reads.
    numbered.sort((a, b) {
      final bySequence = a.sequence.compareTo(b.sequence);
      return bySequence != 0 ? bySequence : a.id.compareTo(b.id);
    });
    out.addAll(numbered);
  }
  return out;
}

/// Who performs the song, not who wrote or arranged it.
List<String> _artists(List<Object?> staff) {
  final all = <(int, String)>[];
  for (final p in staff) {
    final m = _map(p);
    if (m['role'] != 'Performance') continue;
    final name = _text(_map(_map(m['artist'])['name'])['main']);
    final r = m['relevance'];
    if (name != null) all.add((r is int ? r : 99, name));
  }
  all.sort((a, b) => a.$1.compareTo(b.$1));
  return {for (final (_, n) in all.take(10)) n}.toList();
}

/// The video to stream, and whether it spoils: the first version's, without
/// credits or lyrics over it when there is one, the largest up to 1080p.
(Uri?, bool) pickThemeVideo(List<Object?> entries) {
  Uri? best;
  var bestRank = (0, 0, 0);
  var spoiler = false;
  for (final raw in entries) {
    final entry = _map(raw);
    for (final v in _list(_map(entry['videos'])['nodes'])) {
      final m = _map(v);
      final link = themeVideoLink(m['link']);
      if (link == null) continue;
      final r = m['resolution'];
      final height = r is int ? r : 0;
      final rank = (
        m['nc'] == true ? 1 : 0,
        m['lyrics'] == true ? 0 : 1,
        // Above 1080p: after the rest, the smallest first.
        height <= 1080 ? height : -height,
      );
      if (best == null || _higher(rank, bestRank)) {
        best = link;
        bestRank = rank;
        spoiler = entry['spoiler'] == true;
      }
    }
    if (best != null) break; // later versions differ by a few pictures
  }
  return (best, spoiler);
}

bool _higher((int, int, int) a, (int, int, int) b) {
  if (a.$1 != b.$1) return a.$1 > b.$1;
  if (a.$2 != b.$2) return a.$2 > b.$2;
  return a.$3 > b.$3;
}

/// [raw] as a link the player may open, or null: only a .webm on
/// AnimeThemes' own video server, over https.
Uri? themeVideoLink(Object? raw) {
  if (raw is! String) return null;
  final u = Uri.tryParse(raw);
  if (u == null ||
      u.scheme != 'https' ||
      u.host != 'v.animethemes.moe' ||
      u.userInfo.isNotEmpty ||
      u.port != 443 ||
      u.hasQuery ||
      u.hasFragment ||
      !u.path.endsWith('.webm')) {
    return null;
  }
  return u;
}
