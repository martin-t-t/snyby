import 'dart:convert';

import 'package:drift/drift.dart';

import '../../anime/anilist.dart';
import '../db/database.dart';
import 'library_repository.dart';

/// The Anime part's data (0.7.0, spec §4.2): the AniList list and the
/// username, both synced through the change log.
class AnimeRepository {
  AnimeRepository(this.repo);

  final LibraryRepository repo;
  AppDatabase get db => repo.db;

  /// [AnimeSettings] row holding the AniList username.
  static const userKey = 'anilist_user';

  static const _shows = 'anime_shows';
  static const _settings = 'anime_settings';

  String _stamp() => repo.clock.send().toString();

  // ------------------------------------------------------------ username

  SimpleSelectStatement<$AnimeSettingsTable, AnimeSetting> _user() =>
      db.select(db.animeSettings)
        ..where((s) => s.id.equals(userKey) & s.deleted.equals(false));

  Future<String?> userName() async => (await _user().getSingleOrNull())?.value;

  Stream<String?> watchUserName() =>
      _user().watchSingleOrNull().map((r) => r?.value);

  /// Sets the username (trimmed), or forgets it with null or blank: the
  /// list then empties on every device.
  Future<void> setUserName(String? name) => db.transaction(() async {
        final v = name?.trim() ?? '';
        final row = AnimeSetting(
            id: userKey, hlc: _stamp(), deleted: v.isEmpty, value: v);
        await db
            .into(db.animeSettings)
            .insertOnConflictUpdate(row.toCompanion(false));
        await repo.recordChange(_settings, row.id, row.hlc, row.toJson());
        if (v.isEmpty) await _dropAllFromList();
      });

  // ------------------------------------------------------------ the list

  /// Shows on the list, most recently updated on AniList first.
  Stream<List<AnimeShow>> watchWatching() => (db.select(db.animeShows)
        ..where((s) => s.onList.equals(true) & s.deleted.equals(false))
        ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)]))
      .watch();

  /// Every show SnyBy knows, on the list or not (titles for files of a
  /// show you've finished or dropped).
  Stream<List<AnimeShow>> watchAllShows() => (db.select(db.animeShows)
        ..where((s) => s.deleted.equals(false)))
      .watch();

  Stream<AnimeShow?> watchShow(int mediaId) => (db.select(db.animeShows)
        ..where((s) => s.id.equals('$mediaId') & s.deleted.equals(false)))
      .watchSingleOrNull();

  /// Saves a fresh list from AniList. Only rows that changed are written
  /// (and synced); shows no longer on it stay, marked off the list.
  Future<void> saveWatching(List<AniListEntry> list) =>
      db.transaction(() async {
        final old = {
          for (final r in await db.select(db.animeShows).get()) r.id: r
        };
        final ids = <String>{};
        for (final e in list) {
          final fresh = _fromEntry(e);
          ids.add(fresh.id);
          final before = old[fresh.id];
          if (before != null && _same(before, fresh)) continue;
          await _write(fresh);
        }
        for (final r in old.values) {
          if (r.onList && !r.deleted && !ids.contains(r.id)) {
            await _write(r.copyWith(onList: false));
          }
        }
      });

  /// Saves a show found by a search, or read again: off your list, unless
  /// it is on it (what your list says of it stays).
  Future<void> keepFound(AniListEntry e) => db.transaction(() async {
        final before = await (db.select(db.animeShows)
              ..where((s) => s.id.equals('${e.mediaId}')))
            .getSingleOrNull();
        final now = found(e, before);
        if (before != null && _same(before, now)) return;
        await _write(before != null
            ? now
            : now.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch));
      });

  /// The show of a search result, with what is known of it here ([before]).
  static AnimeShow found(AniListEntry e, AnimeShow? before) {
    final s = _fromEntry(e);
    return before == null
        ? s.copyWith(onList: false)
        : s.copyWith(
            progress: before.progress,
            listStatus: before.listStatus,
            updatedAt: before.updatedAt,
            onList: before.onList);
  }

  Future<void> _dropAllFromList() async {
    for (final r in await (db.select(db.animeShows)
          ..where((s) => s.onList.equals(true)))
        .get()) {
      await _write(r.copyWith(onList: false));
    }
  }

  Future<void> _write(AnimeShow row) async {
    final r = row.copyWith(hlc: _stamp());
    // toCompanion(false): a value that became null is written too.
    await db.into(db.animeShows).insertOnConflictUpdate(r.toCompanion(false));
    await repo.recordChange(_shows, r.id, r.hlc, r.toJson());
  }

  /// Same content, whatever the HLC.
  static bool _same(AnimeShow a, AnimeShow b) =>
      a.copyWith(hlc: '') == b.copyWith(hlc: '');

  static AnimeShow _fromEntry(AniListEntry e) => AnimeShow(
        id: '${e.mediaId}',
        hlc: '',
        deleted: false,
        mediaId: e.mediaId,
        idMal: e.idMal,
        titleRomaji: e.titleRomaji,
        titleEnglish: e.titleEnglish,
        titleNative: e.titleNative,
        synonyms: jsonEncode(e.synonyms),
        episodes: e.episodes,
        mediaStatus: e.mediaStatus,
        nextEpisode: e.nextEpisode,
        nextAiringAt: e.nextAiringAt?.millisecondsSinceEpoch,
        coverUrl: e.coverUrl,
        color: e.color,
        bannerUrl: e.bannerUrl,
        season: e.season,
        seasonYear: e.seasonYear,
        format: e.format,
        duration: e.duration,
        progress: e.progress,
        listStatus: e.listStatus,
        updatedAt: e.updatedAt.millisecondsSinceEpoch,
        onList: true,
      );
}

/// What the screens need from a saved show (mirrors [AniListEntry]).
extension AnimeShowView on AnimeShow {
  /// English when there is one, else romaji.
  String get title =>
      titleEnglish?.isNotEmpty == true ? titleEnglish! : titleRomaji;

  /// Episodes out so far: up to the next to air, else all of them.
  int? get aired => nextEpisode != null ? nextEpisode! - 1 : episodes;

  /// Aired episodes not watched yet.
  int get toWatch {
    final a = aired;
    return a == null ? 0 : (a - progress).clamp(0, a);
  }

  DateTime? get nextAiring => nextAiringAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(nextAiringAt!, isUtc: true);

  List<String> get synonymList =>
      [for (final s in jsonDecode(synonyms) as List<dynamic>) s as String];
}
