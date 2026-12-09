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
    const unexpected =
        MusicBrainzException('MusicBrainz sent an unexpected answer');
    final Object? json;
    try {
      json = jsonDecode(await _get(uri));
    } on FetchException {
      throw const MusicBrainzException('MusicBrainz is not reachable');
    } on FormatException {
      throw unexpected;
    }
    if (json is! Map<String, dynamic>) throw unexpected;
    final recordings = json['recordings'];
    if (recordings != null && recordings is! List<dynamic>) throw unexpected;
    // A malformed recording is skipped, not the whole answer.
    final matches = [
      for (final r in _maps(recordings))
        if (_match(r, durationMs) case final m?) m,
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

  // Readers that never throw on a value of the wrong type.
  static List<Map<String, dynamic>> _maps(Object? v) =>
      v is List<dynamic> ? v.whereType<Map<String, dynamic>>().toList() : const [];
  static String _str(Object? v) => v is String ? v.trim() : '';
  static String? _strN(Object? v) => v is String ? v : null;
  static int? _int(Object? v) => v is num ? v.toInt() : null;

  static String _credit(Object? credit) => [
        for (final c in _maps(credit))
          '${_strN(c['name']) ?? ''}${_strN(c['joinphrase']) ?? ''}',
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

  /// The match for recording [r], or null when it has no id.
  static MbMatch? _match(Map<String, dynamic> r, int? durationMs) {
    final id = _strN(r['id']);
    if (id == null || id.isEmpty) return null;
    final release = _bestRelease(_maps(r['releases']));
    final length = _int(r['length']);
    int? trackNo, discNo;
    final media = _maps(release?['media']);
    if (media.isNotEmpty) {
      discNo = _int(media.first['position']);
      final tracks = _maps(media.first['track']);
      if (tracks.isNotEmpty) {
        trackNo = _int(tracks.first['position']) ??
            int.tryParse('${tracks.first['number']}');
      }
    }
    final date = _strN(release?['date']) ?? _strN(r['first-release-date']);
    return MbMatch(
      recordingId: id,
      title: _str(r['title']),
      artist: _credit(r['artist-credit']),
      album: _str(release?['title']),
      albumArtist: _credit(release?['artist-credit']),
      releaseId: _strN(release?['id']),
      trackNo: trackNo,
      discNo: discNo,
      year: date == null || date.length < 4 ? null : int.tryParse(date.substring(0, 4)),
      lengthMs: length,
      score: score(_int(r['score']) ?? 0, length, durationMs),
    );
  }

  /// An official album first, then the earliest.
  static Map<String, dynamic>? _bestRelease(List<Map<String, dynamic>> rs) {
    if (rs.isEmpty) return null;
    int rank(Map<String, dynamic> r) {
      final g = r['release-group'];
      final group = g is Map<String, dynamic> ? g : null;
      final album = group?['primary-type'] == 'Album';
      final types = group?['secondary-types'];
      final secondary = types is List<dynamic> && types.isNotEmpty;
      final official = (_strN(r['status']) ?? 'Official') == 'Official';
      return (album && !secondary ? 0 : 2) + (official ? 0 : 1);
    }

    String date(Map<String, dynamic> r) {
      final d = _strN(r['date']) ?? '';
      return d.isEmpty ? '9999' : d;
    }

    final sorted = [...rs]..sort((a, b) {
        final c = rank(a).compareTo(rank(b));
        return c != 0 ? c : date(a).compareTo(date(b));
      });
    return sorted.first;
  }
}
