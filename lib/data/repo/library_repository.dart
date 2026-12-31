import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../core/fractional_index.dart';
import '../../core/hlc.dart';
import '../../core/ids.dart';
import '../../player/loudness.dart';
import '../db/database.dart';
import '../db/tables.dart';

/// Values for a newly imported track (id/hlc/deleted/addedAt are assigned here).
/// A value the tag editor refuses.
class TagEditException implements Exception {
  const TagEditException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Tags to change with [LibraryRepository.editTags]. An absent field is left
/// as it is; a present one is set (a null number clears it).
class TagEdit {
  const TagEdit({
    this.title = const Value.absent(),
    this.artist = const Value.absent(),
    this.album = const Value.absent(),
    this.albumArtist = const Value.absent(),
    this.genre = const Value.absent(),
    this.trackNo = const Value.absent(),
    this.discNo = const Value.absent(),
    this.year = const Value.absent(),
  });

  final Value<String> title;
  final Value<String> artist;
  final Value<String> album;
  final Value<String> albumArtist;
  final Value<String> genre;
  final Value<int?> trackNo;
  final Value<int?> discNo;
  final Value<int?> year;

  bool get isEmpty => ![
        title, artist, album, albumArtist, genre, trackNo, discNo, year,
      ].any((v) => v.present);

  /// Trimmed and checked.
  TagEdit normalized() {
    Value<String> s(Value<String> v) =>
        v.present ? Value(v.value.trim()) : v;
    Value<int?> n(Value<int?> v, String name, int min, int max) {
      if (v.present && v.value != null && (v.value! < min || v.value! > max)) {
        throw TagEditException('$name must be between $min and $max.');
      }
      return v;
    }

    final t = s(title);
    if (t.present && t.value.isEmpty) {
      throw const TagEditException('A song needs a title.');
    }
    return TagEdit(
      title: t,
      artist: s(artist),
      album: s(album),
      albumArtist: s(albumArtist),
      genre: s(genre),
      trackNo: n(trackNo, 'Track number', 1, 999),
      discNo: n(discNo, 'Disc number', 1, 99),
      year: n(year, 'Year', 1000, 2999),
    );
  }
}

class NewTrack {
  const NewTrack({
    required this.contentHash,
    required this.title,
    required this.fileExt,
    required this.fileSize,
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.trackNo,
    this.discNo,
    this.year,
    this.genre = '',
    this.durationMs = 0,
  });

  final String contentHash;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final String genre;
  final String fileExt;
  final int fileSize;
  final int durationMs;
}

class AlbumSummary {
  const AlbumSummary(this.album, this.albumArtist, this.trackCount,
      {this.artist = ''});
  final String album;
  final String albumArtist;
  final int trackCount;

  /// Who to show under the album: its album artist, else the artist of its
  /// tracks ("Various artists" when they differ), else nothing.
  final String artist;
}

class ArtistSummary {
  const ArtistSummary(this.artist, this.trackCount);
  final String artist;
  final int trackCount;
}

/// How much the music takes: every track of the library, and the files kept
/// on this device (the iPhone may hold only part of it).
class LibrarySize {
  const LibrarySize({required this.library, required this.onDevice});
  final int library;
  final int onDevice;
}

class PlaylistEntry {
  const PlaylistEntry(this.item, this.track);
  final PlaylistItem item;
  final Track track;
}

/// A playlist item with what it plays: a [track], or a [wanted] song that no
/// device has downloaded yet (exactly one is set).
class PlaylistRow {
  const PlaylistRow(this.item, {this.track, this.wanted});
  final PlaylistItem item;
  final Track? track;
  final WantedSong? wanted;
  bool get pending => track == null;
}

/// A song found in a catalog, to be downloaded (M3).
class NewWanted {
  const NewWanted({
    required this.sourceKey,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationMs = 0,
    this.coverUrl,
  });

  /// e.g. `ytm:<videoId>`.
  final String sourceKey;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String? coverUrl;
}

/// All synced writes go through here: in ONE transaction the entity row is
/// written and its (compacted) `changes` row is replaced. Each mutation calls
/// `clock.send()` exactly once and stamps only the field groups it changes.
class LibraryRepository {
  LibraryRepository(this.db, this.clock,
      {required this.deviceId, int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppDatabase db;
  final HlcClock clock;
  final String deviceId;
  final int Function() _now;

  /// Test hook: makes the next `_recordChange` throw after the entity write.
  @visibleForTesting
  bool debugFailNextChangeInsert = false;

  static Future<void> seedClock(AppDatabase db, HlcClock clock) async {
    final row = await db
        .customSelect('SELECT MAX(hlc) AS h FROM changes')
        .getSingle();
    final h = row.readNullable<String>('h');
    if (h != null) clock.seed(Hlc.parse(h));
  }

  // ---------------------------------------------------------------- changes

  static String _max(Iterable<String?> hlcs) => hlcs
      .whereType<String>()
      .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);

  Future<void> _recordChange(
      String entity, String id, String hlc, Map<String, dynamic> json) async {
    if (debugFailNextChangeInsert) {
      debugFailNextChangeInsert = false;
      throw StateError('injected change-log failure');
    }
    await (db.delete(db.changes)
          ..where((c) => c.entity.equals(entity) & c.entityId.equals(id)))
        .go();
    await db.into(db.changes).insert(ChangesCompanion.insert(
          entity: entity,
          entityId: id,
          hlc: hlc,
          payload: jsonEncode(json),
          originDevice: deviceId,
        ));
  }

  /// Logs a synced row written by another repository (AnimeRepository),
  /// inside its transaction.
  Future<void> recordChange(
          String entity, String id, String hlc, Map<String, dynamic> json) =>
      _recordChange(entity, id, hlc, json);

  Future<void> _recordTrack(Track t) => _recordChange(
      'tracks', t.id, _max([t.hlc, t.tagsHlc, t.mbHlc, t.loudnessHlc]), t.toJson());

  Future<void> _recordItem(PlaylistItem i) => _recordChange(
      'playlist_items', i.id, _max([i.hlc, i.targetHlc]), i.toJson());

  Future<void> _recordWanted(WantedSong w) => _recordChange(
      'wanted_songs', w.id, _max([w.hlc, w.stateHlc]), w.toJson());

  Future<void> _recordStats(TrackStat s) => _recordChange('track_stats', s.id,
      _max([s.hlc, s.favoriteHlc, s.playbackHlc]), s.toJson());

  // ----------------------------------------------------------------- tracks

  Future<Track?> trackById(String id) =>
      (db.select(db.tracks)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// The tracks of [ids] (deleted ones included) by id, in a few queries
  /// however many there are. Unknown ids are left out.
  Future<Map<String, Track>> tracksByIds(Iterable<String> ids) async {
    final all = ids.toSet().toList();
    final out = <String, Track>{};
    // SQLite allows a limited number of variables per statement.
    const chunk = 500;
    for (var i = 0; i < all.length; i += chunk) {
      final part =
          all.sublist(i, i + chunk > all.length ? all.length : i + chunk);
      for (final t
          in await (db.select(db.tracks)..where((t) => t.id.isIn(part))).get()) {
        out[t.id] = t;
      }
    }
    return out;
  }

  Future<Track?> findLiveTrackByHash(String hash) => (db.select(db.tracks)
        ..where((t) => t.contentHash.equals(hash) & t.deleted.equals(false))
        ..limit(1))
      .getSingleOrNull();

  /// Creates the track for [t]'s content. Returns the existing live track
  /// unchanged if there is one; revives a tombstoned one with fresh stamps.
  Future<Track> createTrack(NewTrack t) => db.transaction(() async {
        final id = trackIdForHash(t.contentHash);
        final existing = await trackById(id);
        if (existing != null && !existing.deleted) return existing;
        final h = clock.send().toString();
        // A revival is told from other changes by an `addedAt` later than
        // the song's and than its deletion (see the merger): even when this
        // clock is behind.
        final addedAt = existing == null
            ? _now()
            : [
                _now(),
                existing.addedAt + 1,
                Hlc.parse(existing.hlc).millis + 1,
              ].reduce((a, b) => a > b ? a : b);
        await db.into(db.tracks).insertOnConflictUpdate(TracksCompanion(
              id: Value(id),
              hlc: Value(h),
              deleted: const Value(false),
              contentHash: Value(t.contentHash),
              fileExt: Value(t.fileExt),
              fileSize: Value(t.fileSize),
              addedAt: Value(addedAt),
              durationMs: Value(t.durationMs),
              tagsHlc: Value(h),
              title: Value(t.title),
              artist: Value(t.artist),
              album: Value(t.album),
              albumArtist: Value(t.albumArtist),
              trackNo: Value(t.trackNo),
              discNo: Value(t.discNo),
              year: Value(t.year),
              genre: Value(t.genre),
            ));
        final row = (await trackById(id))!;
        await _recordTrack(row);
        return row;
      });

  Future<Track> updateTrackTags(
    String id, {
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    int? trackNo,
    int? discNo,
    int? year,
    String? genre,
  }) =>
      db.transaction(() async {
        final existing = await trackById(id);
        if (existing == null) throw StateError('no track $id');
        final h = clock.send().toString();
        Value<T> v<T>(T? x) => x == null ? const Value.absent() : Value(x);
        await (db.update(db.tracks)..where((t) => t.id.equals(id)))
            .write(TracksCompanion(
          tagsHlc: Value(h),
          title: v(title),
          artist: v(artist),
          album: v(album),
          albumArtist: v(albumArtist),
          trackNo: v(trackNo),
          discNo: v(discNo),
          year: v(year),
          genre: v(genre),
        ));
        final row = (await trackById(id))!;
        await _recordTrack(row);
        return row;
      });

  /// The tag editor (M4): applies [edit] to every track of [ids] in one
  /// transaction, one change per track that actually changes. Returns how
  /// many changed. Throws [TagEditException] when a value is not valid.
  Future<int> editTags(List<String> ids, TagEdit edit) {
    final e = edit.normalized();
    if (e.isEmpty) return Future.value(0);
    return db.transaction(() async {
      var changed = 0;
      for (final id in ids) {
        final t = await trackById(id);
        if (t == null || t.deleted) continue;
        bool same<T>(Value<T> v, T current) => !v.present || v.value == current;
        if (same(e.title, t.title) &&
            same(e.artist, t.artist) &&
            same(e.album, t.album) &&
            same(e.albumArtist, t.albumArtist) &&
            same(e.genre, t.genre) &&
            same(e.trackNo, t.trackNo) &&
            same(e.discNo, t.discNo) &&
            same(e.year, t.year)) {
          continue;
        }
        await (db.update(db.tracks)..where((x) => x.id.equals(id)))
            .write(TracksCompanion(
          tagsHlc: Value(clock.send().toString()),
          title: e.title,
          artist: e.artist,
          album: e.album,
          albumArtist: e.albumArtist,
          genre: e.genre,
          trackNo: e.trackNo,
          discNo: e.discNo,
          year: e.year,
        ));
        await _recordTrack((await trackById(id))!);
        changed++;
      }
      return changed;
    });
  }

  /// The MusicBrainz recording a song was matched to (D8), its own group.
  Future<void> setMbRecordingId(String id, String? mbid) =>
      db.transaction(() async {
        final t = await trackById(id);
        if (t == null || t.deleted || t.mbRecordingId == mbid) return;
        await (db.update(db.tracks)..where((x) => x.id.equals(id))).write(
            TracksCompanion(
                mbHlc: Value(clock.send().toString()),
                mbRecordingId: Value(mbid)));
        await _recordTrack((await trackById(id))!);
      });

  /// Points [id] at a new file (quality upgrade) without changing the
  /// track's identity or tags. The first file's hash is kept in
  /// `originalHash`, from which the id derives.
  Future<Track> replaceTrackFile(
    String id, {
    required String contentHash,
    required String fileExt,
    required int fileSize,
    int? durationMs,
  }) =>
      db.transaction(() async {
        final existing = await trackById(id);
        if (existing == null) throw StateError('no track $id');
        final h = clock.send().toString();
        await (db.update(db.tracks)..where((t) => t.id.equals(id)))
            .write(TracksCompanion(
          hlc: Value(h),
          originalHash: Value(existing.originalHash ?? existing.contentHash),
          contentHash: Value(contentHash),
          fileExt: Value(fileExt),
          fileSize: Value(fileSize),
          durationMs: durationMs == null ? const Value.absent() : Value(durationMs),
        ));
        final row = (await trackById(id))!;
        await _recordTrack(row);
        return row;
      });

  /// Sets a length the file's tags did not give (a downloaded song: the
  /// catalog knows it).
  Future<Track> setTrackDuration(String id, int durationMs) =>
      db.transaction(() async {
        final existing = await trackById(id);
        if (existing == null) throw StateError('no track $id');
        final h = clock.send().toString();
        await (db.update(db.tracks)..where((t) => t.id.equals(id))).write(
            TracksCompanion(hlc: Value(h), durationMs: Value(durationMs)));
        final row = (await trackById(id))!;
        await _recordTrack(row);
        return row;
      });

  /// Saves how loud songs are (track id → measure), in one go. A song
  /// deleted or given another file meanwhile is left out.
  Future<void> setLoudness(Map<String, Loudness> byId) =>
      db.transaction(() async {
        for (final MapEntry(key: id, value: l) in byId.entries) {
          final t = await trackById(id);
          if (t == null || t.deleted || t.contentHash != l.contentHash) {
            continue;
          }
          await (db.update(db.tracks)..where((x) => x.id.equals(id))).write(
              TracksCompanion(
                  loudness: Value(l.encode()),
                  loudnessHlc: Value(clock.send().toString())));
          await _recordTrack((await trackById(id))!);
        }
      });

  /// Tombstones the track. File cleanup is `LibraryService.deleteTrack`'s job.
  Future<void> deleteTrack(String id) => db.transaction(() async {
        final existing = await trackById(id);
        if (existing == null) throw StateError('no track $id');
        final h = clock.send().toString();
        await (db.update(db.tracks)..where((t) => t.id.equals(id))).write(
            TracksCompanion(hlc: Value(h), deleted: const Value(true)));
        await _recordTrack((await trackById(id))!);
      });

  // Songs without an artist or album come last, not first.
  static const _order = "ORDER BY artist = '', artist COLLATE NOCASE, "
      "album = '', album COLLATE NOCASE, disc_no, track_no, title COLLATE NOCASE";

  Stream<List<Track>> watchTracks({String? search}) {
    final q = search?.trim() ?? '';
    final where = q.isEmpty
        ? ''
        : r"AND (title LIKE ?1 ESCAPE '\' OR artist LIKE ?1 ESCAPE '\' OR album LIKE ?1 ESCAPE '\')";
    final vars = q.isEmpty ? <Variable>[] : [Variable.withString('%${_escapeLike(q)}%')];
    return db
        .customSelect('SELECT * FROM tracks WHERE deleted = 0 $where $_order',
            variables: vars, readsFrom: {db.tracks})
        .watch()
        .asyncMap((rows) => Future.wait(rows.map(db.tracks.mapFromRow)));
  }

  Stream<List<Track>> watchAlbumTracks(String album, String albumArtist) =>
      (db.select(db.tracks)
            ..where((t) =>
                t.deleted.equals(false) &
                t.album.equals(album) &
                t.albumArtist.equals(albumArtist))
            ..orderBy([
              (t) => OrderingTerm(expression: t.discNo),
              (t) => OrderingTerm(expression: t.trackNo),
              (t) => OrderingTerm(expression: t.title),
            ]))
          .watch();

  Stream<List<Track>> watchArtistTracks(String artist) => db
      .customSelect(
          'SELECT * FROM tracks WHERE deleted = 0 AND artist = ?1 $_order',
          variables: [Variable.withString(artist)],
          readsFrom: {db.tracks})
      .watch()
      .asyncMap((rows) => Future.wait(rows.map(db.tracks.mapFromRow)));

  Stream<List<AlbumSummary>> watchAlbums() => db
      .customSelect(
          'SELECT album, album_artist, COUNT(*) AS n, MIN(artist) AS a, '
          'COUNT(DISTINCT artist) AS na FROM tracks WHERE deleted = 0 '
          "GROUP BY album, album_artist ORDER BY album = '', "
          'album COLLATE NOCASE, album_artist COLLATE NOCASE',
          readsFrom: {db.tracks})
      .watch()
      .map((rows) => rows
          .map((r) {
            final albumArtist = r.read<String>('album_artist');
            return AlbumSummary(
                r.read<String>('album'), albumArtist, r.read<int>('n'),
                artist: albumArtist.isNotEmpty
                    ? albumArtist
                    : r.read<int>('na') > 1
                        ? 'Various artists'
                        : r.read<String>('a'));
          })
          .toList());

  Stream<List<ArtistSummary>> watchArtists() => db
      .customSelect(
          'SELECT artist, COUNT(*) AS n FROM tracks WHERE deleted = 0 '
          "GROUP BY artist ORDER BY artist = '', artist COLLATE NOCASE",
          readsFrom: {db.tracks})
      .watch()
      .map((rows) => rows
          .map((r) => ArtistSummary(r.read<String>('artist'), r.read<int>('n')))
          .toList());

  Stream<LibrarySize> watchLibrarySize() => db
      .customSelect(
          'SELECT '
          '(SELECT COALESCE(SUM(file_size), 0) FROM tracks WHERE deleted = 0) '
          'AS library, '
          '(SELECT COALESCE(SUM(s), 0) FROM (SELECT MAX(size) AS s '
          'FROM local_files WHERE missing = 0 AND excluded = 0 '
          'GROUP BY content_hash)) AS on_device',
          readsFrom: {db.tracks, db.localFiles})
      .watchSingle()
      .map((r) => LibrarySize(
          library: r.read<int>('library'), onDevice: r.read<int>('on_device')));

  static String _escapeLike(String s) => s
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  /// Test helper: row i gets a unique padded-hex hash, title "Title i",
  /// artist "Artist {i % 1000}", album "Album {i % 5000}". No change rows.
  @visibleForTesting
  Future<void> debugBulkInsertTracks(int n) async {
    final h = clock.send().toString();
    await db.batch((b) {
      b.insertAll(db.tracks, [
        for (var i = 0; i < n; i++)
          () {
            final hash = i.toRadixString(16).padLeft(64, '0');
            return TracksCompanion.insert(
              id: trackIdForHash(hash),
              hlc: h,
              contentHash: hash,
              fileExt: 'mp3',
              fileSize: 1000,
              addedAt: 0,
              tagsHlc: h,
              title: 'Title $i',
              artist: Value('Artist ${i % 1000}'),
              album: Value('Album ${i % 5000}'),
            );
          }(),
      ]);
    });
  }

  // -------------------------------------------------------------- playlists

  Future<Playlist> createPlaylist(String name) => db.transaction(() async {
        final id = newId();
        final h = clock.send().toString();
        await db.into(db.playlists).insert(PlaylistsCompanion.insert(
            id: id, hlc: h, name: name, createdAt: _now()));
        final row = await _playlist(id);
        await _recordChange('playlists', id, h, row.toJson());
        return row;
      });

  Future<Playlist> _playlist(String id) =>
      (db.select(db.playlists)..where((p) => p.id.equals(id))).getSingle();

  Future<void> renamePlaylist(String id, String name) =>
      db.transaction(() async {
        final h = clock.send().toString();
        await (db.update(db.playlists)..where((p) => p.id.equals(id)))
            .write(PlaylistsCompanion(name: Value(name), hlc: Value(h)));
        await _recordChange('playlists', id, h, (await _playlist(id)).toJson());
      });

  /// Picks the cover colours ([style] indexes the presets; null: automatic).
  Future<void> setPlaylistCover(String id, int? style) =>
      db.transaction(() async {
        final h = clock.send().toString();
        await (db.update(db.playlists)..where((p) => p.id.equals(id))).write(
            // Its own group: a rename elsewhere is not overruled.
            PlaylistsCompanion(coverStyle: Value(style), coverHlc: Value(h)));
        await _recordChange('playlists', id, h, (await _playlist(id)).toJson());
      });

  Future<void> deletePlaylist(String id) => db.transaction(() async {
        final h = clock.send().toString();
        await (db.update(db.playlists)..where((p) => p.id.equals(id))).write(
            PlaylistsCompanion(deleted: const Value(true), hlc: Value(h)));
        await _recordChange('playlists', id, h, (await _playlist(id)).toJson());
        final items = await (db.select(db.playlistItems)
              ..where((i) => i.playlistId.equals(id) & i.deleted.equals(false)))
            .get();
        for (final item in items) {
          await _tombstoneItem(item.id, h);
        }
      });

  Stream<List<Playlist>> watchPlaylists() => (db.select(db.playlists)
        ..where((p) => p.deleted.equals(false))
        ..orderBy([(p) => OrderingTerm(expression: p.name)]))
      .watch();

  Future<List<PlaylistItem>> _liveItems(String playlistId) =>
      (db.select(db.playlistItems)
            ..where((i) =>
                i.playlistId.equals(playlistId) & i.deleted.equals(false))
            ..orderBy([(i) => OrderingTerm(expression: i.position)]))
          .get();

  Future<PlaylistItem> _item(String id) =>
      (db.select(db.playlistItems)..where((i) => i.id.equals(id))).getSingle();

  Future<PlaylistItem> addToPlaylist(String playlistId, String trackId) =>
      db.transaction(() => _appendItem(playlistId, trackId, null));

  Future<PlaylistItem> _appendItem(
      String playlistId, String trackId, String? wantedId) async {
    final items = await _liveItems(playlistId);
    final pos = between(items.isEmpty ? null : items.last.position, null);
    final id = newId();
    final h = clock.send().toString();
    await db.into(db.playlistItems).insert(PlaylistItemsCompanion.insert(
        id: id,
        hlc: h,
        playlistId: playlistId,
        trackId: trackId,
        position: pos,
        targetHlc: Value(h),
        wantedId: Value(wantedId)));
    final row = await _item(id);
    await _recordItem(row);
    return row;
  }

  /// Moves [itemId] to index [toIndex] among the playlist's live items.
  Future<void> movePlaylistItem(String playlistId, String itemId, int toIndex) =>
      db.transaction(() async {
        final others =
            (await _liveItems(playlistId)).where((i) => i.id != itemId).toList();
        final idx = toIndex.clamp(0, others.length);
        final before = idx == 0 ? null : others[idx - 1].position;
        final after = idx == others.length ? null : others[idx].position;
        final h = clock.send().toString();
        await (db.update(db.playlistItems)..where((i) => i.id.equals(itemId)))
            .write(PlaylistItemsCompanion(
                position: Value(between(before, after)), hlc: Value(h)));
        await _recordItem(await _item(itemId));
      });

  Future<void> removePlaylistItem(String itemId) => db.transaction(() async {
        await _tombstoneItem(itemId, clock.send().toString());
      });

  Future<void> _tombstoneItem(String itemId, String h) async {
    await (db.update(db.playlistItems)..where((i) => i.id.equals(itemId)))
        .write(PlaylistItemsCompanion(deleted: const Value(true), hlc: Value(h)));
    await _recordItem(await _item(itemId));
  }

  /// The track an item plays: its own, or its wanted song's once resolved
  /// (an item can arrive after its song resolved on another device).
  Expression<String> get _itemTrackId => coalesce(
      [db.wantedSongs.resolvedTrackId, db.playlistItems.trackId]);

  /// Live items joined with live tracks, in playlist order. Items still
  /// waiting for a download are left out.
  Stream<List<PlaylistEntry>> watchPlaylistTracks(String playlistId) {
    final q = db.select(db.playlistItems).join([
      leftOuterJoin(db.wantedSongs,
          db.wantedSongs.id.equalsExp(db.playlistItems.wantedId)),
      innerJoin(db.tracks, db.tracks.id.equalsExp(_itemTrackId)),
    ])
      ..where(db.playlistItems.playlistId.equals(playlistId) &
          db.playlistItems.deleted.equals(false) &
          db.tracks.deleted.equals(false))
      ..orderBy([OrderingTerm(expression: db.playlistItems.position)]);
    return q.watch().map((rows) => rows
        .map((r) => PlaylistEntry(
            r.readTable(db.playlistItems), r.readTable(db.tracks)))
        .toList());
  }

  /// Every live item in playlist order, playable or pending. Items whose
  /// track was deleted, or whose wanted song was removed, are left out.
  Stream<List<PlaylistRow>> watchPlaylistRows(String playlistId) {
    final q = db.select(db.playlistItems).join([
      leftOuterJoin(db.wantedSongs,
          db.wantedSongs.id.equalsExp(db.playlistItems.wantedId)),
      leftOuterJoin(
          db.tracks,
          db.tracks.id.equalsExp(_itemTrackId) &
              db.tracks.deleted.equals(false)),
    ])
      ..where(db.playlistItems.playlistId.equals(playlistId) &
          db.playlistItems.deleted.equals(false))
      ..orderBy([OrderingTerm(expression: db.playlistItems.position)]);
    return q.watch().map((rows) => [
          for (final r in rows)
            if (r.readTableOrNull(db.tracks) case final t?)
              PlaylistRow(r.readTable(db.playlistItems), track: t)
            else if (r.readTableOrNull(db.wantedSongs) case final w?
                when !w.deleted && w.state != WantedState.resolved)
              PlaylistRow(r.readTable(db.playlistItems), wanted: w),
        ]);
  }

  // ----------------------------------------------------------- wanted songs

  Future<WantedSong?> wantedById(String id) =>
      (db.select(db.wantedSongs)..where((w) => w.id.equals(id)))
          .getSingleOrNull();

  /// Adds a song to download. Returns the existing live wanted song for the
  /// same source unchanged; revives a removed one with fresh stamps.
  Future<WantedSong> addWanted(NewWanted w) => db.transaction(() async {
        final id = wantedIdForSource(w.sourceKey);
        final existing = await wantedById(id);
        if (existing != null && !existing.deleted) {
          // Downloaded, then the track was deleted: start over (a new
          // addedAt lets this reset win over the old resolution on peers).
          final rid = existing.resolvedTrackId;
          final gone = existing.state == WantedState.resolved &&
              rid != null &&
              ((await trackById(rid))?.deleted ?? false);
          if (!gone) return existing;
        }
        final h = clock.send().toString();
        await db.into(db.wantedSongs).insertOnConflictUpdate(
              WantedSongsCompanion(
                id: Value(id),
                hlc: Value(h),
                deleted: const Value(false),
                sourceKey: Value(w.sourceKey),
                title: Value(w.title),
                artist: Value(w.artist),
                album: Value(w.album),
                durationMs: Value(w.durationMs),
                coverUrl: Value(w.coverUrl),
                addedAt: Value(_now()),
                addedBy: Value(deviceId),
                stateHlc: Value(h),
                state: const Value(WantedState.wanted),
                claimedBy: const Value(null),
                claimedAt: const Value(null),
                resolvedTrackId: const Value(null),
              ),
            );
        final row = (await wantedById(id))!;
        await _recordWanted(row);
        return row;
      });

  /// Appends [wantedId] to a playlist: the track itself when the song is
  /// already resolved here, otherwise a pending item.
  Future<PlaylistItem> addWantedToPlaylist(
          String playlistId, String wantedId) =>
      db.transaction(() async {
        final w = await wantedById(wantedId);
        if (w == null || w.deleted) {
          throw StateError('no wanted song $wantedId');
        }
        final resolved = w.resolvedTrackId;
        if (w.state == WantedState.resolved && resolved != null) {
          return _appendItem(playlistId, resolved, null);
        }
        return _appendItem(playlistId, wantedId, wantedId);
      });

  /// Changes a song's download state (and who is downloading it). A resolved
  /// song never changes state again; [resolveWanted] resolves.
  Future<WantedSong> setWantedState(String id, String state,
          {String? claimedBy}) =>
      db.transaction(() async {
        if (state == WantedState.resolved ||
            !WantedState.all.contains(state)) {
          throw ArgumentError.value(state, 'state');
        }
        final w = await wantedById(id);
        if (w == null) throw StateError('no wanted song $id');
        if (w.state == WantedState.resolved) return w;
        final h = clock.send().toString();
        await (db.update(db.wantedSongs)..where((x) => x.id.equals(id)))
            .write(WantedSongsCompanion(
          stateHlc: Value(h),
          state: Value(state),
          claimedBy: Value(claimedBy),
          claimedAt: Value(claimedBy == null ? null : _now()),
        ));
        final row = (await wantedById(id))!;
        await _recordWanted(row);
        return row;
      });

  /// The song is now [trackId]: marks it resolved and re-points every live
  /// item waiting for it, keeping their positions.
  Future<void> resolveWanted(String id, String trackId) =>
      db.transaction(() async {
        final w = await wantedById(id);
        if (w == null) throw StateError('no wanted song $id');
        final h = clock.send().toString();
        await (db.update(db.wantedSongs)..where((x) => x.id.equals(id)))
            .write(WantedSongsCompanion(
          stateHlc: Value(h),
          state: const Value(WantedState.resolved),
          claimedBy: const Value(null),
          claimedAt: const Value(null),
          resolvedTrackId: Value(trackId),
        ));
        await _recordWanted((await wantedById(id))!);
        for (final item in await _waitingFor(id)) {
          await (db.update(db.playlistItems)
                ..where((i) => i.id.equals(item.id)))
              .write(PlaylistItemsCompanion(
            targetHlc: Value(h),
            trackId: Value(trackId),
            wantedId: const Value(null),
          ));
          await _recordItem(await _item(item.id));
        }
      });

  /// Cancels a song: removes it and every playlist item still waiting for it.
  Future<void> removeWanted(String id) => db.transaction(() async {
        final w = await wantedById(id);
        if (w == null) throw StateError('no wanted song $id');
        final h = clock.send().toString();
        await (db.update(db.wantedSongs)..where((x) => x.id.equals(id))).write(
            WantedSongsCompanion(hlc: Value(h), deleted: const Value(true)));
        await _recordWanted((await wantedById(id))!);
        for (final item in await _waitingFor(id)) {
          await _tombstoneItem(item.id, h);
        }
      });

  Future<List<PlaylistItem>> _waitingFor(String wantedId) =>
      (db.select(db.playlistItems)
            ..where(
                (i) => i.wantedId.equals(wantedId) & i.deleted.equals(false)))
          .get();

  /// Live songs not resolved yet, oldest first.
  /// The wanted song [trackId] was downloaded for, if any (track info).
  Future<WantedSong?> wantedForTrack(String trackId) =>
      (db.select(db.wantedSongs)
            ..where((w) =>
                w.resolvedTrackId.equals(trackId) & w.deleted.equals(false))
            ..limit(1))
          .getSingleOrNull();

  /// Names of the live playlists holding [trackId].
  Future<List<String>> playlistNamesFor(String trackId) async {
    final rows = await db.customSelect(
      'SELECT DISTINCT p.name FROM playlist_items i '
      'JOIN playlists p ON p.id = i.playlist_id '
      'LEFT JOIN wanted_songs w ON w.id = i.wanted_id '
      'WHERE i.deleted = 0 AND p.deleted = 0 '
      'AND COALESCE(w.resolved_track_id, i.track_id) = ? ORDER BY p.name',
      variables: [Variable.withString(trackId)],
      readsFrom: {db.playlistItems, db.playlists, db.wantedSongs},
    ).get();
    return [for (final r in rows) r.read<String>('name')];
  }

  /// Every live wanted song, newest first (search badges, Downloads page,
  /// link import). A song whose downloaded track was deleted is left out:
  /// it is no longer in the library, and adding it again downloads it.
  Stream<List<WantedSong>> watchWanted() => db
      .customSelect(
          'SELECT w.* FROM wanted_songs w WHERE w.deleted = 0 AND NOT '
          "(w.state = 'resolved' AND EXISTS (SELECT 1 FROM tracks t "
          'WHERE t.id = w.resolved_track_id AND t.deleted = 1)) '
          'ORDER BY w.added_at DESC',
          readsFrom: {db.wantedSongs, db.tracks})
      .watch()
      .asyncMap((rows) => Future.wait(rows.map(db.wantedSongs.mapFromRow)));

  Stream<List<WantedSong>> watchPendingWanted() => (db.select(db.wantedSongs)
        ..where((w) =>
            w.deleted.equals(false) &
            w.state.equals(WantedState.resolved).not())
        ..orderBy([(w) => OrderingTerm(expression: w.addedAt)]))
      .watch();

  // ------------------------------------------------------------------ stats

  Future<TrackStat?> statsFor(String trackId) =>
      (db.select(db.trackStats)..where((s) => s.id.equals(trackId)))
          .getSingleOrNull();

  /// Whether [trackId] is a favorite, updated when it changes (here or
  /// through sync).
  Stream<bool> watchFavorite(String trackId) =>
      (db.select(db.trackStats)..where((s) => s.id.equals(trackId)))
          .watchSingleOrNull()
          .map((s) => s?.favorite ?? false)
          .distinct();

  Future<TrackStat> _upsertStats(
      String trackId, TrackStatsCompanion Function(String h) build) {
    return db.transaction(() async {
      final h = clock.send().toString();
      final existing = await statsFor(trackId);
      final c = build(h);
      if (existing == null) {
        await db.into(db.trackStats).insert(c.copyWith(
              id: Value(trackId),
              hlc: Value(h),
            ));
      } else {
        await (db.update(db.trackStats)..where((s) => s.id.equals(trackId)))
            .write(c);
      }
      final row = (await statsFor(trackId))!;
      await _recordStats(row);
      return row;
    });
  }

  Future<TrackStat> setFavorite(String trackId, bool favorite) =>
      _upsertStats(
          trackId,
          (h) => TrackStatsCompanion(
              favorite: Value(favorite), favoriteHlc: Value(h)));

  Future<TrackStat> savePosition(String trackId, int positionMs) =>
      _upsertStats(
          trackId,
          (h) => TrackStatsCompanion(
              positionMs: Value(positionMs), playbackHlc: Value(h)));

  /// Marks a counted play: sets lastPlayedAt and resets the saved position.
  Future<TrackStat> markPlayed(String trackId, int atMillis) => _upsertStats(
      trackId,
      (h) => TrackStatsCompanion(
          lastPlayedAt: Value(atMillis),
          positionMs: const Value(0),
          playbackHlc: Value(h)));

  Future<void> incrementPlayCount(String trackId) => db.transaction(() async {
        final h = clock.send().toString();
        await db.customStatement(
          'INSERT INTO track_play_counts(track_id, device_id, play_count, hlc) '
          'VALUES (?, ?, 1, ?) ON CONFLICT(track_id, device_id) '
          'DO UPDATE SET play_count = play_count + 1, hlc = excluded.hlc',
          [trackId, deviceId, h],
        );
        final row = await (db.select(db.trackPlayCounts)
              ..where((c) =>
                  c.trackId.equals(trackId) & c.deviceId.equals(deviceId)))
            .getSingle();
        await _recordChange(
            'track_play_counts', '$trackId|$deviceId', h, row.toJson());
      });

  /// A counted play, in one transaction: the play count goes up, the track
  /// is marked played at [atMillis] (saved position back to 0) and the play
  /// joins the history. All three or none (a crash in between left a count
  /// with no history row, or the reverse).
  Future<Play> countPlay(String trackId,
          {required int atMillis,
          required int playedAt,
          int listenedMs = 0}) =>
      db.transaction(() async {
        await incrementPlayCount(trackId);
        await markPlayed(trackId, atMillis);
        return recordPlay(trackId, playedAt: playedAt, listenedMs: listenedMs);
      });

  /// Records a counted play in the play history (M4). Synced.
  Future<Play> recordPlay(String trackId,
          {required int playedAt, int listenedMs = 0}) =>
      db.transaction(() async {
        final row = Play(
            id: newId(),
            hlc: clock.send().toString(),
            deleted: false,
            trackId: trackId,
            deviceId: deviceId,
            playedAt: playedAt,
            listenedMs: listenedMs);
        await db.into(db.plays).insert(row);
        await _recordChange('plays', row.id, row.hlc, row.toJson());
        return row;
      });

  /// Sets how long one of this device's plays was listened to.
  Future<void> updatePlayListened(String playId, int listenedMs) =>
      db.transaction(() async {
        final p = await (db.select(db.plays)..where((t) => t.id.equals(playId)))
            .getSingleOrNull();
        if (p == null || p.deviceId != deviceId || p.listenedMs == listenedMs) {
          return;
        }
        final row =
            p.copyWith(listenedMs: listenedMs, hlc: clock.send().toString());
        await db.update(db.plays).replace(row);
        await _recordChange('plays', row.id, row.hlc, row.toJson());
      });

  Future<int> playCount(String trackId) async {
    final r = await db.customSelect(
        'SELECT COALESCE(SUM(play_count), 0) AS n FROM track_play_counts WHERE track_id = ?',
        variables: [Variable.withString(trackId)]).getSingle();
    return r.read<int>('n');
  }

  // ------------------------------------------------------------ device prefs

  Future<String?> pref(String key) async => (await (db.select(db.devicePrefs)
            ..where((p) => p.key.equals(key)))
          .getSingleOrNull())
      ?.value;

  Future<void> setPref(String key, String value) => db
      .into(db.devicePrefs)
      .insertOnConflictUpdate(DevicePrefsCompanion.insert(key: key, value: value));

  // ------------------------------------------------------------ trust sets
  // Synced sets (spec §4.4), one row per device in each. A device is active
  // when it is trusted and not revoked since: the newer of its two rows
  // wins. Unpairing revokes it everywhere; pairing it again in person
  // writes a newer trusted row, which brings it back everywhere.

  /// Trusts [deviceId], or trusts it again after it was revoked. Returns
  /// false, writing nothing, when it is already active.
  Future<bool> trustDevice({
    required String deviceId,
    required String certFingerprint,
    required String name,
  }) =>
      db.transaction(() async {
        if (await _trusted(deviceId) != null && !await isRevoked(deviceId)) {
          return false;
        }
        // The new trust must come after the revocation it lifts, even when
        // that revocation was stamped by a device whose clock ran ahead:
        // otherwise the revoked row keeps winning.
        final revoked = await (db.select(db.revokedDevices)
              ..where((r) => r.deviceId.equals(deviceId)))
            .getSingleOrNull();
        final revokedAt = revoked == null ? null : Hlc.tryParse(revoked.hlc);
        if (revokedAt != null) clock.seed(revokedAt);
        final row = TrustedDevice(
            deviceId: deviceId,
            certFingerprint: certFingerprint,
            name: name,
            addedBy: this.deviceId,
            hlc: clock.send().toString());
        await db.into(db.trustedDevices).insertOnConflictUpdate(row);
        await _recordChange('trusted_devices', deviceId, row.hlc, row.toJson());
        return true;
      });

  /// Revokes [deviceId]. Returns false when it is already revoked.
  Future<bool> revokeDevice(String deviceId) => db.transaction(() async {
        if (await isRevoked(deviceId)) return false;
        final row = RevokedDevice(
            deviceId: deviceId,
            revokedBy: this.deviceId,
            hlc: clock.send().toString());
        await db.into(db.revokedDevices).insertOnConflictUpdate(row);
        await _recordChange('revoked_devices', deviceId, row.hlc, row.toJson());
        return true;
      });

  Future<TrustedDevice?> _trusted(String deviceId) =>
      (db.select(db.trustedDevices)..where((t) => t.deviceId.equals(deviceId)))
          .getSingleOrNull();

  /// Revoked, and not trusted again since.
  Future<bool> isRevoked(String deviceId) async {
    final r = await (db.select(db.revokedDevices)
          ..where((r) => r.deviceId.equals(deviceId)))
        .getSingleOrNull();
    if (r == null) return false;
    final t = await _trusted(deviceId);
    return !trustedAfterRevoked(t?.hlc, r.hlc);
  }

  /// Trusted and not revoked since.
  Future<List<TrustedDevice>> activeTrustedDevices() => db
      .customSelect(
          'SELECT t.* FROM trusted_devices t LEFT JOIN revoked_devices r '
          'ON r.device_id = t.device_id '
          'WHERE r.device_id IS NULL OR t.hlc > r.hlc ORDER BY t.name',
          readsFrom: {db.trustedDevices, db.revokedDevices})
      .asyncMap(db.trustedDevices.mapFromRow)
      .get();

  /// True when a peer presenting [certFingerprint] as [deviceId] may sync.
  Future<bool> isTrusted(String deviceId, String certFingerprint) async {
    final t = await _trusted(deviceId);
    return t != null &&
        t.certFingerprint == certFingerprint &&
        !await isRevoked(deviceId);
  }
}
