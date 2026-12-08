import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  var n = 0;

  setUp(() {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('me'), deviceId: 'me');
  });
  tearDown(() => db.close());

  Future<Track> track(String title, {String album = 'Discovery', int? year}) =>
      repo.createTrack(NewTrack(
          contentHash: (++n).toRadixString(16).padLeft(64, '0'),
          title: title,
          artist: 'Daft Punk',
          album: album,
          year: year,
          fileExt: 'mp3',
          fileSize: 1));

  test('one song: sets, trims and clears; bumps only tagsHlc', () async {
    final t = await track('One More Time', year: 2001);
    final changed = await repo.editTags([t.id],
        const TagEdit(title: Value('  One More Time (Edit) '), year: Value(null), trackNo: Value(1)));
    expect(changed, 1);
    final u = (await repo.trackById(t.id))!;
    expect(u.title, 'One More Time (Edit)');
    expect(u.year, isNull);
    expect(u.trackNo, 1);
    expect(u.album, 'Discovery');
    expect(u.hlc, t.hlc);
    expect(u.tagsHlc, isNot(t.tagsHlc));
  });

  test('several songs: only present fields change; unchanged songs are skipped',
      () async {
    final a = await track('Aerodynamic', year: 2001);
    final b = await track('Digital Love', year: 2000);
    final c = await track('Voyager', album: 'Disco', year: 2001);
    final changed = await repo.editTags(
        [a.id, b.id, c.id], const TagEdit(album: Value('Discovery')));
    expect(changed, 1); // a and b already had it
    final all = [for (final x in [a, b, c]) (await repo.trackById(x.id))!];
    expect(all.map((t) => t.album), everyElement('Discovery'));
    expect(all.map((t) => t.year), [2001, 2000, 2001]);
    expect(all.map((t) => t.title), ['Aerodynamic', 'Digital Love', 'Voyager']);
    expect(all[0].tagsHlc, a.tagsHlc);
  });

  test('refuses an empty title and numbers out of range, changing nothing',
      () async {
    final t = await track('Too Long');
    for (final e in const [
      TagEdit(title: Value('   ')),
      TagEdit(year: Value(20001)),
      TagEdit(trackNo: Value(0)),
      TagEdit(discNo: Value(100)),
    ]) {
      expect(() => repo.editTags([t.id], e), throwsA(isA<TagEditException>()));
    }
    expect((await repo.trackById(t.id))!.title, 'Too Long');
  });

  test('an empty edit does nothing', () async {
    final t = await track('Crescendolls');
    expect(await repo.editTags([t.id], const TagEdit()), 0);
  });
}
