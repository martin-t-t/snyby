import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hashing.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/music_folder_scan.dart';
import 'package:snyby/library/tag_reader.dart';

/// The Windows music folder: the user's files are indexed in place, SnyBy's
/// own files go in it as Artist/Album/NN Title.ext, one index row per file.
void main() {
  late Directory tmp;
  late String music; // the music folder: library root
  late String elsewhere; // files to import from
  late AppDatabase db;
  late LibraryRepository repo;
  late ContentStore store;
  late Importer importer;
  late LibraryService lib;

  // Album folders like the user's, with non-ASCII names.
  const album = '[KSLA-0026] Kanon – Last Regrets／ Kaze no Tadoritsuku Basho';

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('music_folder');
    music = p.join(tmp.path, 'Music');
    elsewhere = p.join(tmp.path, 'Downloads');
    Directory(p.join(music, album)).createSync(recursive: true);
    Directory(elsewhere).createSync(recursive: true);
    File('test/fixtures/audio/tone.mp3')
        .copySync(p.join(music, album, 'Last Regrets.mp3'));
    File('test/fixtures/audio/tone.flac')
        .copySync(p.join(music, album, 'Kaze no Tadoritsuku Basho.flac'));
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    store = ContentStore(music, readable: true);
    importer = Importer(
        db: db, repo: repo, store: store, tags: MetadataTagReader());
    lib = LibraryService(db: db, repo: repo, store: store);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<List<LocalFile>> rows() => db.select(db.localFiles).get();

  /// A copy of the mp3 fixture with different content (another song).
  String variant(int i, {String? dir}) {
    final f = File(p.join(dir ?? elsewhere, 'song$i.mp3'));
    File('test/fixtures/audio/tone.mp3').copySync(f.path);
    f.writeAsBytesSync([i], mode: FileMode.append);
    return f.path;
  }

  Future<void> scan() => importer.importFolder(music).drain<void>();

  test('the music folder is scanned in place, subfolders and tags included',
      () async {
    final progress = await importer.importFolder(music).toList();
    expect(progress.last.total, 2);
    final files = await rows();
    expect(files, hasLength(2));
    expect(files.every((f) => f.source == 'external'), isTrue);
    expect(files.map((f) => f.path),
        contains(p.join(music, album, 'Last Regrets.mp3')));
    final tracks = await repo.watchTracks().first;
    expect(tracks.map((t) => t.artist).toSet(), {'Fixture Artist'});
    // Nothing moved, nothing added.
    expect(Directory(p.join(music, album)).listSync(), hasLength(2));
    expect(Directory(music).listSync(), hasLength(1));
  });

  test('an imported copy is named Artist/Album/NN Title and indexed once',
      () async {
    final r = await importer.importFile(variant(1));
    expect(r.status, ImportStatus.imported);
    final stored = (await rows()).single;
    expect(stored.source, 'store');
    expect(stored.path, 'Fixture Artist/Fixture Album/03 Tone.mp3');
    final abs = p.join(music, 'Fixture Artist', 'Fixture Album', '03 Tone.mp3');
    expect(File(abs).existsSync(), isTrue);
    expect(await lib.resolvePath(stored.contentHash), abs);

    // The scan sees SnyBy's file in the music folder and leaves it alone.
    await scan();
    final all = await rows();
    expect(all, hasLength(3));
    expect(all.where((f) => f.contentHash == stored.contentHash), hasLength(1));
    // Indexing it by hand as the user's file is refused too.
    final again = await importer.importFile(abs, mode: ImportMode.reference);
    expect(again.status, ImportStatus.skipped);
    expect(await rows(), hasLength(3));
  });

  test('a second copy of the same content is not written again', () async {
    final src = variant(1);
    await importer.importFile(src);
    final again = await importer.importFile(src);
    expect(again.status, ImportStatus.duplicate);
    expect(await rows(), hasLength(1));
    expect(
        Directory(p.join(music, 'Fixture Artist', 'Fixture Album'))
            .listSync(),
        hasLength(1));
  });

  test("the user's file at that name is never overwritten", () async {
    final dir = Directory(p.join(music, 'Fixture Artist', 'Fixture Album'))
      ..createSync(recursive: true);
    final named =
        File(variant(9, dir: dir.path)).renameSync(p.join(dir.path, '03 Tone.mp3'));
    final before = named.readAsBytesSync();

    final r = await importer.importFile(variant(1));
    expect(r.status, ImportStatus.imported);
    final stored = (await rows()).single;
    expect(stored.path, 'Fixture Artist/Fixture Album/03 Tone (2).mp3');
    expect(named.readAsBytesSync(), before);

    // Both are indexed, each once: the user's file as theirs.
    await scan();
    final all = await rows();
    expect(all.where((f) => f.source == 'store'), hasLength(1));
    expect(all.where((f) => f.path == named.path).single.source, 'external');
  });

  test('deleting songs: SnyBy files go with their empty folders, user files '
      'stay', () async {
    final r = await importer.importFile(variant(1));
    await scan();
    final stored = (await rows()).firstWhere((f) => f.source == 'store');
    final storedFile = File(store.resolveRelative(stored.path));

    await lib.deleteTrack(r.trackId!);
    expect(storedFile.existsSync(), isFalse);
    expect(Directory(p.join(music, 'Fixture Artist')).existsSync(), isFalse);
    expect(Directory(music).existsSync(), isTrue);

    final user = (await rows()).firstWhere(
        (f) => f.path == p.join(music, album, 'Last Regrets.mp3'));
    final t = (await repo.watchTracks().first)
        .firstWhere((t) => t.contentHash == user.contentHash);
    await lib.deleteTrack(t.id);
    expect(File(user.path).existsSync(), isTrue); // only hidden
    final after = (await rows()).firstWhere((f) => f.path == user.path);
    expect(after.excluded, isTrue);
  });

  test('rescan: new, changed and removed files', () async {
    await scan();
    File(p.join(music, album, 'Last Regrets.mp3')).deleteSync();
    final added = Directory(p.join(music, 'New album'))..createSync();
    variant(2, dir: added.path);
    final progress = await importer.importFolder(music).toList();
    expect(progress.last.total, 1); // only the new file was read
    final all = await rows();
    expect(
        all.firstWhere((f) => f.path.endsWith('Last Regrets.mp3')).missing,
        isTrue);
    expect(all.where((f) => p.isWithin(added.path, f.path)), hasLength(1));
  });

  test('a replaced file takes the plain name once the old one is gone',
      () async {
    final r = await importer.importFile(variant(1));
    final path = p.join(music, 'Fixture Artist', 'Fixture Album', '03 Tone.mp3');
    final before = File(path).readAsBytesSync();
    final replacement = variant(2);
    final newHash = await sha256File(replacement);
    final t = await importer.replaceFile(r.trackId!, replacement);
    expect(t.contentHash, newHash);
    final stored = (await rows()).single;
    expect(stored.contentHash, newHash);
    expect(stored.path, 'Fixture Artist/Fixture Album/03 Tone.mp3');
    expect(File(path).readAsBytesSync(), isNot(before));
    expect(
        Directory(p.join(music, 'Fixture Artist', 'Fixture Album'))
            .listSync(),
        hasLength(1));
  });

  test('MusicFolderScan reports progress and runs one scan at a time',
      () async {
    final scanner = MusicFolderScan(importer, music);
    final states = <MusicScanState>[];
    scanner.state.addListener(() => states.add(scanner.state.value));
    final a = scanner.run();
    final b = scanner.run();
    await Future.wait([a, b]);
    expect(states.first.running, isTrue);
    expect(states.last.running, isFalse);
    expect(states.last.progress!.processed, 2);
    expect(await rows(), hasLength(2));
  });

  test('a download is moved into the music folder by its tags', () async {
    final src = variant(3);
    final r = await importer.importFile(src,
        origin: ImportOrigin.userImport, moveIntoStore: true);
    expect(r.status, ImportStatus.imported);
    expect(File(src).existsSync(), isFalse);
    expect((await rows()).single.path,
        'Fixture Artist/Fixture Album/03 Tone.mp3');
  });
}
