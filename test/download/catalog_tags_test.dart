import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/download_queue.dart';

void main() {
  late AppDatabase db;
  late LibraryRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('pc'), deviceId: 'pc');
  });
  tearDown(() => db.close());

  Future<Track> track(int i, {String title = 'tagged', String artist = ''}) =>
      repo.createTrack(NewTrack(
          contentHash: sha256.convert([i]).toString(),
          title: title,
          artist: artist,
          fileExt: 'opus',
          fileSize: 1));

  Future<WantedSong> wanted(String trackId) async {
    final w = await repo.addWanted(const NewWanted(
        sourceKey: 'ytm:aaaaaaaaaaa',
        title: 'Sonny Boy Rhapsody',
        artist: 'toe',
        album: 'NOW I SEE THE LIGHT',
        durationMs: 263000));
    await repo.resolveWanted(w.id, trackId);
    return (await repo.wantedById(w.id))!;
  }

  test('a download whose tags were not read gets the catalog data',
      () async {
    final t = await track(1);
    final w = await wanted(t.id);
    await applyCatalogTags(repo, t.id, w);
    final fixed = (await repo.trackById(t.id))!;
    expect(fixed.title, 'Sonny Boy Rhapsody');
    expect(fixed.artist, 'toe');
    expect(fixed.album, 'NOW I SEE THE LIGHT');
    expect(fixed.durationMs, 263000);
  });

  test("a download whose tags came through is left alone on the PC",
      () async {
    final t = await track(2, title: 'Sonny Boy (Remastered)', artist: 'toe');
    final w = await wanted(t.id);
    await applyCatalogTags(repo, t.id, w);
    expect((await repo.trackById(t.id))!.title, 'Sonny Boy (Remastered)');

    // The iPhone always uses the catalog's tags.
    await applyCatalogTags(repo, t.id, w, force: true);
    expect((await repo.trackById(t.id))!.title, 'Sonny Boy Rhapsody');
  });

  test('nothing to change writes nothing', () async {
    final t = await track(3, title: 'Sonny Boy Rhapsody', artist: 'toe');
    final w = await wanted(t.id);
    await applyCatalogTags(repo, t.id, w);
    final before = (await repo.trackById(t.id))!;
    await applyCatalogTags(repo, t.id, w);
    final after = (await repo.trackById(t.id))!;
    expect(after.tagsHlc, before.tagsHlc);
    expect(after.hlc, before.hlc);
  });
}
