import 'dart:async';
import 'dart:convert';

import '../catalog/ytmusic.dart';
import '../download/fetcher.dart';
import '../download/process_runner.dart';

/// Where an import comes from.
enum ImportSite {
  spotify('Spotify'),
  deezer('Deezer'),
  youtubeMusic('YouTube Music'),
  bandcamp('Bandcamp'),
  soundcloud('SoundCloud'),
  csv('a CSV file');

  const ImportSite(this.label);
  final String label;
}

enum LinkKind { playlist, album, track }

/// A link the user pasted.
class ImportLink {
  const ImportLink(this.site, this.kind, this.id, this.url);
  final ImportSite site;
  final LinkKind kind;

  /// The site's id (Spotify, Deezer, YouTube); the URL for yt-dlp sites.
  final String id;
  final String url;

  @override
  bool operator ==(Object other) =>
      other is ImportLink && other.site == site && other.kind == kind && other.id == id;
  @override
  int get hashCode => Object.hash(site, kind, id);
  @override
  String toString() => 'ImportLink(${site.name}, ${kind.name}, $id)';
}

class ImportException implements Exception {
  ImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A song as the source lists it, before it is matched on the catalog.
class SourceTrack {
  const SourceTrack({
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationMs = 0,
  });
  final String title;
  final String artist;
  final String album;
  final int durationMs;

  @override
  String toString() => '$artist – $title';
}

/// What a link (or links, or a CSV file) holds.
class SourceList {
  const SourceList({
    required this.site,
    required this.name,
    required this.tracks,
    this.kind = LinkKind.playlist,
    this.url,
    this.catalogSongs,
    this.warning,
  });

  final ImportSite site;
  final LinkKind kind;
  final String name;
  final List<SourceTrack> tracks;

  /// The link, for "Update from …" later.
  final String? url;

  /// YouTube Music lists are already catalog songs: no matching needed.
  final List<CatalogSong>? catalogSongs;

  /// E.g. "only the first 100 songs could be read".
  final String? warning;

  int get length => catalogSongs?.length ?? tracks.length;
}

// ------------------------------------------------------------------ links

final _spotifyUrl = RegExp(
    r'open\.spotify\.com/(?:intl-[a-z-]+/)?(?:embed/)?(playlist|album|track)/([A-Za-z0-9]{10,40})');
final _spotifyUri = RegExp(r'spotify:(playlist|album|track):([A-Za-z0-9]{10,40})');
final _deezerUrl =
    RegExp(r'deezer\.com/(?:[a-z]{2}/)?(playlist|album|track)/(\d+)');
final _ytmPlaylist = RegExp(
    r'(?:music|www|m)\.youtube\.com/(?:playlist|watch)\?(?:[^ ]*&)?list=([A-Za-z0-9_-]{10,80})');
final _ytmAlbum = RegExp(r'music\.youtube\.com/browse/(MPREb_[A-Za-z0-9_-]+)');
final _bandcamp =
    RegExp(r'https://[a-z0-9-]+\.bandcamp\.com/(album|track)/[A-Za-z0-9_-]+');
final _soundcloud = RegExp(
    r'https://(?:www\.|m\.)?soundcloud\.com/[A-Za-z0-9_-]+/(?:sets/)?[A-Za-z0-9_-]+');

LinkKind _kind(String s) => LinkKind.values.byName(s);

/// Every link in [text], in order, without duplicates. A pasted Spotify
/// selection (Ctrl+A, Ctrl+C) is one track link per line.
List<ImportLink> parseImportLinks(String text) {
  final out = <ImportLink>[];
  void add(ImportLink l) {
    if (!out.contains(l)) out.add(l);
  }

  for (final raw in text.split(RegExp(r'[\s,]+'))) {
    final w = raw.trim();
    if (w.isEmpty) continue;
    final url = w.startsWith('http') || w.startsWith('spotify:') ? w : 'https://$w';
    if (_spotifyUrl.firstMatch(w) ?? _spotifyUri.firstMatch(w) case final m?) {
      add(ImportLink(ImportSite.spotify, _kind(m[1]!), m[2]!,
          'https://open.spotify.com/${m[1]}/${m[2]}'));
    } else if (_deezerUrl.firstMatch(w) case final m?) {
      add(ImportLink(ImportSite.deezer, _kind(m[1]!), m[2]!,
          'https://www.deezer.com/${m[1]}/${m[2]}'));
    } else if (_ytmAlbum.firstMatch(w) case final m?) {
      add(ImportLink(ImportSite.youtubeMusic, LinkKind.album, m[1]!,
          'https://music.youtube.com/browse/${m[1]}'));
    } else if (_ytmPlaylist.firstMatch(w) case final m?) {
      add(ImportLink(ImportSite.youtubeMusic, LinkKind.playlist, m[1]!,
          'https://music.youtube.com/playlist?list=${m[1]}'));
    } else if (_bandcamp.firstMatch(url) case final m?) {
      add(ImportLink(ImportSite.bandcamp,
          m[1] == 'track' ? LinkKind.track : LinkKind.album, m[0]!, m[0]!));
    } else if (_soundcloud.firstMatch(url) case final m?) {
      add(ImportLink(ImportSite.soundcloud,
          m[0]!.contains('/sets/') ? LinkKind.playlist : LinkKind.track,
          m[0]!, m[0]!));
    }
  }
  return out;
}

// ---------------------------------------------------------------- Spotify

const _entities = {
  '&amp;': '&', '&quot;': '"', '&#x27;': "'", '&#39;': "'", '&lt;': '<',
  '&gt;': '>', '&nbsp;': ' ',
};

String _unescape(String s) => s.replaceAllMapped(
    RegExp(r'&(?:amp|quot|#x27|#39|lt|gt|nbsp);'), (m) => _entities[m[0]]!);

/// The `__NEXT_DATA__` entity of a Spotify embed page.
Map<String, dynamic> _embedEntity(String html) {
  final m = RegExp(
          r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>',
          dotAll: true)
      .firstMatch(html);
  if (m == null) throw ImportException('Spotify changed its page');
  try {
    Object? o = jsonDecode(m[1]!);
    for (final k in const ['props', 'pageProps', 'state', 'data', 'entity']) {
      o = (o as Map<String, dynamic>)[k];
    }
    return o! as Map<String, dynamic>;
  } on Object {
    throw ImportException('Spotify changed its page');
  }
}

/// A playlist or album from its public embed page. Spotify shows at most
/// 100 songs there.
SourceList parseSpotifyEmbed(String html, {String? url}) {
  final e = _embedEntity(html);
  final kind = switch (e['type']) {
    'album' => LinkKind.album,
    'track' => LinkKind.track,
    _ => LinkKind.playlist,
  };
  final name = (e['name'] ?? e['title'] ?? '') as String;
  if (kind == LinkKind.track) {
    final artists = [
      for (final a in (e['artists'] as List<dynamic>? ?? const []))
        (a as Map<String, dynamic>)['name'] as String,
    ];
    return SourceList(
      site: ImportSite.spotify,
      kind: kind,
      name: name,
      url: url,
      tracks: [
        SourceTrack(
            title: name,
            artist: artists.join(', '),
            durationMs: (e['duration'] as num?)?.toInt() ?? 0),
      ],
    );
  }
  final list = (e['trackList'] as List<dynamic>? ?? const [])
      .cast<Map<String, dynamic>>();
  final tracks = [
    for (final t in list)
      if (t['title'] is String && (t['title'] as String).isNotEmpty)
        SourceTrack(
          title: t['title'] as String,
          artist: (t['subtitle'] as String?) ?? '',
          album: kind == LinkKind.album ? name : '',
          durationMs: (t['duration'] as num?)?.toInt() ?? 0,
        ),
  ];
  return SourceList(
    site: ImportSite.spotify,
    kind: kind,
    name: name,
    url: url,
    tracks: tracks,
    warning: kind == LinkKind.playlist && tracks.length >= 100
        ? 'Spotify only shows the first 100 songs of a playlist this way. '
            'To get them all, select all songs in the Spotify app '
            '(Ctrl+A, Ctrl+C) and paste them here.'
        : null,
  );
}

/// One song from its public page (pasted song links).
SourceTrack parseSpotifyTrackPage(String html) {
  String? meta(String name) => RegExp(
          '<meta (?:property|name)="${RegExp.escape(name)}" content="([^"]*)"')
      .firstMatch(html)?[1];
  final title = meta('og:title');
  if (title == null || title.isEmpty) {
    throw ImportException('Spotify changed its page');
  }
  final artists = [
    for (final m in RegExp(
            '<meta name="music:musician_description" content="([^"]*)"')
        .allMatches(html))
      _unescape(m[1]!),
  ];
  final desc = _unescape(meta('og:description') ?? '').split(' · ');
  return SourceTrack(
    title: _unescape(title),
    artist: artists.isNotEmpty ? artists.join(', ') : (desc.firstOrNull ?? ''),
    album: desc.length >= 3 ? desc[1] : '',
    durationMs: (int.tryParse(meta('music:duration') ?? '') ?? 0) * 1000,
  );
}

class SpotifyReader {
  SpotifyReader(this.fetcher,
      {this.base, this.pace = const Duration(milliseconds: 300)});
  final Fetcher fetcher;
  final Uri? base;
  final Duration pace;

  Uri _uri(String path) =>
      (base ?? Uri.parse('https://open.spotify.com/')).resolve(path);

  Future<String> _get(String path) async {
    try {
      return await fetcher.getText(_uri(path));
    } on FetchException catch (e) {
      throw ImportException(e.message.contains('404')
          ? 'This Spotify link does not exist or is private'
          : 'Could not read Spotify (${e.message})');
    }
  }

  /// A playlist or an album (embed page), or a single song.
  Future<SourceList> read(ImportLink l) async {
    if (l.kind == LinkKind.track) return readTracks([l]);
    final html = await _get('embed/${l.kind.name}/${l.id}');
    return parseSpotifyEmbed(html, url: l.url);
  }

  /// Pasted song links, read one by one, paced.
  Future<SourceList> readTracks(List<ImportLink> links,
      {void Function(int done, int total)? onProgress}) async {
    final tracks = <SourceTrack>[];
    var failed = 0;
    for (final (i, l) in links.indexed) {
      if (i > 0) await Future<void>.delayed(pace);
      try {
        tracks.add(parseSpotifyTrackPage(await _get('track/${l.id}')));
      } on ImportException {
        failed++;
      }
      onProgress?.call(i + 1, links.length);
    }
    if (tracks.isEmpty) throw ImportException('Could not read these songs');
    return SourceList(
      site: ImportSite.spotify,
      kind: links.length == 1 ? LinkKind.track : LinkKind.playlist,
      name: links.length == 1 ? tracks.single.title : 'Spotify songs',
      tracks: tracks,
      warning: failed == 0 ? null : '$failed links could not be read',
    );
  }
}

// ----------------------------------------------------------------- Deezer

SourceTrack _deezerTrack(Map<String, dynamic> t, {String album = ''}) =>
    SourceTrack(
      title: (t['title'] as String?) ?? '',
      artist: ((t['artist'] as Map<String, dynamic>?)?['name'] as String?) ?? '',
      album: ((t['album'] as Map<String, dynamic>?)?['title'] as String?) ?? album,
      durationMs: ((t['duration'] as num?)?.toInt() ?? 0) * 1000,
    );

/// The public Deezer API (no key).
class DeezerReader {
  DeezerReader(this.fetcher, {Uri? base, this.maxPages = 50})
      : base = base ?? Uri.parse('https://api.deezer.com/');
  final Fetcher fetcher;
  final Uri base;
  final int maxPages;

  /// The next page Deezer names, only when it is on Deezer's own API
  /// ([base]: https://api.deezer.com/); anything else ends the paging.
  Uri? _sameApi(Object? next) {
    if (next is! String) return null;
    final u = Uri.tryParse(next);
    if (u == null ||
        u.scheme != base.scheme ||
        u.host.toLowerCase() != base.host.toLowerCase() ||
        u.port != base.port ||
        u.userInfo.isNotEmpty ||
        !u.path.startsWith(base.path)) {
      return null;
    }
    return u;
  }

  Future<Map<String, dynamic>> _get(Uri uri) async {
    final String text;
    try {
      text = await fetcher.getText(uri);
    } on FetchException catch (e) {
      throw ImportException('Could not read Deezer (${e.message})');
    }
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic>) throw ImportException('Deezer changed its answers');
    if (json['error'] case final Map<dynamic, dynamic> err) {
      throw ImportException(err['code'] == 800
          ? 'This Deezer link does not exist or is private'
          : 'Deezer refused: ${err['message']}');
    }
    return json;
  }

  Future<SourceList> read(ImportLink l) async {
    switch (l.kind) {
      case LinkKind.track:
        final t = _deezerTrack(await _get(base.resolve('track/${l.id}')));
        return SourceList(
            site: ImportSite.deezer,
            kind: l.kind,
            name: t.title,
            url: l.url,
            tracks: [t]);
      case LinkKind.album:
        final a = await _get(base.resolve('album/${l.id}'));
        final name = (a['title'] as String?) ?? '';
        final artist = ((a['artist'] as Map<String, dynamic>?)?['name'] as String?) ?? '';
        final items = (((a['tracks'] as Map<String, dynamic>?)?['data'] as List<dynamic>?) ?? const [])
            .cast<Map<String, dynamic>>();
        return SourceList(
          site: ImportSite.deezer,
          kind: l.kind,
          name: name,
          url: l.url,
          tracks: [
            for (final t in items)
              _deezerTrack(t, album: name).withArtist(artist),
          ],
        );
      case LinkKind.playlist:
        final pl = await _get(base.resolve('playlist/${l.id}'));
        final tracks = <SourceTrack>[];
        Uri? next = base.resolve('playlist/${l.id}/tracks?limit=100&index=0');
        for (var i = 0; next != null && i < maxPages; i++) {
          final page = await _get(next);
          for (final t in (page['data'] as List<dynamic>? ?? const [])) {
            tracks.add(_deezerTrack(t as Map<String, dynamic>));
          }
          next = _sameApi(page['next']);
        }
        return SourceList(
          site: ImportSite.deezer,
          name: (pl['title'] as String?) ?? 'Deezer playlist',
          url: l.url,
          tracks: tracks,
        );
    }
  }
}

extension on SourceTrack {
  SourceTrack withArtist(String fallback) => artist.isNotEmpty
      ? this
      : SourceTrack(
          title: title, artist: fallback, album: album, durationMs: durationMs);
}

// ------------------------------------------------------------ yt-dlp sites

/// Bandcamp and SoundCloud lists through yt-dlp (PC only): titles and
/// artists, matched on YouTube Music like any other import.
class YtDlpListReader {
  YtDlpListReader(this.runner, this.ytDlp,
      {this.timeout = const Duration(minutes: 2)});
  final ProcessRunner runner;
  final Future<String> Function() ytDlp;
  final Duration timeout;

  static List<String> arguments(String url) => [
        '--ignore-config',
        '--no-plugin-dirs',
        '--flat-playlist',
        '--dump-single-json',
        '--no-warnings',
        '--',
        url,
      ];

  Future<SourceList> read(ImportLink l) async {
    final out = StringBuffer();
    final r = await runner.run(await ytDlp(), arguments(l.url),
        timeout: timeout, onStdout: out.writeln);
    if (!r.ok) throw ImportException('Could not read this ${l.site.label} link');
    return parseYtDlpList(out.toString(), l);
  }
}

SourceList parseYtDlpList(String json, ImportLink l) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    throw ImportException('Could not read this ${l.site.label} link');
  }
  if (decoded is! Map<String, dynamic>) {
    throw ImportException('Could not read this ${l.site.label} link');
  }
  final owner = (decoded['uploader'] ?? decoded['artist'] ?? '') as String;
  SourceTrack track(Map<String, dynamic> e) {
    var title = (e['track'] ?? e['title'] ?? '') as String;
    var artist = (e['artist'] ?? e['uploader'] ?? owner) as String;
    // Bandcamp titles are often "Artist - Title".
    final dash = title.indexOf(' - ');
    if (artist.isEmpty && dash > 0) {
      artist = title.substring(0, dash);
      title = title.substring(dash + 3);
    }
    return SourceTrack(
      title: title,
      artist: artist,
      album: (e['album'] as String?) ?? '',
      durationMs: (((e['duration'] as num?) ?? 0) * 1000).round(),
    );
  }

  final entries = decoded['entries'];
  final tracks = entries is List<dynamic>
      ? [
          for (final e in entries.cast<Map<String, dynamic>>())
            if (((e['title'] ?? e['track']) as String? ?? '').isNotEmpty) track(e),
        ]
      : [track(decoded)];
  return SourceList(
    site: l.site,
    kind: l.kind,
    name: (decoded['title'] as String?) ?? l.site.label,
    url: l.url,
    tracks: tracks,
  );
}

// -------------------------------------------------------------------- CSV

/// RFC 4180-ish: commas or semicolons, quoted fields with "" escapes.
List<List<String>> parseCsvRows(String text) {
  final firstLine = text.split('\n').first;
  final sep = ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length
      ? ';'
      : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == sep) {
      row.add(field.toString());
      field.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(field.toString());
      field.clear();
      if (row.any((f) => f.trim().isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      field.write(c);
    }
  }
  row.add(field.toString());
  if (row.any((f) => f.trim().isNotEmpty)) rows.add(row);
  return rows;
}

/// A CSV with a header row: title, artist, album, duration (Exportify's
/// "Track Name", "Artist Name(s)", "Album Name", "Duration (ms)" too).
SourceList parseCsv(String text, {String name = 'Imported playlist'}) {
  final rows = parseCsvRows(text.startsWith('﻿') ? text.substring(1) : text);
  if (rows.length < 2) throw ImportException('This CSV file has no songs');
  final header = [for (final h in rows.first) h.trim().toLowerCase()];
  // Exact names first, in order of preference, then "name (unit)".
  int col(List<String> names) {
    for (final n in names) {
      final i = header.indexOf(n);
      if (i >= 0) return i;
    }
    for (final n in names) {
      final i = header.indexWhere((h) => h.startsWith('$n ('));
      if (i >= 0) return i;
    }
    return -1;
  }
  final title = col(['title', 'track name', 'track', 'name', 'song']);
  final artist = col(['artist name(s)', 'artist', 'artists', 'artist name']);
  final album = col(['album name', 'album']);
  final duration = col(['duration (ms)', 'duration_ms', 'duration']);
  if (title < 0) throw ImportException('No "title" column in this CSV file');
  String at(List<String> r, int i) => i >= 0 && i < r.length ? r[i].trim() : '';
  int ms(String s) {
    if (s.contains(':')) {
      final parts = s.split(':').map(int.tryParse).toList();
      if (parts.any((p) => p == null)) return 0;
      return parts.fold<int>(0, (a, p) => a * 60 + p!) * 1000;
    }
    final n = num.tryParse(s);
    if (n == null) return 0;
    // Seconds or milliseconds.
    return n > 10000 ? n.round() : (n * 1000).round();
  }

  return SourceList(
    site: ImportSite.csv,
    name: name,
    tracks: [
      for (final r in rows.skip(1))
        if (at(r, title).isNotEmpty)
          SourceTrack(
            title: at(r, title),
            // Exportify separates several artists with commas.
            artist: at(r, artist).replaceAll(';', ', '),
            album: at(r, album),
            durationMs: ms(at(r, duration)),
          ),
    ],
  );
}
