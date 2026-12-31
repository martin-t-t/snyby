import 'package:drift/drift.dart';

import '../db/database.dart';

/// Playlists SnyBy fills by itself from the library and the play history.
/// Nothing of them is stored or synced: each device works them out from
/// what is (the songs and the plays), so they agree.
enum AutoPlaylist {
  mostPlayed('Most played this month', 'No song played this month yet.', 6),
  forgotten('Not heard in 6 months',
      'You have heard every song in the last 6 months.', 3),
  recent('Added recently', 'Your library is empty.', 10);

  const AutoPlaylist(this.title, this.empty, this.coverStyle);

  final String title;

  /// Shown when it has no song.
  final String empty;

  /// Index in `playlistCoverStyles`.
  final int coverStyle;

  static AutoPlaylist? byName(String? name) => values.asNameMap()[name];
}

class AutoPlaylists {
  AutoPlaylists(this.db, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _now;

  /// Songs in each, at most.
  static const size = 100;

  /// [list]'s songs, again when a song is played, added or removed (here
  /// or by a sync).
  Stream<List<Track>> watch(AutoPlaylist list) => switch (list) {
        AutoPlaylist.mostPlayed => _mostPlayed(),
        AutoPlaylist.forgotten => _forgotten(),
        AutoPlaylist.recent => _recent(),
      };

  Stream<List<Track>> _mostPlayed() {
    final now = _now().toLocal();
    return _tracks(
        'SELECT t.* FROM (SELECT track_id, COUNT(*) AS n, '
        'SUM(listened_ms) AS ms, MAX(played_at) AS last FROM plays '
        'WHERE deleted = 0 AND played_at >= ?1 GROUP BY track_id) p '
        'JOIN tracks t ON t.id = p.track_id AND t.deleted = 0 '
        'ORDER BY p.n DESC, p.ms DESC, p.last DESC, t.id LIMIT $size',
        [Variable.withInt(DateTime(now.year, now.month).millisecondsSinceEpoch)]);
  }

  Stream<List<Track>> _recent() => _tracks(
      'SELECT * FROM tracks WHERE deleted = 0 '
      'ORDER BY added_at DESC, id LIMIT $size',
      const []);

  /// The songs heard longest ago, then those never heard: these in another
  /// order each day, or it would be the same hundred until all are heard.
  Stream<List<Track>> _forgotten() {
    final now = _now().toLocal();
    final before =
        DateTime(now.year, now.month - 6, now.day).millisecondsSinceEpoch;
    final day = '${now.year}-${now.month}-${now.day}';
    // `last_played_at` also knows the plays from before the history (0.5).
    // It is read, not watched: it is always written with a play, and its
    // table changes every few seconds while a song plays.
    return db
        .customSelect(
            'SELECT t.id AS id, '
            'MAX(COALESCE(p.last, 0), COALESCE(s.last_played_at, 0)) AS last '
            'FROM tracks t '
            'LEFT JOIN (SELECT track_id, MAX(played_at) AS last FROM plays '
            'WHERE deleted = 0 GROUP BY track_id) p ON p.track_id = t.id '
            'LEFT JOIN track_stats s ON s.id = t.id AND s.deleted = 0 '
            'WHERE t.deleted = 0',
            readsFrom: {db.plays, db.tracks})
        .watch()
        .asyncMap((rows) async {
      final heard = <(int, String)>[];
      final never = <(int, String)>[];
      for (final r in rows) {
        final id = r.read<String>('id');
        final last = r.read<int>('last');
        if (last == 0) {
          never.add((_hash('$day$id'), id));
        } else if (last < before) {
          heard.add((last, id));
        }
      }
      int order((int, String) a, (int, String) b) {
        final c = a.$1.compareTo(b.$1);
        return c != 0 ? c : a.$2.compareTo(b.$2);
      }

      final ids = [
        for (final e in (heard..sort(order)).followedBy(never..sort(order)))
          e.$2,
      ].take(size).toList();
      final found = {
        for (final t in await (db.select(db.tracks)
              ..where((t) => t.id.isIn(ids)))
            .get())
          t.id: t,
      };
      return [for (final id in ids) ?found[id]];
    });
  }

  Stream<List<Track>> _tracks(String sql, List<Variable> variables) => db
      .customSelect(sql,
          variables: variables, readsFrom: {db.plays, db.tracks})
      .watch()
      .asyncMap((rows) => Future.wait(rows.map(db.tracks.mapFromRow)));

  /// The same on every device (`hashCode` need not be).
  static int _hash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h;
  }
}
