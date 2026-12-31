import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/repo/episode_repository.dart';
import '../video/video_files.dart';
import 'release_name.dart';

/// The notice shown the first time you add a feed or a link, and at the
/// foot of Anime › Downloads (plan 0.7.1, E6).
const animeDownloadNotice = 'SnyBy downloads only from sources you add. '
    'Downloading copyrighted episodes without permission may be illegal '
    'where you live; you are responsible for what you download.';

/// Device pref: the notice was read here.
const animeNoticeKey = 'anime_notice_seen';

/// What a pasted link is, and what SnyBy guesses it holds.
class LinkGuess {
  const LinkGuess({
    required this.kind,
    required this.link,
    required this.name,
    required this.release,
    this.mediaId,
    this.episodes = const [],
  });

  final RequestKind kind;
  final String link;

  /// The name read from it (a magnet's `dn`, a URL's or file's name).
  final String name;
  final ReleaseName release;
  final int? mediaId;
  final List<int> episodes;
}

/// Why a link can't be used.
class LinkProblem implements Exception {
  const LinkProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads a pasted magnet, `.torrent` (URL or file) or direct video link
/// (plan 0.7.1, Task 7) and guesses the show and episodes from its name.
LinkGuess readLink(String input, Iterable<ShowTitles> shows,
    {bool Function(String path)? fileExists}) {
  final s = input.trim();
  final exists = fileExists ?? (String f) => File(f).existsSync();
  if (s.isEmpty) throw const LinkProblem('Paste a link first.');

  final RequestKind kind;
  String name;
  if (s.toLowerCase().startsWith('magnet:?')) {
    final q = _magnetParams(s);
    final xt = q['xt'] ?? const [];
    if (!xt.any((x) => x.toLowerCase().startsWith('urn:btih:'))) {
      throw const LinkProblem('This magnet link has no torrent hash.');
    }
    kind = RequestKind.magnet;
    name = (q['dn'] ?? const []).firstOrNull ?? '';
  } else if (s.startsWith(RegExp('https?://', caseSensitive: false))) {
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) {
      throw const LinkProblem('This isn’t a link SnyBy can read.');
    }
    // pathSegments are already decoded once; decoding again would throw
    // on a name with a stray `%` (`100%.mkv`). A malformed one keeps its
    // raw form.
    try {
      name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    } on ArgumentError {
      name = uri.path.split('/').last;
    } on FormatException {
      name = uri.path.split('/').last;
    }
    final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
    kind = videoExtensions.contains(ext)
        ? RequestKind.direct
        : RequestKind.torrent;
  } else if (s.toLowerCase().endsWith('.torrent') && exists(s)) {
    kind = RequestKind.torrent;
    name = p.basename(s);
  } else {
    throw const LinkProblem(
        'Paste a magnet link, a .torrent link or file, or a link to a video.');
  }

  final release = ReleaseName.parse(name);
  return LinkGuess(
    kind: kind,
    link: s,
    name: name,
    release: release,
    mediaId: release.title.isEmpty ? null : matchShow(release, shows),
    episodes: release.episodes,
  );
}

/// A magnet's parameters; `dn` may use `+` for spaces.
Map<String, List<String>> _magnetParams(String magnet) {
  final out = <String, List<String>>{};
  final q = magnet.substring(magnet.indexOf('?') + 1);
  for (final part in q.split('&')) {
    if (part.isEmpty) continue;
    final i = part.indexOf('=');
    final k = (i < 0 ? part : part.substring(0, i)).toLowerCase();
    var v = i < 0 ? '' : part.substring(i + 1).replaceAll('+', ' ');
    try {
      v = Uri.decodeComponent(v);
    } on ArgumentError {
      // Kept as written.
    }
    (out[k] ??= []).add(v);
  }
  return out;
}

/// Reads "6", "6-8" or "6, 8, 10" as episode numbers; null when it isn't.
List<int>? parseEpisodes(String s) {
  final out = <int>{};
  for (final part in s.split(RegExp(r'[,\s]+'))) {
    if (part.isEmpty) continue;
    final r = RegExp(r'^(\d{1,4})(?:-(\d{1,4}))?$').firstMatch(part);
    if (r == null) return null;
    final a = int.parse(r.group(1)!);
    final b = r.group(2) == null ? a : int.parse(r.group(2)!);
    if (a < 1 || b < a || b - a > 500) return null;
    for (var e = a; e <= b; e++) {
      out.add(e);
    }
  }
  return out.isEmpty ? null : (out.toList()..sort());
}
