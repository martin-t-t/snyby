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
  const ArtistStat(this.name, this.plays, this.listenedMs);
  final String name;
  final int plays;
  final int listenedMs;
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
  static const recentCount = 100;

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
      topArtists: topArtists.take(topCount).toList(),
      topAlbums: topAlbums.take(topCount).toList(),
      recent: await _recent(),
    );
  }

  /// [summary], again whenever plays, tracks or devices change.
  Stream<StatsSummary> watch(StatsPeriod period) async* {
    yield await summary(period);
    await for (final _ in db.tableUpdates(TableUpdateQuery.onAllTables(
        [db.plays, db.tracks, db.trackPlayCounts, db.trustedDevices]))) {
      yield await summary(period);
    }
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

  Future<List<RecentPlay>> _recent() async {
    final names = {
      for (final d in await db.select(db.trustedDevices).get())
        d.deviceId: d.name,
    };
    final rows = await db.customSelect(
        'SELECT t.*, p.played_at AS stat_at, p.device_id AS stat_dev '
        'FROM plays p JOIN tracks t ON t.id = p.track_id AND t.deleted = 0 '
        'WHERE p.deleted = 0 ORDER BY p.played_at DESC LIMIT $recentCount',
        readsFrom: {db.plays, db.tracks}).get();
    return [
      for (final r in rows)
        RecentPlay(await db.tracks.mapFromRow(r), r.read<int>('stat_at'),
            r.read<String>('stat_dev'), names[r.read<String>('stat_dev')]),
    ];
  }
}
