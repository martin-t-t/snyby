import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/sync/file_sync.dart';
import 'package:snyby/sync/opt_out.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late ContentStore store;
  late OptOut optOut;
  late FileSync files;

  String hashOf(int i) => sha256.convert([i]).toString();
  Future<Track> track(int i) => repo.createTrack(NewTrack(
      contentHash: hashOf(i), title: 'T$i', fileExt: 'mp3', fileSize: 1));

  /// Gives track [i] a copy in the store (file + row).
  Future<void> stored(int i) async {
    final path = store.objectPath(hashOf(i), 'mp3');
    await Directory(p.dirname(path)).create(recursive: true);
    await File(path).writeAsBytes([i]);
    await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
        path: store.relativeObjectPath(hashOf(i), 'mp3'),
        contentHash: hashOf(i),
        source: 'store',
        size: 1,
        mtime: 0,
        missing: const Value(false)));
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_opt_');
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a');
    store = ContentStore(p.join(tmp.path, 'lib'));
    optOut = OptOut(db, repo);
    files = FileSync(db: db, store: store, optOut: optOut);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// t0: only in "Workout" (opted out)
  /// t1: in "Workout" and "Favourites" (kept)
  /// t2: in no playlist
  /// t3: was in "Workout", item removed
  /// t4: only in "Old", a deleted playlist that was opted out
  Future<List<Track>> library() async {
    final t = [for (var i = 0; i < 5; i++) await track(i)];
    final workout = await repo.createPlaylist('Workout');
    final favourites = await repo.createPlaylist('Favourites');
    final old = await repo.createPlaylist('Old');
    await repo.addToPlaylist(workout.id, t[0].id);
    await repo.addToPlaylist(workout.id, t[1].id);
    await repo.addToPlaylist(favourites.id, t[1].id);
    final item = await repo.addToPlaylist(workout.id, t[3].id);
    await repo.removePlaylistItem(item.id);
    await repo.addToPlaylist(old.id, t[4].id);
    await optOut.setPlaylistKept(workout.id, false);
    await optOut.setPlaylistKept(old.id, false);
    await repo.deletePlaylist(old.id);
    return t;
  }

  test('with a full copy (the default) everything is kept', () async {
    await library();
    expect(await optOut.keepFullCopy(), isTrue);
    expect(await optOut.unwantedTrackIds(), isEmpty);
    expect(await files.wanted(), hasLength(5));
  });

  test('without a full copy, only tracks in opted-out playlists only go',
      () async {
    final t = await library();
    await optOut.setKeepFullCopy(false);
    expect(await optOut.unwantedTrackIds(), {t[0].id});
    final wanted = (await files.wanted()).map((w) => w.hash).toSet();
    expect(wanted, {hashOf(1), hashOf(2), hashOf(3), hashOf(4)});
  });

  test('keeping a playlist again brings its tracks back', () async {
    final t = await library();
    await optOut.setKeepFullCopy(false);
    final workout = (await db.select(db.playlists).get())
        .firstWhere((pl) => pl.name == 'Workout');
    await optOut.setPlaylistKept(workout.id, true);
    expect(await optOut.unwantedTrackIds(), isEmpty);
    expect((await files.wanted()).map((w) => w.hash), contains(hashOf(0)));
    expect(t, hasLength(5));
  });

  test('local files go only when confirmed, and only store copies',
      () async {
    final t = await library();
    await stored(0);
    await stored(1);
    // t0 also lives in a referenced folder (Windows): never deleted.
    final ext = File(p.join(tmp.path, 'music', 'zero.mp3'));
    await ext.parent.create(recursive: true);
    await ext.writeAsBytes([0]);
    await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
        path: ext.path,
        contentHash: hashOf(0),
        source: 'external',
        size: 1,
        mtime: 0));

    await optOut.setKeepFullCopy(false);
    // Changing the setting deletes nothing by itself.
    expect(await File(store.objectPath(hashOf(0), 'mp3')).exists(), isTrue);
    expect((await optOut.removableTracks()).map((x) => x.id), [t[0].id]);

    // Nobody else has it: kept.
    expect(await optOut.removeUnwanted(store, heldElsewhere: (_) async => false),
        (removed: 0, kept: 1));
    expect(await File(store.objectPath(hashOf(0), 'mp3')).exists(), isTrue);

    final asked = <String>[];
    expect(
        await optOut.removeUnwanted(store,
            heldElsewhere: (h) async {
              asked.add(h);
              return true;
            }),
        (removed: 1, kept: 0));
    expect(asked, [hashOf(0)]);
    expect(await File(store.objectPath(hashOf(0), 'mp3')).exists(), isFalse);
    expect(await File(store.objectPath(hashOf(1), 'mp3')).exists(), isTrue);
    expect(await ext.exists(), isTrue);
    final rows = await db.select(db.localFiles).get();
    expect(rows.where((r) => r.contentHash == hashOf(0)).single.source,
        'external');
    // The track itself stays in the library.
    expect((await repo.trackById(t[0].id))!.deleted, isFalse);
    expect(await optOut.removableTracks(), isEmpty);
  });

  test('a removed copy is downloaded again once kept again', () async {
    final t = await library();
    await stored(0);
    await optOut.setKeepFullCopy(false);
    await optOut.removeUnwanted(store, heldElsewhere: (_) async => true);
    expect((await files.wanted()).map((w) => w.hash), isNot(contains(hashOf(0))));
    await optOut.setKeepFullCopy(true);
    expect((await files.wanted()).map((w) => w.hash), contains(hashOf(0)));
    expect(t.first.id, isNotEmpty);
  });

  test('preferences are local: nothing to sync', () async {
    await optOut.setKeepFullCopy(false);
    await optOut.setPlaylistKept('some-playlist', false);
    expect(await db.select(db.changes).get(), isEmpty);
    expect(await optOut.optedOutPlaylists(), {'some-playlist'});
  });

  test('keepsWanted: what the iPhone downloads for itself (D6)', () async {
    final kept = await repo.createPlaylist('Kept');
    final out = await repo.createPlaylist('Out');
    Future<WantedSong> want(String id) => repo.addWanted(
        NewWanted(sourceKey: 'ytm:${id.padRight(11, '_')}', title: id));
    final inOut = await want('inOut');
    final inBoth = await want('inBoth');
    final alone = await want('alone');
    await repo.addWantedToPlaylist(out.id, inOut.id);
    await repo.addWantedToPlaylist(out.id, inBoth.id);
    await repo.addWantedToPlaylist(kept.id, inBoth.id);

    // Full copy on (the default): everything.
    expect(await optOut.keepsWanted(inOut.id), isTrue);

    await optOut.setKeepFullCopy(false);
    await optOut.setPlaylistKept(out.id, false);
    expect(await optOut.keepsWanted(inOut.id), isFalse);
    expect(await optOut.keepsWanted(inBoth.id), isTrue);
    expect(await optOut.keepsWanted(alone.id), isTrue);
  });
}
