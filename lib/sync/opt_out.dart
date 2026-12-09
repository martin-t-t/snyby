import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import '../library/content_store.dart';

/// Which music this device keeps a copy of (decision D3). Local preferences
/// in `device_prefs`, never synced.
///
/// With "Keep a full copy of all music" on (the default) every live track is
/// kept. With it off, a track is not kept when every live playlist that
/// contains it is opted out on this device; tracks in no playlist are kept.
class OptOut {
  OptOut(this.db, this.repo);

  final AppDatabase db;
  final LibraryRepository repo;

  static const _fullCopyKey = 'keep_full_copy';
  static const _optedOutKey = 'opted_out_playlists';

  Future<bool> keepFullCopy() async => await repo.pref(_fullCopyKey) != 'false';

  Future<void> setKeepFullCopy(bool keep) =>
      repo.setPref(_fullCopyKey, keep ? 'true' : 'false');

  Future<Set<String>> optedOutPlaylists() async {
    final raw = await repo.pref(_optedOutKey);
    return raw == null
        ? {}
        : (jsonDecode(raw) as List<dynamic>).cast<String>().toSet();
  }

  /// "Don't keep on this device" ([keep] false) for one playlist.
  Future<void> setPlaylistKept(String playlistId, bool keep) async {
    final ids = await optedOutPlaylists();
    if (keep) {
      ids.remove(playlistId);
    } else {
      ids.add(playlistId);
    }
    await repo.setPref(_optedOutKey, jsonEncode(ids.toList()..sort()));
  }

  /// Ids of live tracks this device does not keep.
  Future<Set<String>> unwantedTrackIds() async {
    if (await keepFullCopy()) return {};
    final optedOut = await optedOutPlaylists();
    if (optedOut.isEmpty) return {};
    final rows = await db.customSelect(
      'SELECT t.id AS track_id, i.playlist_id FROM playlist_items i '
      'JOIN playlists p ON p.id = i.playlist_id '
      'LEFT JOIN wanted_songs w ON w.id = i.wanted_id '
      'JOIN tracks t ON t.id = COALESCE(w.resolved_track_id, i.track_id) '
      'WHERE i.deleted = 0 AND p.deleted = 0 AND t.deleted = 0',
      readsFrom: {db.playlistItems, db.playlists, db.tracks, db.wantedSongs},
    ).get();
    final inKept = <String>{};
    final inOptedOut = <String>{};
    for (final r in rows) {
      final track = r.read<String>('track_id');
      if (optedOut.contains(r.read<String>('playlist_id'))) {
        inOptedOut.add(track);
      } else {
        inKept.add(track);
      }
    }
    return inOptedOut.difference(inKept);
  }

  /// Whether this device keeps the song a wanted song will become (M3b,
  /// decision D6): the same rule as [unwantedTrackIds], on the playlists
  /// that wait for it.
  Future<bool> keepsWanted(String wantedId) async {
    if (await keepFullCopy()) return true;
    final optedOut = await optedOutPlaylists();
    if (optedOut.isEmpty) return true;
    final rows = await db.customSelect(
      'SELECT i.playlist_id FROM playlist_items i '
      'JOIN playlists p ON p.id = i.playlist_id '
      'WHERE i.deleted = 0 AND p.deleted = 0 AND i.wanted_id = ?',
      variables: [Variable.withString(wantedId)],
      readsFrom: {db.playlistItems, db.playlists},
    ).get();
    if (rows.isEmpty) return true; // library only: kept
    return rows.any((r) => !optedOut.contains(r.read<String>('playlist_id')));
  }

  /// Unwanted tracks that still have a copy in this device's store: what
  /// [removeUnwanted] would delete. Shown to the user for confirmation.
  Future<List<Track>> removableTracks() async {
    final ids = await unwantedTrackIds();
    if (ids.isEmpty) return [];
    final stored = await db.customSelect(
      "SELECT DISTINCT content_hash FROM local_files WHERE source = 'store'",
      readsFrom: {db.localFiles},
    ).get();
    final hashes = {for (final r in stored) r.read<String>('content_hash')};
    final tracks = await db.select(db.tracks).get();
    return [
      for (final t in tracks)
        if (ids.contains(t.id) && hashes.contains(t.contentHash)) t,
    ];
  }

  /// Deletes the store copies of [removableTracks] (after the user
  /// confirmed). Files in referenced folders are never touched. The tracks
  /// stay in the library and come back if the setting changes.
  ///
  /// A copy is deleted only when [heldElsewhere] confirms another device has
  /// the file: it may be the only one (an import that never synced). Those
  /// are kept, and counted in `kept`.
  Future<({int removed, int kept})> removeUnwanted(ContentStore store,
      {required Future<bool> Function(String hash) heldElsewhere}) async {
    var removed = 0, kept = 0;
    for (final t in await removableTracks()) {
      if (!await heldElsewhere(t.contentHash)) {
        kept++;
        continue;
      }
      final rows = await (db.select(db.localFiles)
            ..where((f) =>
                f.contentHash.equals(t.contentHash) & f.source.equals('store')))
          .get();
      var all = true;
      for (final r in rows) {
        try {
          await store.removeRelative(r.path);
        } on Object catch (_) {
          all = false; // open elsewhere: tried again next time
          continue;
        }
        await (db.delete(db.localFiles)..where((f) => f.path.equals(r.path)))
            .go();
      }
      if (all) removed++;
    }
    return (removed: removed, kept: kept);
  }
}
