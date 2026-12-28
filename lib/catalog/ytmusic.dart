import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

import 'video_titles.dart';

/// YouTube Music's catalog (search and browse) through its web API
/// ("InnerTube"), in pure Dart so it runs the same on Windows and iOS.
///
/// Every result is a YouTube Music item, so everything shown can be
/// downloaded (plan A1). Items YouTube greys out (unavailable here) are left
/// out, and so are YouTube uploads among songs: those are offered apart, as
/// videos and playlists, with tags taken from their titles.

final _log = Logger('catalog');

class CatalogException implements Exception {
  CatalogException(this.message);
  final String message;
  @override
  String toString() => 'CatalogException: $message';
}

class Thumbnail {
  const Thumbnail(this.url, this.width, this.height);
  final String url;
  final int width;
  final int height;
}

/// The smallest thumbnail at least [size] px wide, else the largest one.
String? pickThumbnail(List<Thumbnail> thumbs, int size) {
  if (thumbs.isEmpty) return null;
  final sorted = [...thumbs]..sort((a, b) => a.width.compareTo(b.width));
  for (final t in sorted) {
    if (t.width >= size) return t.url;
  }
  return sorted.last.url;
}

class ArtistRef {
  const ArtistRef(this.name, [this.browseId]);
  final String name;
  final String? browseId;
}

class AlbumRef {
  const AlbumRef(this.title, [this.browseId]);
  final String title;
  final String? browseId;
}

class CatalogSong {
  const CatalogSong({
    required this.videoId,
    required this.title,
    required this.artists,
    this.artistText = '',
    this.album,
    this.durationMs = 0,
    this.trackNo,
    this.thumbnails = const [],
  });

  final String videoId;
  final String title;
  final List<ArtistRef> artists;

  /// The artists as YouTube Music writes them ("Daft Punk & Pharrell").
  final String artistText;
  final AlbumRef? album;
  final int durationMs;

  /// Position on its album page (album pages only).
  final int? trackNo;
  final List<Thumbnail> thumbnails;

  /// Key of the wanted song this result becomes (`ytm:<videoId>`).
  String get sourceKey => 'ytm:$videoId';

  String get artist => artistText.isNotEmpty
      ? artistText
      : artists.map((a) => a.name).join(', ');

  String? cover([int size = 226]) => pickThumbnail(thumbnails, size);
}

class CatalogAlbum {
  const CatalogAlbum({
    required this.browseId,
    required this.title,
    this.kind = 'Album',
    this.artist = '',
    this.artists = const [],
    this.year,
    this.thumbnails = const [],
  });

  final String browseId;
  final String title;

  /// "Album", "Single", "EP"…, as YouTube Music labels it.
  final String kind;
  final String artist;

  /// Each artist, with its page (search results only).
  final List<ArtistRef> artists;
  final int? year;
  final List<Thumbnail> thumbnails;

  String? cover([int size = 226]) => pickThumbnail(thumbnails, size);
}

class CatalogArtist {
  const CatalogArtist({
    required this.browseId,
    required this.name,
    this.thumbnails = const [],
  });

  final String browseId;
  final String name;
  final List<Thumbnail> thumbnails;

  String? cover([int size = 226]) => pickThumbnail(thumbnails, size);
}

/// Longer than this, a video is likely a whole album in one file.
const kWholeAlbumMs = 20 * 60 * 1000;

/// A YouTube video (search › Videos): soundtracks often live there.
class CatalogVideo {
  const CatalogVideo({
    required this.song,
    required this.title,
    this.channel = '',
    this.views = '',
  });

  /// What is downloaded: tags cleaned from the title (see
  /// [cleanVideoSong]), the video's thumbnail as cover.
  final CatalogSong song;

  /// The video's own title, as YouTube shows it.
  final String title;
  final String channel;

  /// "1M views".
  final String views;

  String get videoId => song.videoId;
  int get durationMs => song.durationMs;

  /// A whole album in one file, likely.
  bool get isLong => durationMs > kWholeAlbumMs;

  String? cover([int size = 226]) => song.cover(size);
}

/// A YouTube playlist (search › Playlists).
class CatalogPlaylist {
  const CatalogPlaylist({
    required this.browseId,
    required this.title,
    this.owner = '',
    this.views = '',
    this.thumbnails = const [],
  });

  /// "VLPL…": what [Catalog.playlist] takes.
  final String browseId;
  final String title;
  final String owner;

  /// "149K views".
  final String views;
  final List<Thumbnail> thumbnails;

  /// The id in youtube.com links ("PL…").
  String get playlistId =>
      browseId.startsWith('VL') ? browseId.substring(2) : browseId;

  String? cover([int size = 226]) => pickThumbnail(thumbnails, size);
}

class SearchResults {
  const SearchResults({
    this.songs = const [],
    this.albums = const [],
    this.artists = const [],
    this.videos = const [],
    this.playlists = const [],
  });
  final List<CatalogSong> songs;
  final List<CatalogAlbum> albums;
  final List<CatalogArtist> artists;
  final List<CatalogVideo> videos;
  final List<CatalogPlaylist> playlists;

  bool get isEmpty =>
      songs.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      videos.isEmpty &&
      playlists.isEmpty;
}

class AlbumPage {
  const AlbumPage(this.album, this.tracks);
  final CatalogAlbum album;
  final List<CatalogSong> tracks;
}

class ArtistPage {
  const ArtistPage({
    required this.artist,
    this.topSongs = const [],
    this.albums = const [],
    this.singles = const [],
    this.allSongsBrowseId,
  });
  final CatalogArtist artist;
  final List<CatalogSong> topSongs;
  final List<CatalogAlbum> albums;
  final List<CatalogAlbum> singles;

  /// Browse id of the playlist with all the artist's songs, if offered.
  final String? allSongsBrowseId;
}

/// What the UI and the importers need from a catalog.
abstract interface class Catalog {
  Future<SearchResults> search(String query);
  Future<List<CatalogSong>> searchSongs(String query);
  Future<AlbumPage> album(String browseId);
  Future<ArtistPage> artist(String browseId);

  /// A playlist's songs, all pages (import from a link, Task 11).
  Future<PlaylistPage> playlist(String playlistId);
}

class PlaylistPage {
  const PlaylistPage(this.title, this.tracks,
      {this.owner = '', this.views = '', this.thumbnails = const []});
  final String title;
  final List<CatalogSong> tracks;

  /// Who made it ("Carno.39").
  final String owner;

  /// "149K views".
  final String views;
  final List<Thumbnail> thumbnails;

  String? cover([int size = 226]) => pickThumbnail(thumbnails, size);
}

/// Search filters (`params`) of YouTube Music's search page.
abstract final class _Filter {
  static const songs = 'EgWKAQIIAWoMEA4QChADEAQQCRAF';
  static const albums = 'EgWKAQIYAWoMEA4QChADEAQQCRAF';
  static const artists = 'EgWKAQIgAWoMEA4QChADEAQQCRAF';
  static const videos = 'EgWKAQIQAWoMEA4QChADEAQQCRAF';
  static const playlists = 'EgeKAQQoAEABagwQDhAKEAMQBBAJEAU=';
}

class YtMusicCatalog implements Catalog {
  YtMusicCatalog({
    Uri? base,
    HttpClient? client,
    this.language = 'en',
    this.country = 'US',
    this.timeout = const Duration(seconds: 20),
  })  : base = base ?? Uri.parse('https://music.youtube.com/youtubei/v1/'),
        _client = client ?? HttpClient();

  final Uri base;
  final String language;
  final String country;
  final Duration timeout;
  final HttpClient _client;

  static const clientVersion = '1.20251201.01.00';
  static const _userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36';

  void close() => _client.close(force: true);

  Future<Map<String, dynamic>> _post(
      String endpoint, Map<String, dynamic> body) async {
    final uri = base.resolve('$endpoint?prettyPrint=false');
    try {
      final req = await _client.postUrl(uri).timeout(timeout);
      req.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.userAgentHeader, _userAgent)
        ..set('Origin', 'https://music.youtube.com');
      req.write(jsonEncode({
        'context': {
          'client': {
            'clientName': 'WEB_REMIX',
            'clientVersion': clientVersion,
            'hl': language,
            'gl': country,
          },
        },
        ...body,
      }));
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode != 200) {
        throw CatalogException('YouTube Music answered ${res.statusCode}');
      }
      final json = jsonDecode(text);
      if (json is! Map<String, dynamic>) {
        throw CatalogException('unexpected answer');
      }
      return json;
    } on CatalogException {
      rethrow;
    } on TimeoutException {
      throw CatalogException('YouTube Music did not answer in time');
    } on IOException catch (e) {
      throw CatalogException('network error: $e');
    } on FormatException {
      throw CatalogException('unreadable answer');
    }
  }

  Future<Map<String, dynamic>> _search(String query, String filter) =>
      _post('search', {'query': query, 'params': filter});

  /// Songs, albums and artists, with videos and playlists asked at the same
  /// time: those two failing only leaves them out.
  @override
  Future<SearchResults> search(String query) async {
    final videos = _optional(
        'videos', () async => parseVideoResults(await _search(query, _Filter.videos)));
    final playlists = _optional('playlists',
        () async => parsePlaylistResults(await _search(query, _Filter.playlists)));
    final r = await Future.wait([
      _search(query, _Filter.songs),
      _search(query, _Filter.albums),
      _search(query, _Filter.artists),
    ]);
    return SearchResults(
      songs: parseSongResults(r[0]),
      albums: parseAlbumResults(r[1]),
      artists: parseArtistResults(r[2]),
      videos: await videos,
      playlists: await playlists,
    );
  }

  static Future<List<T>> _optional<T>(
      String what, Future<List<T>> Function() search) async {
    try {
      return await search();
    } on Object catch (e) {
      _log.warning('$what search failed: $e');
      return <T>[];
    }
  }

  @override
  Future<List<CatalogSong>> searchSongs(String query) async =>
      parseSongResults(await _search(query, _Filter.songs));

  /// Artists only (library artist pictures): one request, not three.
  Future<List<CatalogArtist>> searchArtists(String query) async =>
      parseArtistResults(await _search(query, _Filter.artists));

  @override
  Future<AlbumPage> album(String browseId) async =>
      parseAlbumPage(browseId, await _post('browse', {'browseId': browseId}));

  @override
  Future<ArtistPage> artist(String browseId) async =>
      parseArtistPage(browseId, await _post('browse', {'browseId': browseId}));

  /// At most [maxPages] pages of about 100 songs.
  @override
  Future<PlaylistPage> playlist(String playlistId, {int maxPages = 50}) async {
    final id = playlistId.startsWith('VL') ? playlistId : 'VL$playlistId';
    final first = parsePlaylistPage(await _post('browse', {'browseId': id}));
    final tracks = [...first.page.tracks];
    var next = first.next;
    for (var i = 0; next != null && i < maxPages; i++) {
      final more = parsePlaylistContinuation(
          await _post('browse', {'continuation': next}));
      tracks.addAll(more.tracks);
      next = more.next;
    }
    final p = first.page;
    return PlaylistPage(p.title, cleanVideoSongs(tracks),
        owner: p.owner, views: p.views, thumbnails: p.thumbnails);
  }
}

// ------------------------------------------------------------------ parsing
// Pure functions over decoded JSON, tested against recorded answers. A
// malformed item is skipped (and logged); a malformed page throws
// [CatalogException].

typedef _J = Map<String, dynamic>;

/// Walks [path] (keys and list indexes) from [o]; null when absent.
Object? _at(Object? o, List<Object> path) {
  var cur = o;
  for (final p in path) {
    if (p is String && cur is Map<String, dynamic>) {
      cur = cur[p];
    } else if (p is int && cur is List<dynamic> && p < cur.length) {
      cur = cur[p];
    } else {
      return null;
    }
  }
  return cur;
}

_J? _map(Object? o, List<Object> path) {
  final v = _at(o, path);
  return v is _J ? v : null;
}

List<dynamic> _list(Object? o, List<Object> path) {
  final v = _at(o, path);
  return v is List<dynamic> ? v : const [];
}

String? _str(Object? o, List<Object> path) {
  final v = _at(o, path);
  return v is String ? v : null;
}

List<_J> _runs(Object? text) => [
      for (final r in _list(text, ['runs']))
        if (r is _J && r['text'] is String) r,
    ];

String _text(Object? text) => _runs(text).map((r) => r['text']).join();

String? _browseId(Object? run) =>
    _str(run, ['navigationEndpoint', 'browseEndpoint', 'browseId']);

const _separator = ' • ';

/// Splits runs at " • " separators.
List<List<_J>> _groups(List<_J> runs) {
  final out = <List<_J>>[[]];
  for (final r in runs) {
    if (r['text'] == _separator) {
      out.add([]);
    } else {
      out.last.add(r);
    }
  }
  return out.where((g) => g.isNotEmpty).toList();
}

List<_J> _columnRuns(_J item, int i) => _runs(_at(item, [
      'flexColumns',
      i,
      'musicResponsiveListItemFlexColumnRenderer',
      'text',
    ]));

List<Thumbnail> _thumbs(Object? renderer) => [
      for (final t in _list(renderer, [
        'musicThumbnailRenderer',
        'thumbnail',
        'thumbnails',
      ]))
        if (t is _J && t['url'] is String)
          Thumbnail(t['url'] as String, (t['width'] as num?)?.toInt() ?? 0,
              (t['height'] as num?)?.toInt() ?? 0),
    ];

final _duration = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{2})$');

/// "5:38" or "1:02:03" → milliseconds; null when not a duration.
int? parseDuration(String s) {
  final m = _duration.firstMatch(s.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1) ?? '0');
  return ((h * 60 + int.parse(m.group(2)!)) * 60 + int.parse(m.group(3)!)) *
      1000;
}

final _year = RegExp(r'^\d{4}$');

bool _isArtistRun(_J r) => (_browseId(r) ?? '').startsWith('UC');
bool _isAlbumRun(_J r) => (_browseId(r) ?? '').startsWith('MPRE');

/// A YouTube channel, not a YouTube Music artist: it has no artist page.
bool _isUserChannel(_J r) =>
    _str(r, [
      'navigationEndpoint',
      'browseEndpoint',
      'browseEndpointContextSupportedConfigs',
      'browseEndpointContextMusicConfig',
      'pageType',
    ]) ==
    'MUSIC_PAGE_TYPE_USER_CHANNEL';

List<ArtistRef> _artistRefs(List<_J> group) => [
      for (final r in group)
        if (_isArtistRun(r) || !const {', ', ' & ', ' and '}.contains(r['text']))
          ArtistRef((r['text'] as String).trim(),
              _isUserChannel(r) ? null : _browseId(r)),
    ];

/// Music video types that are real songs: audio tracks and official videos.
const _songTypes = {'MUSIC_VIDEO_TYPE_ATV', 'MUSIC_VIDEO_TYPE_OMV'};

String? _videoType(_J item) {
  final overlay = _map(item, [
    'overlay',
    'musicItemThumbnailOverlayRenderer',
    'content',
    'musicPlayButtonRenderer',
    'playNavigationEndpoint',
    'watchEndpoint',
  ]);
  return _str(overlay, [
    'watchEndpointMusicSupportedConfigs',
    'watchEndpointMusicConfig',
    'musicVideoType',
  ]);
}

String? _videoId(_J item) =>
    _str(item, ['playlistItemData', 'videoId']) ??
    _str(item, [
      'overlay',
      'musicItemThumbnailOverlayRenderer',
      'content',
      'musicPlayButtonRenderer',
      'playNavigationEndpoint',
      'watchEndpoint',
      'videoId',
    ]);

/// Never downloadable, even among videos: the user's own uploads to
/// YouTube Music, podcast episodes.
const _neverTypes = {
  'MUSIC_VIDEO_TYPE_PRIVATELY_OWNED_TRACK',
  'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
};

/// Greyed out by YouTube Music (not playable here), or not a song. With
/// [videos], YouTube uploads count (videos, playlists).
bool _unavailable(_J item, {bool videos = false}) {
  if (item['musicItemRendererDisplayPolicy'] ==
      'MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT') {
    return true;
  }
  final type = _videoType(item);
  if (type == null) return false;
  return videos ? _neverTypes.contains(type) : !_songTypes.contains(type);
}

/// Parses one song row. [fallbackArtist] / [album] fill what album pages
/// leave out. [videos]: YouTube uploads too.
CatalogSong? _songRow(_J item,
    {String? fallbackArtist,
    AlbumRef? album,
    List<Thumbnail>? thumbs,
    bool videos = false}) {
  if (_unavailable(item, videos: videos)) return null;
  final videoId = _videoId(item);
  final title = _text(_at(item, [
    'flexColumns',
    0,
    'musicResponsiveListItemFlexColumnRenderer',
    'text',
  ]));
  if (videoId == null || videoId.isEmpty || title.isEmpty) return null;

  final details = _groups(_columnRuns(item, 1));
  var artists = <ArtistRef>[];
  var artistText = '';
  AlbumRef? foundAlbum;
  int? duration;
  for (final g in details) {
    final text = g.map((r) => r['text']).join();
    if (g.any(_isAlbumRun)) {
      final r = g.firstWhere(_isAlbumRun);
      foundAlbum = AlbumRef(r['text'] as String, _browseId(r));
    } else if (parseDuration(text) case final d?) {
      duration = d;
    } else if (artists.isEmpty && text != 'Song' && text != 'Video') {
      artists = _artistRefs(g);
      artistText = text;
    }
  }
  // Artist pages put the album in its own column.
  for (var c = 2; foundAlbum == null && c < 4; c++) {
    for (final r in _columnRuns(item, c)) {
      if (_isAlbumRun(r)) {
        foundAlbum = AlbumRef(r['text'] as String, _browseId(r));
        break;
      }
    }
  }
  duration ??= parseDuration(_text(_at(item, [
    'fixedColumns',
    0,
    'musicResponsiveListItemFixedColumnRenderer',
    'text',
  ])));
  if (artists.isEmpty && fallbackArtist != null) {
    artists = [ArtistRef(fallbackArtist)];
    artistText = fallbackArtist;
  }
  final index = int.tryParse(_text(item['index']));
  final own = _thumbs(item['thumbnail']);
  return CatalogSong(
    videoId: videoId,
    title: title,
    artists: artists,
    artistText: artistText,
    album: foundAlbum ?? album,
    durationMs: duration ?? 0,
    trackNo: index,
    thumbnails: own.isNotEmpty ? own : (thumbs ?? const []),
  );
}

List<_J> _searchShelfItems(_J json) {
  final sections = _list(json, [
    'contents',
    'tabbedSearchResultsRenderer',
    'tabs',
    0,
    'tabRenderer',
    'content',
    'sectionListRenderer',
    'contents',
  ]);
  if (_at(json, ['contents', 'tabbedSearchResultsRenderer']) == null) {
    throw CatalogException('not a search page');
  }
  return [
    for (final s in sections)
      for (final it in _list(s, ['musicShelfRenderer', 'contents']))
        ?_map(it, ['musicResponsiveListItemRenderer']),
  ];
}

T? _guard<T>(String what, T? Function() parse) {
  try {
    return parse();
  } on Object catch (e) {
    // TypeError and friends: one odd item must not lose the whole page.
    _log.warning('skipped a $what: $e');
    return null;
  }
}

List<CatalogSong> parseSongResults(Map<String, dynamic> json) => [
      for (final it in _searchShelfItems(json))
        ?_guard('song', () => _songRow(it)),
    ];

CatalogAlbum? _albumRow(_J item) {
  final browseId = _str(item, ['navigationEndpoint', 'browseEndpoint', 'browseId']);
  final title = _text(_at(item, [
    'flexColumns',
    0,
    'musicResponsiveListItemFlexColumnRenderer',
    'text',
  ]));
  if (browseId == null || !browseId.startsWith('MPRE') || title.isEmpty) {
    return null;
  }
  final groups = _groups(_columnRuns(item, 1));
  var kind = 'Album';
  var artist = '';
  var artists = const <ArtistRef>[];
  int? year;
  for (final (i, g) in groups.indexed) {
    final text = g.map((r) => r['text']).join();
    if (i == 0 && !g.any(_isArtistRun)) {
      kind = text;
    } else if (_year.hasMatch(text)) {
      year = int.parse(text);
    } else if (artist.isEmpty) {
      artist = text;
      artists = _artistRefs(g);
    }
  }
  return CatalogAlbum(
    browseId: browseId,
    title: title,
    kind: kind,
    artist: artist,
    artists: artists,
    year: year,
    thumbnails: _thumbs(item['thumbnail']),
  );
}

List<CatalogAlbum> parseAlbumResults(Map<String, dynamic> json) => [
      for (final it in _searchShelfItems(json))
        ?_guard('album', () => _albumRow(it)),
    ];

List<CatalogArtist> parseArtistResults(Map<String, dynamic> json) => [
      for (final it in _searchShelfItems(json))
        ?_guard('artist', () {
          final id =
              _str(it, ['navigationEndpoint', 'browseEndpoint', 'browseId']);
          final name = _text(_at(it, [
            'flexColumns',
            0,
            'musicResponsiveListItemFlexColumnRenderer',
            'text',
          ]));
          if (id == null || !id.startsWith('UC') || name.isEmpty) return null;
          return CatalogArtist(
              browseId: id, name: name, thumbnails: _thumbs(it['thumbnail']));
        }),
    ];

AlbumPage parseAlbumPage(String browseId, Map<String, dynamic> json) {
  final two = _map(json, ['contents', 'twoColumnBrowseResultsRenderer']);
  final header = _map(two, [
    'tabs',
    0,
    'tabRenderer',
    'content',
    'sectionListRenderer',
    'contents',
    0,
    'musicResponsiveHeaderRenderer',
  ]);
  if (two == null || header == null) throw CatalogException('not an album');
  final title = _text(header['title']);
  final artist = _text(header['straplineTextOne']);
  var kind = 'Album';
  int? year;
  for (final (i, g) in _groups(_runs(header['subtitle'])).indexed) {
    final text = g.map((r) => r['text']).join();
    if (_year.hasMatch(text)) {
      year = int.parse(text);
    } else if (i == 0) {
      kind = text;
    }
  }
  final thumbs = _thumbs(header['thumbnail']);
  final album = CatalogAlbum(
    browseId: browseId,
    title: title,
    kind: kind,
    artist: artist,
    year: year,
    thumbnails: thumbs,
  );
  final ref = AlbumRef(title, browseId);
  final tracks = <CatalogSong>[];
  for (final s in _list(two, ['secondaryContents', 'sectionListRenderer', 'contents'])) {
    for (final it in _list(s, ['musicShelfRenderer', 'contents'])) {
      final row = _map(it, ['musicResponsiveListItemRenderer']);
      if (row == null) continue;
      final song = _guard('album track',
          () => _songRow(row, fallbackArtist: artist, album: ref, thumbs: thumbs));
      if (song != null) tracks.add(song);
    }
  }
  return AlbumPage(album, tracks);
}

CatalogAlbum? _twoRowAlbum(_J item, String artist) {
  final id = _str(item, ['navigationEndpoint', 'browseEndpoint', 'browseId']);
  final title = _text(item['title']);
  if (id == null || !id.startsWith('MPRE') || title.isEmpty) return null;
  var kind = 'Album';
  int? year;
  for (final g in _groups(_runs(item['subtitle']))) {
    final text = g.map((r) => r['text']).join();
    if (_year.hasMatch(text)) {
      year = int.parse(text);
    } else {
      kind = text;
    }
  }
  return CatalogAlbum(
    browseId: id,
    title: title,
    kind: kind,
    artist: artist,
    year: year,
    thumbnails: _thumbs(item['thumbnailRenderer']),
  );
}

ArtistPage parseArtistPage(String browseId, Map<String, dynamic> json) {
  final header = _map(json, ['header', 'musicImmersiveHeaderRenderer']) ??
      _map(json, ['header', 'musicVisualHeaderRenderer']);
  final sections = _list(json, [
    'contents',
    'singleColumnBrowseResultsRenderer',
    'tabs',
    0,
    'tabRenderer',
    'content',
    'sectionListRenderer',
    'contents',
  ]);
  if (header == null) throw CatalogException('not an artist');
  final name = _text(header['title']);
  final artist = CatalogArtist(
    browseId: browseId,
    name: name,
    thumbnails: _thumbs(header['thumbnail']),
  );
  final top = <CatalogSong>[];
  final albums = <CatalogAlbum>[];
  final singles = <CatalogAlbum>[];
  String? allSongs;
  for (final s in sections) {
    if (_map(s, ['musicShelfRenderer']) case final shelf?) {
      allSongs ??= _browseId(_runs(shelf['title']).firstOrNull);
      for (final it in _list(shelf, ['contents'])) {
        final row = _map(it, ['musicResponsiveListItemRenderer']);
        if (row == null) continue;
        final song =
            _guard('top song', () => _songRow(row, fallbackArtist: name));
        if (song != null) top.add(song);
      }
    } else if (_map(s, ['musicCarouselShelfRenderer']) case final shelf?) {
      final title = _text(_at(shelf, [
        'header',
        'musicCarouselShelfBasicHeaderRenderer',
        'title',
      ]));
      final target = switch (title) {
        'Albums' => albums,
        'Singles & EPs' || 'Singles' => singles,
        _ => null,
      };
      if (target == null) continue;
      for (final it in _list(shelf, ['contents'])) {
        final row = _map(it, ['musicTwoRowItemRenderer']);
        if (row == null) continue;
        final a = _guard('album', () => _twoRowAlbum(row, name));
        if (a != null) target.add(a);
      }
    }
  }
  return ArtistPage(
    artist: artist,
    topSongs: top,
    albums: albums,
    singles: singles,
    allSongsBrowseId: allSongs,
  );
}

// ---------------------------------------------------------------- playlists

/// A playlist's first page, and the token for the next one.
({PlaylistPage page, String? next}) parsePlaylistPage(Map<String, dynamic> json) {
  final two = _map(json, ['contents', 'twoColumnBrowseResultsRenderer']);
  if (two == null) throw CatalogException('not a playlist');
  final header = _map(two, [
    'tabs',
    0,
    'tabRenderer',
    'content',
    'sectionListRenderer',
    'contents',
    0,
  ]);
  final h = header == null
      ? null
      : (_map(header, ['musicResponsiveHeaderRenderer']) ??
          _map(header, [
            'musicEditablePlaylistDetailHeaderRenderer',
            'header',
            'musicResponsiveHeaderRenderer',
          ]));
  final title = h == null ? '' : _text(h['title']);
  final owner = h == null
      ? ''
      : (_str(h, ['facepile', 'avatarStackViewModel', 'text', 'content']) ??
              _text(h['straplineTextOne']))
          .trim();
  var views = '';
  for (final g in _groups(_runs(h?['secondSubtitle']))) {
    final text = g.map((r) => r['text']).join();
    if (_views.hasMatch(text)) views = text;
  }
  final thumbs = _thumbs(h?['thumbnail']);
  PlaylistPage page(List<CatalogSong> tracks) => PlaylistPage(title, tracks,
      owner: owner, views: views, thumbnails: thumbs);
  for (final s in _list(two, ['secondaryContents', 'sectionListRenderer', 'contents'])) {
    final shelf = _map(s, ['musicPlaylistShelfRenderer']);
    if (shelf == null) continue;
    final (tracks, next) = _playlistItems(_list(shelf, ['contents']));
    return (
      page: page(tracks),
      next: next ??
          _str(shelf, ['continuations', 0, 'nextContinuationData', 'continuation']),
    );
  }
  return (page: page(const []), next: null);
}

/// A later page: the songs and the token for the one after.
({List<CatalogSong> tracks, String? next}) parsePlaylistContinuation(
    Map<String, dynamic> json) {
  final old = _map(json, ['continuationContents', 'musicPlaylistShelfContinuation']);
  if (old != null) {
    final (tracks, next) = _playlistItems(_list(old, ['contents']));
    return (
      tracks: tracks,
      next: next ??
          _str(old, ['continuations', 0, 'nextContinuationData', 'continuation']),
    );
  }
  final items = _list(json, [
    'onResponseReceivedActions',
    0,
    'appendContinuationItemsAction',
    'continuationItems',
  ]);
  final (tracks, next) = _playlistItems(items);
  return (tracks: tracks, next: next);
}

(List<CatalogSong>, String?) _playlistItems(List<dynamic> items) {
  final tracks = <CatalogSong>[];
  String? next;
  for (final it in items) {
    final row = _map(it, ['musicResponsiveListItemRenderer']);
    if (row != null) {
      final song =
          _guard('playlist track', () => _songRow(row, videos: true));
      if (song != null) tracks.add(song);
      continue;
    }
    next ??= _str(it, [
      'continuationItemRenderer',
      'continuationEndpoint',
      'continuationCommand',
      'token',
    ]);
  }
  return (tracks, next);
}

// ------------------------------------------------------- videos, playlists

final _views = RegExp(r'^[\d.,]+[KMB]? views?$');

/// The channel and the view count of a video or playlist row
/// ("Carno.39 • 149K views").
(String, String) _ownerAndViews(_J item) {
  var owner = '';
  var views = '';
  for (final g in _groups(_columnRuns(item, 1))) {
    final text = g.map((r) => r['text']).join().trim();
    if (_views.hasMatch(text)) {
      views = text;
    } else if (owner.isEmpty &&
        parseDuration(text) == null &&
        !const {'Video', 'Playlist', 'Song'}.contains(text)) {
      owner = text;
    }
  }
  return (owner, views);
}

CatalogVideo? _videoRow(_J item) {
  final song = _songRow(item, videos: true);
  if (song == null) return null;
  final (channel, views) = _ownerAndViews(item);
  return CatalogVideo(
    song: cleanVideoSong(song),
    title: song.title,
    channel: channel.isNotEmpty ? channel : song.artist,
    views: views,
  );
}

/// Search › Videos.
List<CatalogVideo> parseVideoResults(Map<String, dynamic> json) => [
      for (final it in _searchShelfItems(json))
        ?_guard('video', () => _videoRow(it)),
    ];

CatalogPlaylist? _playlistRow(_J item) {
  final id = _str(item, ['navigationEndpoint', 'browseEndpoint', 'browseId']);
  final title = _text(_at(item, [
    'flexColumns',
    0,
    'musicResponsiveListItemFlexColumnRenderer',
    'text',
  ]));
  if (id == null || !id.startsWith('VL') || title.isEmpty) return null;
  final (owner, views) = _ownerAndViews(item);
  return CatalogPlaylist(
    browseId: id,
    title: title,
    owner: owner,
    views: views,
    thumbnails: _thumbs(item['thumbnail']),
  );
}

/// Search › Playlists (community playlists).
List<CatalogPlaylist> parsePlaylistResults(Map<String, dynamic> json) => [
      for (final it in _searchShelfItems(json))
        ?_guard('playlist', () => _playlistRow(it)),
    ];

CatalogSong _retag(CatalogSong s,
        {String? title, String? artist, String? album}) =>
    CatalogSong(
      videoId: s.videoId,
      title: title ?? s.title,
      artists: artist == null ? s.artists : [ArtistRef(artist)],
      artistText: artist ?? s.artistText,
      album: album == null ? s.album : AlbumRef(album),
      durationMs: s.durationMs,
      trackNo: s.trackNo,
      thumbnails: s.thumbnails,
    );

/// Has a YouTube Music artist (with a page), not just a channel.
bool _hasArtist(CatalogSong s) => s.artists.any((a) => a.browseId != null);

/// A video's tags from its title ([cleanVideoTitle]). Songs with an album
/// are catalog songs: kept as they are.
CatalogSong cleanVideoSong(CatalogSong s) {
  if (s.album != null) return s;
  final c = cleanVideoTitle(s.title);
  return _retag(s,
      title: c.title,
      artist: _hasArtist(s) ? null : c.artist,
      album: c.album);
}

/// A YouTube playlist's songs: the prefix most titles share ("SubaHibi OST:
/// ") is taken off and becomes their album (or artist, see
/// [TitlePrefix.isAlbum]); the other videos are cleaned one by one.
List<CatalogSong> cleanVideoSongs(List<CatalogSong> songs) {
  final videos = [
    for (final (i, s) in songs.indexed)
      if (s.album == null) i,
  ];
  final prefix = commonTitlePrefix([for (final i in videos) songs[i].title]);
  final out = [...songs];
  for (final (n, i) in videos.indexed) {
    final s = songs[i];
    final title = prefix?.titles[n];
    if (prefix == null || title == null) {
      out[i] = cleanVideoSong(s);
    } else if (prefix.isAlbum) {
      out[i] = _retag(s, title: title, album: prefix.name);
    } else {
      out[i] = _retag(s,
          title: title, artist: _hasArtist(s) ? null : prefix.name);
    }
  }
  return out;
}
