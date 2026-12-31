/// What the TV & Movies part knows of series and movies, wherever it comes
/// from. Only [TvCatalog] talks to the outside: another source can replace
/// Cinemeta, as titles are known by their IMDb id.
library;

enum TvKind { series, movie }

/// Where a title is for you. [none]: not on your list.
enum TvStatus { none, toWatch, watching, watched }

/// The catalog couldn't be reached or answered something unexpected. What
/// is saved stays.
class TvCatalogUnavailable implements Exception {
  const TvCatalogUnavailable(this.reason);
  final String reason;

  @override
  String toString() => 'TvCatalogUnavailable: $reason';
}

/// A search result: enough for a row in the results.
class TvFound {
  const TvFound({
    required this.id,
    required this.kind,
    required this.name,
    this.year,
    this.posterUrl,
    this.backgroundUrl,
  });

  final String id;
  final TvKind kind;
  final String name;
  final int? year;
  final String? posterUrl;
  final String? backgroundUrl;
}

/// Everything the catalog says of a title.
class TvTitleInfo {
  const TvTitleInfo({
    required this.id,
    required this.kind,
    required this.name,
    this.year,
    this.posterUrl,
    this.backgroundUrl,
    this.summary = '',
    this.genres = const [],
    this.runtime,
    this.airing,
    this.country,
    this.releasedAt,
    this.episodes = const [],
  });

  /// What a search result says, until the rest can be read.
  TvTitleInfo.fromFound(TvFound f)
      : this(
            id: f.id,
            kind: f.kind,
            name: f.name,
            year: f.year,
            posterUrl: f.posterUrl,
            backgroundUrl: f.backgroundUrl);

  final String id;
  final TvKind kind;
  final String name;
  final int? year;
  final String? posterUrl;
  final String? backgroundUrl;
  final String summary;
  final List<String> genres;

  /// Minutes.
  final int? runtime;

  /// A series': Continuing, Ended…
  final String? airing;
  final String? country;
  final DateTime? releasedAt;

  /// In order: season 1 first, specials (season 0) last.
  final List<TvEpisodeInfo> episodes;
}

class TvEpisodeInfo {
  const TvEpisodeInfo({
    required this.season,
    required this.number,
    this.name = '',
    this.airsAt,
    this.pictureUrl,
  });

  final int season;
  final int number;
  final String name;
  final DateTime? airsAt;
  final String? pictureUrl;
}

abstract interface class TvCatalog {
  /// Series and movies called something like [words], best first. Throws
  /// [TvCatalogUnavailable].
  Future<List<TvFound>> search(String words);

  /// The title [id], or null when the catalog has none. Throws
  /// [TvCatalogUnavailable].
  Future<TvTitleInfo?> title(TvKind kind, String id);
}

/// Hosts a poster or an episode's picture may come from.
const kTvPictureHosts = {'images.metahub.space', 'episodes.metahub.space'};

/// Whether [url] is an https link to one of [kTvPictureHosts], with no user
/// info and the default port.
bool isTvPictureUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      (!uri.hasPort || uri.port == 443) &&
      kTvPictureHosts.contains(uri.host.toLowerCase());
}
