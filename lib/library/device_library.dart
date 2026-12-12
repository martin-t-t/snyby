import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import 'device_music_library.dart';
import 'song_matcher.dart';

final _log = Logger('device_library');

/// "Use songs already on this iPhone" (a device pref): on unless turned off.
const kUseDeviceLibraryKey = 'use_device_library';

/// What one [DeviceLibrary.reconcile] did.
class DeviceLibraryRun {
  /// Tracks newly found in the Music library.
  int matched = 0;

  /// Matches dropped (song gone, file replaced, setting off, no access).
  int dropped = 0;

  @override
  String toString() =>
      'DeviceLibraryRun(matched: $matched, dropped: $dropped)';
}

/// iPhone only: a track this device has no file of, whose song is already
/// in the iPhone's own Music library, plays from there instead of being
/// downloaded. The match is this device's alone
/// ([DeviceLibraryMatches]: never in the change log, never synced, never
/// served to a peer, see `FileSync` and `PeerServer`); the track, its
/// plays and playlists are the same on every device.
class DeviceLibrary {
  DeviceLibrary({
    required this.db,
    required this.repo,
    required this.music,
    int Function()? nowMillis,
  }) : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppDatabase db;
  final LibraryRepository repo;
  final DeviceMusicLibrary music;
  final int Function() _now;

  $DeviceLibraryMatchesTable get _m => db.deviceLibraryMatches;

  Future<bool> enabled() async =>
      await repo.pref(kUseDeviceLibraryKey) != 'false';

  /// Turns the setting on (asking for the Music library the first time)
  /// or off (every match dropped: the next sync downloads those songs).
  /// Returns the access SnyBy has.
  Future<MusicAccess> setEnabled(bool on) async {
    await repo.setPref(kUseDeviceLibraryKey, on ? 'true' : 'false');
    if (on) return ensureAccess();
    await _dropAll();
    return access();
  }

  Future<MusicAccess> access() async {
    try {
      return await music.status();
    } on Object catch (e) {
      _log.warning('could not read the Music library access: $e');
      return MusicAccess.unavailable;
    }
  }

  /// [access], after asking the user when never asked.
  Future<MusicAccess> ensureAccess() async {
    final a = await access();
    if (a != MusicAccess.unknown) return a;
    try {
      return await music.requestAccess();
    } on Object catch (e) {
      _log.warning('could not ask for the Music library: $e');
      return MusicAccess.unavailable;
    }
  }

  Future<DeviceLibraryRun>? _running;

  /// Brings the matches in line with the library and the Music library,
  /// before a sync downloads files: drops those whose song is gone, whose
  /// tags no longer agree, or whose track has a new file (that one is
  /// downloaded, see [_dropStale]); then finds the
  /// tracks with no file here that the Music library has. Turned off or
  /// without access, drops them all (songs are downloaded as before). Runs
  /// once at a time; a call during a run shares it.
  Future<DeviceLibraryRun> reconcile() =>
      _running ??= _reconcile().whenComplete(() => _running = null);

  Future<DeviceLibraryRun> _reconcile() async {
    final run = DeviceLibraryRun()..dropped = await _dropStale();
    if (!await enabled()) {
      run.dropped += await _dropAll();
      return run;
    }
    final live = await _live();
    final unmatched = await _unmatched();
    // Nothing to check nor to find: the Music library is not read (nor
    // asked for).
    if (live.isEmpty && unmatched.isEmpty) return run;
    if (await ensureAccess() != MusicAccess.allowed) {
      run.dropped += await _dropAll();
      return run;
    }
    final List<DeviceSong> songs;
    try {
      songs = await music.songs();
    } on Object catch (e) {
      // Kept as they are: they are checked again at the next sync.
      _log.warning('could not read the Music library: $e');
      return run;
    }
    final index = SongIndex(songs);
    final gone = <String>[];
    for (final (m, t) in live) {
      final s = index.byId(m.persistentId!);
      if (s == null || !sameSong(factsOf(t), s)) gone.add(m.trackId);
    }
    if (gone.isNotEmpty) {
      run.dropped += await (db.delete(_m)
            ..where((m) => m.trackId.isIn(gone) & m.neverMatch.equals(false)))
          .go();
    }
    final now = _now();
    final found = [
      for (final t in unmatched)
        if (index.find(factsOf(t)) case final s?)
          DeviceLibraryMatchesCompanion.insert(
              trackId: t.id,
              contentHash: t.contentHash,
              persistentId: Value(s.persistentId),
              matchedAt: now),
    ];
    if (found.isNotEmpty) {
      await db.batch((b) =>
          b.insertAll(_m, found, mode: InsertMode.insertOrIgnore));
    }
    run.matched = found.length;
    if (run.matched > 0 || run.dropped > 0) _log.info('$run');
    return run;
  }

  static SongFacts factsOf(Track t) => SongFacts(
        title: t.title,
        artist: t.artist,
        album: t.album,
        albumArtist: t.albumArtist,
        trackNo: t.trackNo,
        durationMs: t.durationMs,
      );

  /// Matches whose track is gone or has a file of its own here; a track
  /// whose file was replaced (a better file, or tags written into it, on
  /// another device) is downloaded from then on: its new file is not the
  /// song the Music library has.
  Future<int> _dropStale() async {
    final replaced = await db.customUpdate(
      'UPDATE device_library_matches SET never_match = 1, '
      'persistent_id = NULL WHERE never_match = 0 AND EXISTS (SELECT 1 '
      'FROM tracks t WHERE t.id = device_library_matches.track_id '
      'AND t.content_hash != device_library_matches.content_hash)',
      updates: {_m},
      updateKind: UpdateKind.update,
    );
    final gone = await db.customUpdate(
      'DELETE FROM device_library_matches WHERE never_match = 0 AND ('
      'persistent_id IS NULL OR NOT EXISTS (SELECT 1 FROM tracks t '
      'WHERE t.id = device_library_matches.track_id AND t.deleted = 0) '
      'OR EXISTS (SELECT 1 FROM local_files f WHERE '
      'f.content_hash = device_library_matches.content_hash '
      'AND f.excluded = 0))',
      updates: {_m},
      updateKind: UpdateKind.delete,
    );
    return replaced + gone;
  }

  Future<int> _dropAll() =>
      (db.delete(_m)..where((m) => m.neverMatch.equals(false))).go();

  /// Live tracks with no file here and no row (match or "never").
  Future<List<Track>> _unmatched() => (db.select(db.tracks)
        ..where((t) =>
            t.deleted.equals(false) &
            const CustomExpression<bool>(
                'NOT EXISTS (SELECT 1 FROM local_files f '
                'WHERE f.content_hash = tracks.content_hash '
                'AND f.excluded = 0) AND NOT EXISTS (SELECT 1 FROM '
                'device_library_matches m WHERE m.track_id = tracks.id)')))
      .get();

  /// Matches in force (and [and]), with their track.
  JoinedSelectStatement<$DeviceLibraryMatchesTable, DeviceLibraryMatch>
      _liveQuery([Expression<bool>? and]) {
    final t = db.tracks;
    final live = _m.neverMatch.equals(false) &
        _m.persistentId.isNotNull() &
        t.deleted.equals(false) &
        t.contentHash.equalsExp(_m.contentHash);
    return db.select(_m).join([innerJoin(t, t.id.equalsExp(_m.trackId))])
      ..where(and == null ? live : live & and);
  }

  Future<List<(DeviceLibraryMatch, Track)>> _live() async => [
        for (final r in await _liveQuery().get())
          (r.readTable(_m), r.readTable(db.tracks)),
      ];

  /// The tracks playing from the Music library (Sync page), by artist.
  Stream<List<Track>> watchMatched() => (_liveQuery()
        ..orderBy([
          OrderingTerm.asc(db.tracks.artist),
          OrderingTerm.asc(db.tracks.title),
        ]))
      .watch()
      .map((rows) => [for (final r in rows) r.readTable(db.tracks)]);

  /// The Music library song of each content in [hashes] that plays from
  /// there (persistent id by content hash).
  Future<Map<String, String>> songsFor(Iterable<String> hashes) async {
    final all = hashes.toSet().toList();
    final out = <String, String>{};
    const chunk = 500;
    for (var i = 0; i < all.length; i += chunk) {
      final part =
          all.sublist(i, i + chunk > all.length ? all.length : i + chunk);
      final q = _liveQuery(_m.contentHash.isIn(part));
      for (final r in await q.get()) {
        final m = r.readTable(_m);
        out[m.contentHash] = m.persistentId!;
      }
    }
    return out;
  }

  /// The song of [contentHash] could not be read (deleted from the Music
  /// app): the next sync downloads it.
  Future<void> forget(String contentHash) => (db.delete(_m)
        ..where((m) =>
            m.contentHash.equals(contentHash) & m.neverMatch.equals(false)))
      .go();

  /// "Download anyway": [trackId] is never matched again on this device;
  /// the next sync downloads its file.
  Future<void> downloadAnyway(String trackId) async {
    final t = await repo.trackById(trackId);
    if (t == null) return;
    await db.into(_m).insertOnConflictUpdate(
        DeviceLibraryMatchesCompanion.insert(
            trackId: trackId,
            contentHash: t.contentHash,
            persistentId: const Value(null),
            neverMatch: const Value(true),
            matchedAt: _now()));
  }
}
