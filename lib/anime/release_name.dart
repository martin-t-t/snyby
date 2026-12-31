/// Reads release names like `[Group] Show Title - 06 (1080p) [ABCD1234].mkv`
/// (plan 0.7.1, Task 3; spec §5.2), in the spirit of anitomy, and matches
/// them to shows on your list.
library;

final _subtitleFile =
    RegExp(r'\.(?:ass|ssa|srt|vtt|sub|idx|sup)$', caseSensitive: false);

/// Below this no release holds an episode, however short.
const _smallestVideo = 3 << 20;

/// Whether a release called [title] is only subtitles: named as a
/// subtitle file, or too small ([size], when known) for a video.
bool isSubtitlesOnly(String title, int? size) =>
    _subtitleFile.hasMatch(title.trim()) ||
    (size != null && size < _smallestVideo);

/// What a release name tells.
class ReleaseName {
  const ReleaseName({
    required this.raw,
    required this.title,
    this.group,
    this.episode,
    this.episodeEnd,
    this.season,
    this.resolution,
    this.version,
    this.crc,
    this.batch = false,
  });

  final String raw;

  /// The show's title as written in the name.
  final String title;
  final String? group;

  /// First (or only) episode.
  final int? episode;

  /// Last episode of a range (a batch), else null.
  final int? episodeEnd;
  final int? season;

  /// Vertical resolution: 1080, 720…
  final int? resolution;

  /// `v2` releases replace a first one.
  final int? version;
  final String? crc;

  /// Several episodes in one release.
  final bool batch;

  /// Episode numbers it holds; empty when it says none.
  List<int> get episodes => episode == null
      ? const []
      : [for (var e = episode!; e <= (episodeEnd ?? episode!); e++) e];

  static const videoExtensions = {'mkv', 'mp4', 'webm', 'avi'};
  static const _strip = {...videoExtensions, 'torrent'};

  static final _brackets = RegExp(r'\[([^\]]*)\]|\(([^)]*)\)|【([^】]*)】');
  static final _resolution =
      RegExp(r'\b(?:\d{3,4}x(\d{3,4})|(\d{3,4})[pP])\b');
  static final _crc = RegExp(r'^[0-9A-Fa-f]{8}$');
  static final _batchWord =
      RegExp(r'\b(batch|complete|全話|全集)\b', caseSensitive: false);
  static final _range = RegExp(r'^\s*(\d{1,4})\s*[-~～]\s*(\d{1,4})\s*$');
  static final _sxe =
      RegExp(r'\bS(\d{1,2})\s?E(\d{1,4})(?:v(\d))?\b', caseSensitive: false);
  static final _dash = RegExp(
      r'\s[-–]\s+(?:E|EP|Ep)?(\d{1,4})(?:\s*[-~～]\s*(\d{1,4}))?(?:v(\d))?(?=\s|$)');
  static final _epWord = RegExp(
      r'\b(?:EP|E|Episode|Ep\.)\s?(\d{1,4})(?:v(\d))?\b',
      caseSensitive: false);
  static final _trailing =
      RegExp(r'\s(\d{1,4})(?:\s*[-~～]\s*(\d{1,4}))?(?:v(\d))?\s*$');
  static final _tech = RegExp(
      r'\b(?:x26[45]|h\.?26[45]|hevc|avc|aac(?:2\.0)?|flac|opus|ddp?5\.1|'
      r'10-?bit|8-?bit|bd(?:rip)?|blu-?ray|web(?:-?dl|-?rip)?|hdtv|'
      r'multi-?subs?|dual[- ]audio|eng(?:lish)?[- ]?subs?|uncensored)\b',
      caseSensitive: false);
  static final _seasonInTitle = RegExp(
      r'\b(?:S(\d{1,2})|Season\s*(\d{1,2})|(\d{1,2})(?:st|nd|rd|th)\s+Season)\b',
      caseSensitive: false);

  /// Reads [name]: a file name, a torrent's title or a feed item's title.
  static ReleaseName parse(String name) {
    var s = name.trim();
    // Only the last path segment.
    s = s.split(RegExp(r'[\\/]')).last;
    final dot = s.lastIndexOf('.');
    if (dot > 0 && _strip.contains(s.substring(dot + 1).toLowerCase())) {
      s = s.substring(0, dot);
    }

    String? group;
    final lead = RegExp(r'^\s*\[([^\]]+)\]\s*').firstMatch(s);
    if (lead != null) {
      group = lead.group(1)!.trim();
      s = s.substring(lead.end);
    }

    int? resolution, episode, episodeEnd, version, season;
    String? crc;
    var batch = false;

    // Tags in brackets: read, then taken out of the title.
    s = s.replaceAllMapped(_brackets, (m) {
      final t = (m.group(1) ?? m.group(2) ?? m.group(3) ?? '').trim();
      if (_crc.hasMatch(t)) {
        crc = t.toUpperCase();
      } else if (_range.firstMatch(t) case final r?) {
        episode ??= int.parse(r.group(1)!);
        episodeEnd ??= int.parse(r.group(2)!);
      }
      if (_resolution.firstMatch(t) case final r?) {
        resolution ??= int.parse(r.group(1) ?? r.group(2)!);
      }
      if (_batchWord.hasMatch(t)) batch = true;
      return ' ';
    });

    // Underscores, and dots when there are no spaces, separate words.
    s = s.replaceAll('_', ' ');
    if (!s.contains(' ') && s.contains('.')) s = s.replaceAll('.', ' ');

    if (_resolution.firstMatch(s) case final r?) {
      resolution ??= int.parse(r.group(1) ?? r.group(2)!);
      s = s.replaceRange(r.start, r.end, ' ');
    }
    if (_batchWord.hasMatch(s)) {
      batch = true;
      s = s.replaceAll(_batchWord, ' ');
    }
    s = s.replaceAll(_tech, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

    var title = s;
    void cut(Match m) => title = s.substring(0, m.start);

    if (_sxe.firstMatch(s) case final m?) {
      season = int.parse(m.group(1)!);
      episode = int.parse(m.group(2)!);
      episodeEnd = null;
      if (m.group(3) != null) version = int.parse(m.group(3)!);
      cut(m);
    } else if (_last(_dash, s) case final m?) {
      episode = int.parse(m.group(1)!);
      episodeEnd = m.group(2) != null ? int.parse(m.group(2)!) : null;
      if (m.group(3) != null) version = int.parse(m.group(3)!);
      cut(m);
    } else if (_last(_epWord, s) case final m?) {
      episode = int.parse(m.group(1)!);
      episodeEnd = null;
      if (m.group(2) != null) version = int.parse(m.group(2)!);
      cut(m);
    } else if (RegExp(r'^(\d{1,3})(?:v(\d))?$').firstMatch(s) case final m?) {
      // Only a number: "05.mkv" in a show's folder.
      episode = int.parse(m.group(1)!);
      if (m.group(2) != null) version = int.parse(m.group(2)!);
      title = '';
    } else if (_trailing.firstMatch(s) case final m?) {
      final n = int.parse(m.group(1)!);
      // A year is part of the title, not an episode.
      if (!(m.group(1)!.length == 4 && n >= 1900) && m.start > 0) {
        episode = n;
        episodeEnd = m.group(2) != null ? int.parse(m.group(2)!) : null;
        if (m.group(3) != null) version = int.parse(m.group(3)!);
        cut(m);
      }
    }

    title = title.replaceAll(RegExp(r'[\s\-–_.~]+$'), '').trim();
    if (season == null) {
      if (_seasonInTitle.firstMatch(title) case final m?) {
        season = int.parse(m.group(1) ?? m.group(2) ?? m.group(3)!);
      }
    }
    if (episodeEnd != null && episodeEnd! <= (episode ?? 0)) episodeEnd = null;
    if (episodeEnd != null) batch = true;

    return ReleaseName(
      raw: name,
      title: title,
      group: group,
      episode: episode,
      episodeEnd: episodeEnd,
      season: season,
      resolution: resolution,
      version: version,
      crc: crc,
      batch: batch,
    );
  }

  static RegExpMatch? _last(RegExp re, String s) {
    final all = re.allMatches(s).toList();
    return all.isEmpty ? null : all.last;
  }

  @override
  String toString() => 'ReleaseName($title, group: $group, ep: $episode'
      '${episodeEnd != null ? '-$episodeEnd' : ''}, s: $season, '
      '${resolution ?? '?'}p, batch: $batch)';
}

/// A show's titles, for matching: romaji, English, native and synonyms.
class ShowTitles {
  const ShowTitles(this.mediaId, this.titles);
  final int mediaId;
  final List<String> titles;
}

/// The comparison key of a title: lower case, letters and digits only,
/// with "Season 2", "2nd Season", "S2" and a trailing "2" all written `s2`,
/// and season 1 written as nothing.
String titleKey(String title, {int? season}) {
  var t = ' ${title.toLowerCase()} ';
  t = t
      .replaceAllMapped(RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)\s+season\b'),
          (m) => ' s${int.parse(m.group(1)!)} ')
      .replaceAllMapped(RegExp(r'\bseason\s*(\d{1,2})\b'),
          (m) => ' s${int.parse(m.group(1)!)} ')
      .replaceAllMapped(
          RegExp(r'\bs0*(\d{1,2})\b'), (m) => ' s${int.parse(m.group(1)!)} ')
      .replaceAllMapped(
          RegExp(r'\s(\d)\s*$'), (m) => ' s${m.group(1)} ');
  if (season != null && season > 1 && !RegExp(r'\ss\d{1,2}\s').hasMatch(t)) {
    t = '$t s$season ';
  }
  t = t.replaceAll(RegExp(r'\ss1\s'), ' ');
  return t.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
}

/// The show a release is of, or null when none, or more than one, fits.
int? matchShow(ReleaseName r, Iterable<ShowTitles> shows) {
  final key = titleKey(r.title, season: r.season);
  if (key.isEmpty) return null;
  final hits = <int>{};
  for (final s in shows) {
    for (final t in s.titles) {
      if (t.trim().isEmpty) continue;
      if (titleKey(t) == key) {
        hits.add(s.mediaId);
        break;
      }
    }
  }
  return hits.length == 1 ? hits.single : null;
}

/// Whether [path] names a video file SnyBy plays (by its extension).
bool isVideoPath(String path) {
  final name = path.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  return dot > 0 &&
      ReleaseName.videoExtensions
          .contains(name.substring(dot + 1).toLowerCase());
}
