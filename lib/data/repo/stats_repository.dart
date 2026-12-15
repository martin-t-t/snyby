import 'dart:async';

import 'package:drift/drift.dart';

import '../db/database.dart';

/// The periods of the Stats page (M4, decision D9).
enum StatsPeriod { week, month, year, all }

class SongStat {
  const SongStat(this.track, this.plays, this.listenedMs);
  final Track track;
  final int plays;
  final int listenedMs;
}

class ArtistStat {
  const ArtistStat(this.name, this.plays, this.listenedMs, {this.page});
  final String name;
  final int plays;
  final int listenedMs;

  /// The library's artist page with these songs (its `artist` key), null
  /// when there is none: the library groups by the artist field, the stats
  /// by album artist ("Various Artists", "Daft Punk" for "Daft Punk,
  /// Pharrell Williams" only).
  final String? page;
}

class AlbumStat {
  const AlbumStat(
      {required this.album,
      required this.albumArtist,
      required this.artist,
      required this.plays,
      required this.listenedMs});

  /// With [albumArtist], the key of the album page.
  final String album;
  final String albumArtist;

  /// Shown under the title: the album artist, else the first track artist.
  final String artist;
  final int plays;
  final int listenedMs;
}

class RecentPlay {
  const RecentPlay(this.track, this.playedAt, this.deviceId, this.deviceName);
  final Track track;
  final int playedAt;
  final String deviceId;

  /// The paired device's name, null when unknown (or this device).
  final String? deviceName;
}

class StatsSummary {
  const StatsSummary({
    required this.period,
    required this.since,
    required this.plays,
    required this.listenedMs,
    required this.songs,
    required this.artists,
    required this.topSongs,
    required this.topArtists,
    required this.topAlbums,
    required this.recent,
  });

  final StatsPeriod period;

  /// Start of the period, null for all time.
  final DateTime? since;
  final int plays;
  final int listenedMs;

  /// Distinct songs and artists played in the period.
  final int songs;
  final int artists;
  final List<SongStat> topSongs;
  final List<ArtistStat> topArtists;
  final List<AlbumStat> topAlbums;

  /// The last plays, newest first, whatever the period.
  final List<RecentPlay> recent;

  bool get isEmpty => plays == 0 && recent.isEmpty;
}

/// Listening stats from the play history (`plays`) and, for all time, the
/// play counts kept since M1 (`track_play_counts`). Deleted tracks are left
/// out.
class StatsRepository {
  StatsRepository(this.db, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _now;

  static const topCount = 10;

  /// As many recent plays as the page shows (10 on a phone).
  static const recentCount = 10;

  /// Local midnight starting [period]: weeks start on Monday.
  static DateTime? periodStart(StatsPeriod period, DateTime now) {
    final local = now.toLocal();
    return switch (period) {
      StatsPeriod.week =>
        DateTime(local.year, local.month, local.day - (local.weekday - 1)),
      StatsPeriod.month => DateTime(local.year, local.month),
      StatsPeriod.year => DateTime(local.year),
      StatsPeriod.all => null,
    };
  }

  /// A track's artist for stats: the album artist, else the first of its
  /// artists ("Daft Punk, Pharrell Williams" → "Daft Punk").
  static String artistOf(Track t) {
    if (t.albumArtist.trim().isNotEmpty) return t.albumArtist.trim();
    return t.artist
        .split(RegExp(r',|;|\s&\s|\s(?:feat\.?|ft\.?|featuring)\s',
            caseSensitive: false))
        .first
        .trim();
  }

  Future<StatsSummary> summary(StatsPeriod period) async {
    final since = periodStart(period, _now());
    final songs = await _songs(since);
    songs.sort(_byPlays((s) => s.plays, (s) => s.listenedMs,
        (s) => s.track.title.toLowerCase()));

    final artists = <String, (int, int)>{};
    final albums = <(String, String), (int, int, String)>{};
    var plays = 0, listened = 0;
    for (final s in songs) {
      plays += s.plays;
      listened += s.listenedMs;
      final a = artistOf(s.track);
      if (a.isNotEmpty) {
        final (n, ms) = artists[a] ?? (0, 0);
        artists[a] = (n + s.plays, ms + s.listenedMs);
      }
      final t = s.track;
      if (t.album.trim().isNotEmpty) {
        final key = (t.album, t.albumArtist);
        final (n, ms, shown) = albums[key] ?? (0, 0, a);
        albums[key] = (n + s.plays, ms + s.listenedMs, shown);
      }
    }
    final topArtists = [
      for (final MapEntry(key: name, value: (n, ms)) in artists.entries)
        ArtistStat(name, n, ms),
    ]..sort(_byPlays((a) => a.plays, (a) => a.listenedMs,
        (a) => a.name.toLowerCase()));
    final topAlbums = [
      for (final MapEntry(key: (album, albumArtist), value: (n, ms, shown))
          in albums.entries)
        AlbumStat(
            album: album,
            albumArtist: albumArtist,
            artist: albumArtist.isNotEmpty ? albumArtist : shown,
            plays: n,
            listenedMs: ms),
    ]..sort(_byPlays((a) => a.plays, (a) => a.listenedMs,
        (a) => a.album.toLowerCase()));

    return StatsSummary(
      period: period,
      since: since,
      plays: plays,
      listenedMs: listened,
      songs: songs.length,
      artists: artists.length,
      topSongs: songs.take(topCount).toList(),
      topArtists: await _withPages(topArtists.take(topCount).toList()),
      topAlbums: topAlbums.take(topCount).toList(),
      recent: await _recent(),
    );
  }

  /// [summary], again when plays, tracks or devices change: a burst of
  /// writes (an import, a sync) gives one new summary, [debounce] after the
  /// last one, and a summary overtaken by newer writes is dropped.
  Stream<StatsSummary> watch(StatsPeriod period,
      {Duration debounce = const Duration(milliseconds: 500)}) {
    late final StreamController<StatsSummary> out;
    StreamSubscription<Set<TableUpdate>>? changes;
    Timer? timer;
    var run = 0;

    Future<void> compute() async {
      final mine = ++run;
      try {
        final s = await summary(period);
        if (mine == run && !out.isClosed) out.add(s);
      } on Object catch (e, st) {
        if (mine == run && !out.isClosed) out.addError(e, st);
      }
    }

    out = StreamController<StatsSummary>(
      onListen: () {
        unawaited(compute());
        changes = db
            .tableUpdates(TableUpdateQuery.onAllTables(
                [db.plays, db.tracks, db.trackPlayCounts, db.trustedDevices]))
            .listen((_) {
          timer?.cancel();
          timer = Timer(debounce, () => unawaited(compute()));
        });
      },
      onCancel: () async {
        timer?.cancel();
        run++;
        await changes?.cancel();
      },
    );
    return out.stream;
  }

  static final _various = RegExp(r'^various( artists)?$', caseSensitive: false);

  /// [artists] with their library page, when the library has one.
  Future<List<ArtistStat>> _withPages(List<ArtistStat> artists) async {
    final names = [
      for (final a in artists)
        if (!_various.hasMatch(a.name)) a.name,
    ];
    if (names.isEmpty) return artists;
    final rows = await db.customSelect(
        'SELECT DISTINCT artist FROM tracks WHERE deleted = 0 AND artist IN '
        '(${List.filled(names.length, '?').join(', ')})',
        variables: [for (final n in names) Variable.withString(n)],
        readsFrom: {db.tracks}).get();
    final pages = {for (final r in rows) r.read<String>('artist')};
    return [
      for (final a in artists)
        ArtistStat(a.name, a.plays, a.listenedMs,
            page: pages.contains(a.name) ? a.name : null),
    ];
  }

  static int Function(T, T) _byPlays<T>(int Function(T) plays,
          int Function(T) listened, String Function(T) name) =>
      (a, b) {
        final p = plays(b).compareTo(plays(a));
        if (p != 0) return p;
        final l = listened(b).compareTo(listened(a));
        if (l != 0) return l;
        return name(a).compareTo(name(b));
      };

  /// Plays and listening time per live track. All time counts every play
  /// since M1 (the play counts, which the history only adds to since M4).
  Future<List<SongStat>> _songs(DateTime? since) async {
    final String sql;
    final List<Variable> vars;
    if (since == null) {
      sql = 'SELECT t.*, a.n AS stat_n, a.ms AS stat_ms FROM ('
          'SELECT c.track_id, SUM(c.play_count) AS n, '
          'COALESCE((SELECT SUM(p.listened_ms) FROM plays p '
          'WHERE p.track_id = c.track_id AND p.deleted = 0), 0) AS ms '
          'FROM track_play_counts c GROUP BY c.track_id) a '
          'JOIN tracks t ON t.id = a.track_id AND t.deleted = 0 '
          'WHERE a.n > 0';
      vars = const [];
    } else {
      sql = 'SELECT t.*, a.n AS stat_n, a.ms AS stat_ms FROM ('
          'SELECT p.track_id, COUNT(*) AS n, SUM(p.listened_ms) AS ms '
          'FROM plays p WHERE p.deleted = 0 AND p.played_at >= ? '
          'GROUP BY p.track_id) a '
          'JOIN tracks t ON t.id = a.track_id AND t.deleted = 0';
      vars = [Variable.withInt(since.millisecondsSinceEpoch)];
    }
    final rows = await db.customSelect(sql,
        variables: vars,
        readsFrom: {db.plays, db.tracks, db.trackPlayCounts}).get();
    return [
      for (final r in rows)
        SongStat(await db.tracks.mapFromRow(r), r.read<int>('stat_n'),
            r.read<int>('stat_ms')),
    ];
  }

  Future<List<RecentPlay>> _recent() => history(limit: recentCount);

  /// The newest [limit] plays, from every device, newest first: the play
  /// history (0.8.14). Plays of deleted songs are left out.
  Future<List<RecentPlay>> history({int limit = 200}) async =>
      _toRecent(await _historyQuery(limit).get());

  /// [history], again each time a song is played (here or synced).
  Stream<List<RecentPlay>> watchHistory({int limit = 200}) =>
      _historyQuery(limit).watch().asyncMap(_toRecent);

  Selectable<QueryRow> _historyQuery(int limit) => db.customSelect(
      'SELECT t.*, p.played_at AS stat_at, p.device_id AS stat_dev '
      'FROM plays p JOIN tracks t ON t.id = p.track_id AND t.deleted = 0 '
      'WHERE p.deleted = 0 ORDER BY p.played_at DESC, p.id LIMIT ?',
      variables: [Variable.withInt(limit)],
      readsFrom: {db.plays, db.tracks});

  Future<List<RecentPlay>> _toRecent(List<QueryRow> rows) async {
    final names = {
      for (final d in await db.select(db.trustedDevices).get())
        d.deviceId: d.name,
    };
    return [
      for (final r in rows)
        RecentPlay(await db.tracks.mapFromRow(r), r.read<int>('stat_at'),
            r.read<String>('stat_dev'), names[r.read<String>('stat_dev')]),
    ];
  }
}
