import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';

void main() {
  late AppDatabase db;
  late LibraryRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a');
  });
  tearDown(() => db.close());

  Future<void> file(String path, String hash, int size,
          {bool missing = false, bool excluded = false}) =>
      db.into(db.localFiles).insert(LocalFilesCompanion.insert(
          path: path,
          contentHash: hash,
          source: 'store',
          size: size,
          mtime: 0,
          missing: Value(missing),
          excluded: Value(excluded)));

  test('the library and this device are measured apart', () async {
    expect((await repo.watchLibrarySize().first).library, 0);

    await repo.debugBulkInsertTracks(3); // 1000 bytes each
    await file('a.mp3', 'h1', 400);
    // The same file in two places counts once.
    await file('b/a.mp3', 'h1', 400);
    await file('c.mp3', 'h2', 300);
    // Gone or deleted files are not on the device any more.
    await file('d.mp3', 'h3', 5000, missing: true);
    await file('e.mp3', 'h4', 5000, excluded: true);

    final size = await repo.watchLibrarySize().first;
    expect(size.library, 3000);
    expect(size.onDevice, 700);
  });
}
