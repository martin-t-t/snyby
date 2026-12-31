import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/ids.dart';
import '../../tv/catalog.dart';
import '../db/database.dart';
import 'library_repository.dart';

/// The titles of the TV & Movies part, their episodes and your list. SnyBy
/// is the list's only record; all of it is synced through the change log.
class TvRepository {
  TvRepository(this.repo, {int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LibraryRepository repo;
  final int Function() _now;
  AppDatabase get db => repo.db;

  static const _titles = 'tv_titles';
  static const _episodes = 'tv_episodes';

  String _stamp() => repo.clock.send().toString();

  static String episodeId(String titleId, int season, int number) =>
      '$titleId|$season|$number';

  // ------------------------------------------------------------ reading

  /// Your list, the last changed first.
  Stream<List<TvTitle>> watchList() => (db.select(db.tvTitles)
        ..where((t) =>
            t.deleted.equals(false) &
            t.myStatus.equals(TvStatus.none.name).not())
        ..orderBy([
          (t) => OrderingTerm.desc(t.changedAt),
          (t) => OrderingTerm.asc(t.name),
        ]))
      .watch();

  Future<List<TvTitle>> list() => watchList().first;

  /// Every title SnyBy knows, on your list or not.
  Stream<List<TvTitle>> watchAllTitles() =>
      (db.select(db.tvTitles)..where((t) => t.deleted.equals(false))).watch();

  SimpleSelectStatement<$TvTitlesTable, TvTitle> _live(String id) =>
      db.select(db.tvTitles)
        ..where((t) => t.id.equals(id) & t.deleted.equals(false));

  Future<TvTitle?> title(String id) => _live(id).getSingleOrNull();
  Stream<TvTitle?> watchTitle(String id) => _live(id).watchSingleOrNull();

  SimpleSelectStatement<$TvEpisodesTable, TvEpisode> _episodesOf(String id) =>
      db.select(db.tvEpisodes)
        ..where((e) => e.titleId.equals(id) & e.deleted.equals(false))
        // Specials (season 0) last.
        ..orderBy([
          (e) => OrderingTerm.asc(e.season.equals(0)),
          (e) => OrderingTerm.asc(e.season),
          (e) => OrderingTerm.asc(e.number),
        ]);

  Future<List<TvEpisode>> episodes(String titleId) =>
      _episodesOf(titleId).get();
  Stream<List<TvEpisode>> watchEpisodes(String titleId) =>
      _episodesOf(titleId).watch();

  // ------------------------------------------------------------ saving

  /// Saves what the catalog says of a title. Your status stays; only what
  /// changed is written, and synced.
  Future<void> keep(TvTitleInfo info) => db.transaction(() async {
        await _keep(info);
      });

  Future<void> _keep(TvTitleInfo i) async {
    final before = await (db.select(db.tvTitles)
          ..where((t) => t.id.equals(i.id)))
        .getSingleOrNull();
    final now = TvTitle(
      id: i.id,
      hlc: before?.hlc ?? '',
      deleted: false,
      kind: i.kind.name,
      infoHlc: before?.infoHlc,
      name: i.name,
      year: i.year,
      posterUrl: i.posterUrl,
      backgroundUrl: i.backgroundUrl,
      summary: i.summary,
      genres: jsonEncode(i.genres),
      runtime: i.runtime,
      airing: i.airing,
      country: i.country,
      releasedAt: i.releasedAt?.millisecondsSinceEpoch,
      statusHlc: before?.statusHlc,
      myStatus: before?.myStatus ?? TvStatus.none.name,
      addedAt: before?.addedAt,
      changedAt: before?.changedAt,
    );
    if (before != now) {
      final h = _stamp();
      final core = before == null ||
          before.deleted != now.deleted ||
          before.kind != now.kind;
      await _writeTitle(now.copyWith(
          hlc: core ? h : before.hlc, infoHlc: Value(h)));
    }
    if (i.kind == TvKind.series) {
      await _keepEpisodes(i.id, i.episodes, typed: now.byHand);
    }
  }

  /// Episodes gone from the catalog go here too, unless it now has none at
  /// all: an answer without them is no reason to lose them. [typed] ones
  /// are as you typed them.
  Future<void> _keepEpisodes(String titleId, List<TvEpisodeInfo> list,
      {required bool typed}) async {
    if (list.isEmpty && !typed) return;
    final old = {
      for (final e in await (db.select(db.tvEpisodes)
            ..where((e) => e.titleId.equals(titleId)))
          .get())
        e.id: e,
    };
    final ids = <String>{};
    for (final e in list) {
      final id = episodeId(titleId, e.season, e.number);
      ids.add(id);
      final before = old[id];
      final now = TvEpisode(
        id: id,
        hlc: before?.hlc ?? '',
        deleted: false,
        titleId: titleId,
        season: e.season,
        number: e.number,
        name: e.name,
        airsAt: e.airsAt?.millisecondsSinceEpoch,
        pictureUrl: e.pictureUrl,
      );
      if (before != now) await _writeEpisode(now);
    }
    for (final e in old.values) {
      if (!e.deleted && !ids.contains(e.id)) {
        await _writeEpisode(e.copyWith(deleted: true));
      }
    }
  }

  /// Puts [id] on your list, moves it, or takes it off
  /// ([TvStatus.none]). What is known of the title stays.
  Future<void> setStatus(String id, TvStatus status) =>
      db.transaction(() async {
        final t = await title(id);
        if (t == null || t.status == status) return;
        final off = status == TvStatus.none;
        await _writeTitle(t.copyWith(
          statusHlc: Value(_stamp()),
          myStatus: status.name,
          addedAt: Value(off
              ? null
              : t.status == TvStatus.none
                  ? _now()
                  : t.addedAt),
          changedAt: Value(_now()),
        ));
      });

  // ------------------------------------------------------------ by hand

  /// A title the search does not find, put on your list. [seasons]: how
  /// many episodes each season of a series has, season 1 first.
  Future<String> addByHand({
    required TvKind kind,
    required String name,
    int? year,
    List<int> seasons = const [],
    TvStatus status = TvStatus.toWatch,
  }) =>
      db.transaction(() async {
        final id = 'my-${newId()}';
        await _keep(_typed(id, kind, name, year, seasons));
        await setStatus(id, status);
        return id;
      });

  /// Changes a title typed in by hand; others are the catalog's.
  Future<void> editByHand(
    String id, {
    required String name,
    int? year,
    List<int> seasons = const [],
  }) =>
      db.transaction(() async {
        final t = await title(id);
        if (t == null || !t.byHand) return;
        await _keep(_typed(id, t.tvKind, name, year, seasons));
      });

  static TvTitleInfo _typed(
      String id, TvKind kind, String name, int? year, List<int> seasons) {
    final n = name.trim();
    if (n.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    return TvTitleInfo(
      id: id,
      kind: kind,
      name: n,
      year: year,
      episodes: [
        if (kind == TvKind.series)
          for (final (i, count) in seasons.indexed)
            for (var e = 1; e <= count; e++)
              TvEpisodeInfo(season: i + 1, number: e),
      ],
    );
  }

  /// Takes a title off your list. One typed in by hand is deleted: nothing
  /// could find it again.
  Future<void> remove(String id) => db.transaction(() async {
        final t = await title(id);
        if (t == null) return;
        if (!t.byHand) return setStatus(id, TvStatus.none);
        await _writeTitle(t.copyWith(hlc: _stamp(), deleted: true));
        for (final e in await episodes(id)) {
          await _writeEpisode(e.copyWith(deleted: true));
        }
      });

  // ------------------------------------------------------------ rows

  Future<void> _writeTitle(TvTitle t) async {
    await db.into(db.tvTitles).insertOnConflictUpdate(t.toCompanion(false));
    final newest = [t.hlc, t.infoHlc, t.statusHlc]
        .whereType<String>()
        .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
    await repo.recordChange(_titles, t.id, newest, t.toJson());
  }

  Future<void> _writeEpisode(TvEpisode row) async {
    final e = row.copyWith(hlc: _stamp());
    await db.into(db.tvEpisodes).insertOnConflictUpdate(e.toCompanion(false));
    await repo.recordChange(_episodes, e.id, e.hlc, e.toJson());
  }
}

/// What the screens need from a saved title.
extension TvTitleView on TvTitle {
  TvKind get tvKind => TvKind.values.asNameMap()[kind] ?? TvKind.series;
  TvStatus get status => TvStatus.values.asNameMap()[myStatus] ?? TvStatus.none;
  bool get onList => status != TvStatus.none;

  /// Typed in by hand, not from the catalog.
  bool get byHand => id.startsWith('my-');

  /// No more episodes to come.
  bool get ended => airing == 'Ended' || airing == 'Canceled';

  List<String> get genreList =>
      [for (final g in jsonDecode(genres) as List<dynamic>) g as String];
}
