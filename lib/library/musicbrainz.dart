import 'dart:convert';

import '../core/version.dart';
import '../download/fetcher.dart';

/// The User-Agent MusicBrainz asks for: app, version and a contact URL. No
/// personal data (D8).
const musicBrainzUserAgent =
    'SnyBy/$appVersion ( https://github.com/martin-t-t/snyby )';

class MusicBrainzException implements Exception {
  const MusicBrainzException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One recording MusicBrainz proposes, with the release it is best known
/// from.
class MbMatch {
  const MbMatch({
    required this.recordingId,
    required this.title,
    required this.artist,
    required this.score,
    this.album = '',
    this.albumArtist = '',
    this.releaseId,
    this.trackNo,
    this.discNo,
    this.year,
    this.lengthMs,
  });

  final String recordingId;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final String? releaseId;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final int? lengthMs;

  /// 0–100: how well it fits the song (length weighs most).
  final int score;

  /// The Cover Art Archive front cover, 500 px.
  Uri? get coverUrl => releaseId == null
      ? null
      : Uri.https('coverartarchive.org', '/release/$releaseId/front-500');
}

/// MusicBrainz recording search (D8). At most one request per second, as
/// MusicBrainz asks.
class MusicBrainz {
  MusicBrainz(this.fetcher,
      {Uri? base,
      this.minGap = const Duration(seconds: 1),
      DateTime Function()? now,
      Future<void> Function(Duration)? sleep})
      : base = base ?? Uri.https('musicbrainz.org'),
        _now = now ?? DateTime.now,
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  final Fetcher fetcher;
  final Uri base;
  final Duration minGap;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;

  DateTime? _last;
  Future<void> _queue = Future.value();

  static const maxMatches = 5;

  /// Recordings for [title] by [artist], best first (at most 5).
  Future<List<MbMatch>> search(
      {required String title, String artist = '', int? durationMs}) async {
    final q = StringBuffer('recording:"${_esc(title)}"');
    if (artist.trim().isNotEmpty) q.write(' AND artist:"${_esc(artist)}"');
    final uri = base.replace(path: '/ws/2/recording', queryParameters: {
      'query': q.toString(),
      'fmt': 'json',
      'limit': '15',
    });
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(await _get(uri)) as Map<String, dynamic>;
    } on FetchException {
      throw const MusicBrainzException('MusicBrainz is not reachable');
    } on FormatException {
      throw const MusicBrainzException('MusicBrainz sent an unexpected answer');
    }
    final recordings = (json['recordings'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final matches = [
      for (final r in recordings) _match(r, durationMs),
    ]..sort((a, b) => b.score.compareTo(a.score));
    final seen = <String>{};
    return [
      for (final m in matches)
        if (seen.add('${m.title}|${m.artist}|${m.album}'.toLowerCase())) m,
    ].take(maxMatches).toList();
  }

  /// One request at a time, [minGap] apart.
  Future<String> _get(Uri uri) {
    final done = _queue.then((_) async {
      final last = _last;
      if (last != null) {
        final wait = minGap - _now().difference(last);
        if (wait > Duration.zero) await _sleep(wait);
      }
      _last = _now();
      return fetcher.getText(uri);
    });
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  static String _esc(String s) =>
      s.trim().replaceAllMapped(RegExp(r'[\\"]'), (m) => '\\${m[0]}');

  static String _credit(List<dynamic>? credit) => [
        for (final c in (credit ?? const []).cast<Map<String, dynamic>>())
          '${c['name'] ?? ''}${c['joinphrase'] ?? ''}',
      ].join().trim();

  /// Scores a recording: MusicBrainz's own text score (0–100) counts 40%,
  /// the length 60% (full within 3 s, nothing past 30 s; half when either
  /// length is unknown).
  static int score(int mbScore, int? lengthMs, int? durationMs) {
    double fit;
    if (lengthMs == null || durationMs == null || durationMs <= 0) {
      fit = 0.5;
    } else {
      final d = (lengthMs - durationMs).abs();
      fit = d <= 3000 ? 1 : d >= 30000 ? 0 : 1 - (d - 3000) / 27000;
    }
    return (0.4 * mbScore.clamp(0, 100) + 60 * fit).round();
  }

  static MbMatch _match(Map<String, dynamic> r, int? durationMs) {
    final releases = (r['releases'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final release = _bestRelease(releases);
    final length = r['length'] as int?;
    int? trackNo, discNo;
    final media = (release?['media'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    if (media.isNotEmpty) {
      discNo = media.first['position'] as int?;
      final tracks = (media.first['track'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>();
      if (tracks.isNotEmpty) {
        trackNo = tracks.first['position'] as int? ??
            int.tryParse('${tracks.first['number']}');
      }
    }
    final date = release?['date'] as String? ?? r['first-release-date'] as String?;
    return MbMatch(
      recordingId: r['id'] as String,
      title: (r['title'] as String? ?? '').trim(),
      artist: _credit(r['artist-credit'] as List<dynamic>?),
      album: (release?['title'] as String? ?? '').trim(),
      albumArtist: _credit(release?['artist-credit'] as List<dynamic>?),
      releaseId: release?['id'] as String?,
      trackNo: trackNo,
      discNo: discNo,
      year: date == null || date.length < 4 ? null : int.tryParse(date.substring(0, 4)),
      lengthMs: length,
      score: score((r['score'] as num?)?.toInt() ?? 0, length, durationMs),
    );
  }

  /// An official album first, then the earliest.
  static Map<String, dynamic>? _bestRelease(List<Map<String, dynamic>> rs) {
    if (rs.isEmpty) return null;
    int rank(Map<String, dynamic> r) {
      final group = r['release-group'] as Map<String, dynamic>?;
      final album = group?['primary-type'] == 'Album';
      final secondary =
          (group?['secondary-types'] as List<dynamic>? ?? const []).isNotEmpty;
      final official = (r['status'] as String? ?? 'Official') == 'Official';
      return (album && !secondary ? 0 : 2) + (official ? 0 : 1);
    }

    final sorted = [...rs]..sort((a, b) {
        final c = rank(a).compareTo(rank(b));
        if (c != 0) return c;
        final da = a['date'] as String? ?? '9999';
        final db = b['date'] as String? ?? '9999';
        return (da.isEmpty ? '9999' : da).compareTo(db.isEmpty ? '9999' : db);
      });
    return sorted.first;
  }
}
