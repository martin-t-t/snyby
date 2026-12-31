import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// AniList, read only (spec §4.1): a user's public Watching list, by
/// username, and its search. No key, no login: one GraphQL POST each.

/// The list is private, or no user has this name.
class AniListPrivateOrUnknown implements Exception {
  const AniListPrivateOrUnknown(this.userName);
  final String userName;

  static const message = "This list is private or doesn't exist. Make it "
      'public in AniList › Settings › Lists, or check the username.';

  @override
  String toString() => 'AniListPrivateOrUnknown($userName)';
}

/// AniList couldn't be reached or answered something unexpected. The
/// cached list stays.
class AniListUnavailable implements Exception {
  const AniListUnavailable(this.reason);
  final String reason;

  @override
  String toString() => 'AniListUnavailable: $reason';
}

/// One show on the list, with where the user is in it.
class AniListEntry {
  const AniListEntry({
    required this.mediaId,
    required this.titleRomaji,
    required this.progress,
    required this.listStatus,
    required this.updatedAt,
    this.idMal,
    this.titleEnglish,
    this.titleNative,
    this.synonyms = const [],
    this.episodes,
    this.mediaStatus,
    this.nextEpisode,
    this.nextAiringAt,
    this.coverUrl,
    this.color,
    this.bannerUrl,
    this.season,
    this.seasonYear,
    this.format,
    this.duration,
    this.score,
  });

  final int mediaId;
  final int? idMal;
  final String titleRomaji;
  final String? titleEnglish;
  final String? titleNative;
  final List<String> synonyms;

  /// Episodes in the show, when known (null while airing with no count).
  final int? episodes;

  /// FINISHED, RELEASING, NOT_YET_RELEASED, CANCELLED, HIATUS.
  final String? mediaStatus;

  /// The next episode to air and when.
  final int? nextEpisode;
  final DateTime? nextAiringAt;

  final String? coverUrl;

  /// AniList's cover colour, '#e4a15d'.
  final String? color;
  final String? bannerUrl;
  final String? season;
  final int? seasonYear;
  final String? format;

  /// Minutes per episode.
  final int? duration;

  /// Episodes the user has watched (AniList's number, the reference).
  final int progress;

  /// CURRENT or REPEATING.
  final String listStatus;
  final double? score;
  final DateTime updatedAt;

  /// Episodes out so far: up to the next to air, else all of them.
  int? get aired => nextEpisode != null ? nextEpisode! - 1 : episodes;

  /// Aired episodes the user hasn't watched yet.
  int get toWatch {
    final a = aired;
    return a == null ? 0 : (a - progress).clamp(0, a);
  }

  /// The title to show: English when there is one, else romaji.
  String get title => titleEnglish?.isNotEmpty == true ? titleEnglish! : titleRomaji;

  static AniListEntry fromJson(Map<String, dynamic> e) {
    final m = e['media'] as Map<String, dynamic>;
    final t = (m['title'] as Map<String, dynamic>?) ?? const {};
    final next = m['nextAiringEpisode'] as Map<String, dynamic>?;
    final cover = m['coverImage'] as Map<String, dynamic>?;
    DateTime? seconds(Object? v) => v is int
        ? DateTime.fromMillisecondsSinceEpoch(v * 1000, isUtc: true)
        : null;
    return AniListEntry(
      mediaId: m['id'] as int,
      idMal: m['idMal'] as int?,
      titleRomaji: (t['romaji'] as String?) ?? '',
      titleEnglish: t['english'] as String?,
      titleNative: t['native'] as String?,
      synonyms: [
        for (final s in (m['synonyms'] as List?) ?? const []) s as String
      ],
      episodes: m['episodes'] as int?,
      mediaStatus: m['status'] as String?,
      nextEpisode: next?['episode'] as int?,
      nextAiringAt: seconds(next?['airingAt']),
      coverUrl: cover?['extraLarge'] as String?,
      color: cover?['color'] as String?,
      bannerUrl: m['bannerImage'] as String?,
      season: m['season'] as String?,
      seasonYear: m['seasonYear'] as int?,
      format: m['format'] as String?,
      duration: m['duration'] as int?,
      progress: (e['progress'] as int?) ?? 0,
      listStatus: (e['status'] as String?) ?? 'CURRENT',
      score: (e['score'] as num?)?.toDouble(),
      updatedAt: seconds(e['updatedAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// What came back from one POST.
typedef AniListResponse = ({int status, String body, Duration? retryAfter});

/// Sends a GraphQL body to AniList. Tests pass a fake with recorded JSON.
abstract interface class AniListTransport {
  Future<AniListResponse> post(String jsonBody);
}

class IoAniListTransport implements AniListTransport {
  IoAniListTransport(
      {HttpClient? client, this.timeout = const Duration(seconds: 20)})
      : _client = client ?? HttpClient();

  static final endpoint = Uri.parse('https://graphql.anilist.co');

  final HttpClient _client;
  final Duration timeout;

  void close() => _client.close(force: true);

  @override
  Future<AniListResponse> post(String jsonBody) async {
    final req = await _client.postUrl(endpoint).timeout(timeout);
    req.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.acceptHeader, 'application/json')
      ..set(HttpHeaders.userAgentHeader, 'SnyBy');
    req.add(utf8.encode(jsonBody));
    final res = await req.close().timeout(timeout);
    final body = await res.transform(utf8.decoder).join().timeout(timeout);
    final wait = int.tryParse(res.headers.value('retry-after') ?? '');
    return (
      status: res.statusCode,
      body: body,
      retryAfter: wait == null ? null : Duration(seconds: wait),
    );
  }
}

class AniListClient {
  AniListClient(
      {AniListTransport? transport, Future<void> Function(Duration)? wait})
      : _transport = transport ?? IoAniListTransport(),
        _wait = wait ?? Future<void>.delayed;

  final AniListTransport _transport;
  final Future<void> Function(Duration) _wait;

  /// Tries after a 429 before giving up.
  static const maxTries = 3;

  /// The longest SnyBy waits on a 429 (AniList asks for about a minute).
  static const maxWait = Duration(seconds: 90);

  static const _showFields = '''
fragment show on Media {
  id
  idMal
  title { romaji english native }
  synonyms
  episodes
  status
  nextAiringEpisode { episode airingAt }
  coverImage { extraLarge color }
  bannerImage
  season
  seasonYear
  format
  duration
}''';

  static const watchingQuery = '''
query (\$userName: String) {
  MediaListCollection(userName: \$userName, type: ANIME, status_in: [CURRENT, REPEATING]) {
    lists {
      entries {
        progress
        score
        status
        updatedAt
        media {
          ...show
        }
      }
    }
  }
}
$_showFields''';

  /// The best matches first; adult shows are left out.
  static const searchQuery = '''
query (\$search: String) {
  Page(perPage: 24) {
    media(search: \$search, type: ANIME, isAdult: false, sort: SEARCH_MATCH) {
      ...show
    }
  }
}
$_showFields''';

  static const showQuery = '''
query (\$id: Int) {
  Page(perPage: 1) {
    media(id: \$id, type: ANIME) {
      ...show
    }
  }
}
$_showFields''';

  /// Every anime called something like [words], on a list or not: nobody's
  /// progress in it. Throws [AniListUnavailable]; a 429 is not waited for,
  /// someone is looking at the page.
  Future<List<AniListEntry>> search(String words) =>
      _shows(searchQuery, {'search': words.trim()});

  /// The show [mediaId] as AniList has it now, or null. Throws
  /// [AniListUnavailable].
  Future<AniListEntry?> show(int mediaId) async =>
      (await _shows(showQuery, {'id': mediaId})).firstOrNull;

  Future<List<AniListEntry>> _shows(
      String query, Map<String, Object> variables) async {
    final res =
        await _post(jsonEncode({'query': query, 'variables': variables}));
    try {
      if (res.status == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        final page = (json['data'] as Map<String, dynamic>)['Page']
            as Map<String, dynamic>;
        return [
          for (final m in page['media'] as List<dynamic>)
            AniListEntry.fromJson({'media': m}),
        ];
      }
    } on Object {
      // Not an answer SnyBy knows: below.
    }
    throw AniListUnavailable('AniList answered ${res.status}');
  }

  Future<AniListResponse> _post(String body) async {
    try {
      return await _transport.post(body);
    } on SocketException catch (e) {
      throw AniListUnavailable('offline (${e.message})');
    } on TimeoutException {
      throw const AniListUnavailable('timed out');
    } on HttpException catch (e) {
      throw AniListUnavailable(e.message);
    }
  }

  /// The user's Watching list (and shows being rewatched), most recently
  /// updated first.
  ///
  /// Throws [AniListPrivateOrUnknown] for a private list or an unknown
  /// name, [AniListUnavailable] when AniList can't be reached or answers
  /// something else.
  Future<List<AniListEntry>> watching(String userName) async {
    final name = userName.trim();
    if (name.isEmpty) throw AniListPrivateOrUnknown(userName);
    final body = jsonEncode(
        {'query': watchingQuery, 'variables': {'userName': name}});
    for (var attempt = 1;; attempt++) {
      final res = await _post(body);
      if (res.status == 429) {
        if (attempt >= maxTries) {
          throw const AniListUnavailable('too many requests');
        }
        final w = res.retryAfter ?? const Duration(seconds: 60);
        await _wait(w > maxWait ? maxWait : w);
        continue;
      }
      return _parse(res, name);
    }
  }

  List<AniListEntry> _parse(AniListResponse res, String name) {
    Map<String, dynamic>? json;
    try {
      json = jsonDecode(res.body) as Map<String, dynamic>?;
    } on FormatException {
      json = null;
    }
    final errors = (json?['errors'] as List?) ?? const [];
    final messages = [
      for (final e in errors) '${(e as Map)['message'] ?? ''}'.toLowerCase()
    ];
    if (res.status == 404 ||
        messages.any((m) => m.contains('not found') || m.contains('private'))) {
      throw AniListPrivateOrUnknown(name);
    }
    final collection =
        (json?['data'] as Map?)?['MediaListCollection'] as Map?;
    if (res.status != 200 || collection == null) {
      throw AniListUnavailable(
          'AniList answered ${res.status}${messages.isEmpty ? '' : ': ${messages.first}'}');
    }
    final seen = <int>{};
    final out = <AniListEntry>[];
    for (final list in (collection['lists'] as List?) ?? const []) {
      for (final e in ((list as Map)['entries'] as List?) ?? const []) {
        final entry = AniListEntry.fromJson(e as Map<String, dynamic>);
        // A show in two custom lists comes twice: keep one.
        if (seen.add(entry.mediaId)) out.add(entry);
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }
}
