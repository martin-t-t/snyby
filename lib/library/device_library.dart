import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import 'device_music_library.dart';
import 'song_matcher.dart';

final _log = Logger('device_library');

/// "Use songs already on this iPhone" (or "this device", Android) (a device pref): on unless turned off.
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

/// Phones only: a track this device has no file of, whose song is already
/// in the phone's own music ([DeviceMusicLibrary]), plays from there instead of being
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

  /// Told the content hashes of the tracks just found in the Music library
  /// (their covers come from there: see [artwork]).
  void Function(List<String> contentHashes)? onMatched;

  $DeviceLibraryMatchesTable get _m => db.deviceLibraryMatches;

  /// The Music library as last listed, and its [DeviceMusicLibrary.
  /// lastModified] then: listed again only when that moved (or on start,
  /// or when the setting is turned on).
  SongIndex? _index;
  int? _indexStamp;

  Future<bool> enabled() async =>
      await repo.pref(kUseDeviceLibraryKey) != 'false';

  /// Turns the setting on (asking for the Music library the first time)
  /// or off (every match dropped: the next sync downloads those songs).
  /// Returns the access SnyBy has.
  Future<MusicAccess> setEnabled(bool on) async {
    await repo.setPref(kUseDeviceLibraryKey, on ? 'true' : 'false');
    _index = null;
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
  /// tags no longer agree, or whose track got a better file (that one is
  /// downloaded; tags written into the file keep the match, see
  /// [_dropStale]); then finds the tracks with no file here that the Music
  /// library has. Turned off or without access, drops them all (songs are
  /// downloaded as before). Runs once at a time; a call during a run
  /// shares it.
  Future<DeviceLibraryRun> reconcile() =>
      _running ??= _reconcile().whenComplete(() => _running = null);

  Future<DeviceLibraryRun> _reconcile() async {
    final run = DeviceLibraryRun()..dropped = await _dropStale();
    if (!await enabled()) {
      run.dropped += await _dropAll();
      return run;
    }
    final live = await _live();
    var unmatched = await _unmatched();
    // Nothing to check nor to find: the Music library is not read (nor
    // asked for).
    if (live.isEmpty && unmatched.isEmpty) return run;
    if (await ensureAccess() != MusicAccess.allowed) {
      _index = null;
      run.dropped += await _dropAll();
      return run;
    }
    final index = await _songIndex();
    // Unreadable: kept as they are, checked again at the next sync.
    if (index == null) return run;
    final gone = <String>[];
    for (final (m, t) in live) {
      final s = index.byId(m.persistentId!);
      if (s == null || !sameSong(factsOf(t), s)) gone.add(m.trackId);
    }
    if (gone.isNotEmpty) {
      run.dropped += await (db.delete(_m)
            ..where((m) => m.trackId.isIn(gone) & m.neverMatch.equals(false)))
          .go();
      // The same song may be there under another id (Android: its file
      // was tagged again or moved): found again now, not downloaded.
      unmatched = await _unmatched();
    }
    final now = _now();
    final found = [
      for (final t in unmatched)
        if (index.find(factsOf(t)) case final s?)
          DeviceLibraryMatchesCompanion.insert(
              trackId: t.id,
              contentHash: t.contentHash,
              persistentId: Value(s.persistentId),
              fileExt: Value(t.fileExt),
              durationMs: Value(t.durationMs),
              matchedAt: now),
    ];
    if (found.isNotEmpty) {
      await db.batch((b) =>
          b.insertAll(_m, found, mode: InsertMode.insertOrIgnore));
      try {
        onMatched?.call([for (final f in found) f.contentHash.value]);
      } on Object catch (e) {
        _log.info('covers of matched songs not filled: $e');
      }
    }
    run.matched = found.length;
    if (run.matched > 0 || run.dropped > 0) _log.info('$run');
    return run;
  }

  /// The Music library, listed again only when it changed.
  Future<SongIndex?> _songIndex() async {
    int? stamp;
    try {
      stamp = await music.lastModified();
    } on Object catch (e) {
      _log.fine('could not read when the Music library changed: $e');
    }
    final cached = _index;
    if (cached != null && stamp != null && stamp == _indexStamp) {
      return cached;
    }
    try {
      final index = SongIndex(await music.songs());
      _index = index;
      _indexStamp = stamp;
      return index;
    } on Object catch (e) {
      _log.warning('could not read the Music library: $e');
      return null;
    }
  }

  static SongFacts factsOf(Track t) => SongFacts(
        title: t.title,
        artist: t.artist,
        album: t.album,
        albumArtist: t.albumArtist,
        trackNo: t.trackNo,
        durationMs: t.durationMs,
      );

  /// Brings each row in line with its track. Gone (deleted): dropped. A
  /// file of its own here: the match dropped. A new file with the same
  /// audio (same format, length within [kMatchDurationSlackMs]: tags
  /// written into it on the PC): the match kept, checked against the song
  /// like any other. Another file (a better one, another format or
  /// length): the match dropped and the file downloaded, the row kept with
  /// no song so the old song does not come back while that file stays.
  /// Returns the matches dropped.
  Future<int> _dropStale() async {
    final rows = await (db.select(_m)
          ..where((m) => m.neverMatch.equals(false)))
        .get();
    if (rows.isEmpty) return 0;
    final tracks = await repo.tracksByIds(rows.map((r) => r.trackId));
    final haveFile = {
      for (final r in await db
          .customSelect(
              'SELECT DISTINCT content_hash FROM local_files '
              'WHERE excluded = 0',
              readsFrom: {db.localFiles})
          .get())
        r.read<String>('content_hash'),
    };
    var dropped = 0;
    await db.transaction(() async {
      for (final r in rows) {
        final t = tracks[r.trackId];
        final matched = r.persistentId != null;
        final row = _m.trackId.equals(r.trackId);
        if (t == null ||
            t.deleted ||
            (matched && haveFile.contains(t.contentHash))) {
          await (db.delete(_m)..where((_) => row)).go();
          if (matched) dropped++;
          continue;
        }
        if (t.contentHash == r.contentHash) continue;
        final sameAudio =
            r.fileExt.toLowerCase() == t.fileExt.toLowerCase() &&
                (r.durationMs - t.durationMs).abs() <= kMatchDurationSlackMs;
        await (db.update(_m)..where((_) => row)).write(
            DeviceLibraryMatchesCompanion(
          contentHash: Value(t.contentHash),
          fileExt: Value(t.fileExt),
          durationMs: Value(t.durationMs),
          persistentId:
              matched && sameAudio ? const Value.absent() : const Value(null),
        ));
        if (matched && !sameAudio) dropped++;
      }
    });
    return dropped;
  }

  /// Every match (not the rows of replaced files, nor "Download anyway").
  Future<int> _dropAll() => (db.delete(_m)
        ..where(
            (m) => m.neverMatch.equals(false) & m.persistentId.isNotNull()))
      .go();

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
  JoinedSelectStatement<HasResultSet, dynamic> _liveQuery(
      [Expression<bool>? and]) {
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
  Future<Map<String, String>> songsFor(Iterable<String> hashes) async => {
        for (final MapEntry(:key, :value) in (await matchesFor(hashes)).entries)
          key: value.persistentId,
      };

  /// [songsFor], with the format of the track when it was matched (its
  /// file extension, `mp3`; may be empty).
  Future<Map<String, ({String persistentId, String fileExt})>> matchesFor(
      Iterable<String> hashes) async {
    final all = hashes.toSet().toList();
    final out = <String, ({String persistentId, String fileExt})>{};
    const chunk = 500;
    for (var i = 0; i < all.length; i += chunk) {
      final part =
          all.sublist(i, i + chunk > all.length ? all.length : i + chunk);
      final q = _liveQuery(_m.contentHash.isIn(part));
      for (final r in await q.get()) {
        final m = r.readTable(_m);
        out[m.contentHash] =
            (persistentId: m.persistentId!, fileExt: m.fileExt);
      }
    }
    return out;
  }

  /// The Music library's artwork of the song [contentHash] plays from
  /// there (JPEG, at most [maxSize] px), or null: not matched, or no
  /// artwork.
  Future<Uint8List?> artwork(String contentHash, {int maxSize = 512}) async {
    try {
      final id = (await songsFor([contentHash]))[contentHash];
      if (id == null) return null;
      final b = await music.artwork(id, maxSize: maxSize);
      return b == null || b.isEmpty ? null : b;
    } on Object catch (e) {
      _log.fine('no Music library artwork for $contentHash: $e');
      return null;
    }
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
