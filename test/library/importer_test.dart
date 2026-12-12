import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hashing.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/tag_reader.dart';

void main() {
  late Directory tmp;
  late String music;
  late AppDatabase db;
  late LibraryRepository repo;
  late ContentStore store;
  late Importer importer;
  late LibraryService lib;
  var hashCalls = 0;

  Future<String> countingHasher(String path) {
    hashCalls++;
    return sha256File(path);
  }

  setUp(() async {
    hashCalls = 0;
    tmp = await Directory.systemTemp.createTemp('imp');
    music = p.join(tmp.path, 'music');
    Directory(p.join(music, 'sub')).createSync(recursive: true);
    File('test/fixtures/audio/tone.mp3').copySync(p.join(music, 'a.mp3'));
    File('test/fixtures/audio/tone.flac').copySync(p.join(music, 'sub', 'b.flac'));
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    store = ContentStore(p.join(tmp.path, 'lib'));
    importer = Importer(
        db: db, repo: repo, store: store, tags: MetadataTagReader(), hasher: countingHasher);
    lib = LibraryService(db: db, repo: repo, store: store);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<List<LocalFile>> localFiles() => db.select(db.localFiles).get();

  test('copy import: track with tags, relative store path, resolvable', () async {
    final r = await importer.importFile(p.join(music, 'a.mp3'));
    expect(r.status, ImportStatus.imported);
    final t = (await repo.trackById(r.trackId!))!;
    expect(t.title, 'Tone');
    final lf = (await localFiles()).single;
    expect(lf.source, 'store');
    expect(p.isAbsolute(lf.path), isFalse);
    expect(lf.path, startsWith('objects/'));
    final abs = await lib.resolvePath(t.contentHash);
    expect(abs, isNotNull);
    expect(p.isWithin(store.root, abs!), isTrue);
  });

  test('reference import: no copy, absolute external path', () async {
    final src = p.join(music, 'a.mp3');
    final r = await importer.importFile(src, mode: ImportMode.reference);
    expect(r.status, ImportStatus.imported);
    final lf = (await localFiles()).single;
    expect(lf.source, 'external');
    expect(lf.path, src);
    expect(Directory(store.root).existsSync(), isFalse);
  });

  test('case-insensitive paths (Windows): one row per file, its spelling kept',
      () async {
    final ci = Importer(
        db: db,
        repo: repo,
        store: store,
        tags: MetadataTagReader(),
        caseInsensitivePaths: true);
    final src = p.join(music, 'a.mp3');
    await ci.importFile(src, mode: ImportMode.reference);
    // Indexed once as `MUSIC/A.MP3` (the same file on Windows).
    final stored = p.join(tmp.path, 'MUSIC', 'A.MP3');
    await (db.update(db.localFiles)..where((f) => f.path.equals(src)))
        .write(LocalFilesCompanion(path: Value(stored)));
    final r = await ci.importFile(src, mode: ImportMode.reference);
    expect(r.status, ImportStatus.duplicate);
    final rows = await localFiles();
    expect(rows.map((f) => f.path), [stored]);

    // Case-sensitive (iPhone, Linux): two files, two rows.
    await importer.importFile(src, mode: ImportMode.reference);
    expect(await localFiles(), hasLength(2));
  });

  test('same content at two paths: one track, two index rows', () async {
    File(p.join(music, 'a.mp3')).copySync(p.join(music, 'a-copy.mp3'));
    await importer.importFile(p.join(music, 'a.mp3'), mode: ImportMode.reference);
    final r = await importer.importFile(p.join(music, 'a-copy.mp3'),
        mode: ImportMode.reference);
    expect(r.status, ImportStatus.duplicate);
    expect(await repo.watchTracks().first, hasLength(1));
    expect(await localFiles(), hasLength(2));
  });

  test('empty, missing and non-audio files fail without writing', () async {
    final empty = File(p.join(music, 'empty.mp3'))..writeAsBytesSync([]);
    expect((await importer.importFile(empty.path)).status, ImportStatus.failed);
    expect((await importer.importFile(p.join(music, 'nope.mp3'))).status,
        ImportStatus.failed);
    final txt = File(p.join(music, 'x.txt'))..writeAsStringSync('x');
    expect((await importer.importFile(txt.path)).status, ImportStatus.failed);
    expect(await repo.watchTracks().first, isEmpty);
    expect(await localFiles(), isEmpty);
  });

  test('createTrack failure after copy removes the copied object', () async {
    final failing = Importer(
        db: db, repo: repo, store: store, tags: _ThrowingTags(), hasher: countingHasher);
    final r = await failing.importFile(p.join(music, 'a.mp3'));
    expect(r.status, ImportStatus.failed);
    final objects = Directory(p.join(store.root, 'objects'));
    expect(
        objects.existsSync() ? objects.listSync(recursive: true).whereType<File>() : [],
        isEmpty);
    expect(await localFiles(), isEmpty);
  });

  test('folder import: progress, max 4 concurrent hashes, incremental rescan', () async {
    for (var i = 0; i < 10; i++) {
      File('test/fixtures/audio/tone.mp3')
          .copySync(p.join(music, 'n$i.mp3'));
      // Make each file's content unique.
      File(p.join(music, 'n$i.mp3')).writeAsBytesSync([i], mode: FileMode.append);
    }
    var inFlight = 0, maxInFlight = 0;
    final gated = Importer(
      db: db,
      repo: repo,
      store: store,
      tags: MetadataTagReader(),
      hasher: (path) async {
        inFlight++;
        maxInFlight = inFlight > maxInFlight ? inFlight : maxInFlight;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final h = await sha256File(path);
        inFlight--;
        return h;
      },
    );
    final progress = await gated.importFolder(music).toList();
    expect(progress.last.processed, 12);
    expect(progress.last.total, 12);
    expect(maxInFlight, 4);
    expect(await repo.watchTracks().first, hasLength(12));

    hashCalls = 0;
    final again = await importer.importFolder(music).toList();
    expect(again.last.total, 0);
    expect(hashCalls, 0);
  });

  test('missing files and unplugged roots are marked missing, not deleted', () async {
    await importer.importFolder(music).toList();
    File(p.join(music, 'a.mp3')).deleteSync();
    await importer.importFolder(music).toList();
    final rows = {for (final f in await localFiles()) p.basename(f.path): f};
    expect(rows['a.mp3']!.missing, isTrue);
    expect(rows['b.flac']!.missing, isFalse);
    Directory(music).deleteSync(recursive: true);
    await importer.importFolder(music).toList();
    expect((await localFiles()).every((f) => f.missing), isTrue);
    expect(await repo.watchTracks().first, hasLength(2));
  });

  test('ARCH-13: rescan never revives a deleted track', () async {
    await importer.importFolder(music).toList();
    final a = (await repo.watchTracks().first).firstWhere(
        (t) => t.fileExt == 'mp3');
    await lib.deleteTrack(a.id);
    expect(File(p.join(music, 'a.mp3')).existsSync(), isTrue); // never deleted
    hashCalls = 0;
    await importer.importFolder(music).toList();
    expect((await repo.trackById(a.id))!.deleted, isTrue);
    expect(hashCalls, 0);
    // Same content at a NEW path found by rescan: skipped, still deleted.
    File(p.join(music, 'a.mp3')).copySync(p.join(music, 'moved.mp3'));
    final res = await importer.importFolder(music).toList();
    expect(res.last.last!.status, ImportStatus.skipped);
    expect((await repo.trackById(a.id))!.deleted, isTrue);
  });

  test('user re-import revives a deleted track and makes it playable', () async {
    final src = p.join(music, 'a.mp3');
    final r = await importer.importFile(src, mode: ImportMode.reference);
    await lib.deleteTrack(r.trackId!);
    expect(await lib.resolvePath((await repo.trackById(r.trackId!))!.contentHash),
        isNull);
    final again = await importer.importFile(src,
        mode: ImportMode.reference, origin: ImportOrigin.userImport);
    expect(again.status, ImportStatus.revived);
    final t = (await repo.trackById(r.trackId!))!;
    expect(t.deleted, isFalse);
    expect(await lib.resolvePath(t.contentHash), src);
  });

  test('deleting a store track removes the object and its index row', () async {
    final r = await importer.importFile(p.join(music, 'a.mp3'));
    final t = (await repo.trackById(r.trackId!))!;
    final obj = store.objectPath(t.contentHash, t.fileExt);
    expect(File(obj).existsSync(), isTrue);
    await lib.deleteTrack(t.id);
    expect(File(obj).existsSync(), isFalse);
    expect(await localFiles(), isEmpty);
  });

  test('inbox: moved files keep their tags', () async {
    final inbox = Directory(p.join(tmp.path, 'lib', 'Inbox'))..createSync(recursive: true);
    File(p.join(music, 'a.mp3')).copySync(p.join(inbox.path, 'a.mp3'));
    final r = (await importer.scanInbox(inbox.path)).single;
    expect(r.status, ImportStatus.imported);
    final t = (await repo.trackById(r.trackId!))!;
    expect(t.title, 'Tone'); // from the tags, not the file name
    expect(t.durationMs, greaterThan(0));
  });

  test('inbox: files are moved into the store and may revive deleted tracks', () async {
    final inbox = Directory(p.join(tmp.path, 'lib', 'Inbox'))..createSync(recursive: true);
    final first = await importer.importFile(p.join(music, 'a.mp3'));
    await lib.deleteTrack(first.trackId!);
    File(p.join(music, 'a.mp3')).copySync(p.join(inbox.path, 'a.mp3'));
    final results = await importer.scanInbox(inbox.path);
    expect(results.single.status, ImportStatus.revived);
    expect(inbox.listSync(), isEmpty);
    final t = (await repo.trackById(first.trackId!))!;
    expect(await lib.resolvePath(t.contentHash), isNotNull);
  });

  group('library folder with readable names (Windows)', () {
    late String root;
    late ContentStore named;
    late Importer imp;
    late LibraryService service;
    const tone = 'Fixture Artist/Fixture Album/03 Tone.mp3';

    setUp(() {
      root = p.join(tmp.path, 'Music');
      named = ContentStore(root, readableNames: true);
      imp = Importer(
          db: db, repo: repo, store: named, tags: MetadataTagReader());
      service = LibraryService(db: db, repo: repo, store: named);
    });

    /// A copy of a.mp3 with other content (same tags).
    String variant(int i) {
      final f = p.join(music, 'v$i.mp3');
      File(p.join(music, 'a.mp3')).copySync(f);
      File(f).writeAsBytesSync([i], mode: FileMode.append);
      return f;
    }

    test('an import is copied as Artist/Album/01 Title.ext, in its format',
        () async {
      final src = p.join(music, 'a.mp3');
      final r = await imp.importFile(src);
      expect(r.status, ImportStatus.imported);
      final row = (await localFiles()).single;
      expect(row.source, 'store');
      expect(row.path, tone);
      final abs = p.joinAll([root, ...tone.split('/')]);
      expect(File(abs).readAsBytesSync(), File(src).readAsBytesSync());
      expect(File(src).existsSync(), isTrue);
      final t = (await repo.trackById(r.trackId!))!;
      expect(await service.resolvePath(t.contentHash), abs);
    });

    test('two songs with the same name: the second gets (2)', () async {
      await imp.importFile(variant(1));
      await imp.importFile(variant(2));
      expect((await localFiles()).map((f) => f.path).toSet(), {
        tone,
        'Fixture Artist/Fixture Album/03 Tone (2).mp3',
      });
    });

    test('the same song twice: one file', () async {
      final src = p.join(music, 'a.mp3');
      File(src).copySync(p.join(music, 'again.mp3'));
      await imp.importFile(src);
      final r = await imp.importFile(p.join(music, 'again.mp3'));
      expect(r.status, ImportStatus.duplicate);
      expect((await localFiles()).single.path, tone);
      expect(
          Directory(root).listSync(recursive: true).whereType<File>(),
          hasLength(1));
    });

    test('a download is moved in under its name', () async {
      final job = Directory(p.join(tmp.path, 'job'))..createSync();
      final dl = p.join(job.path, 'abc123.mp3');
      File(p.join(music, 'a.mp3')).copySync(dl);
      final r = await imp.importFile(dl, moveIntoStore: true);
      expect(r.status, ImportStatus.imported);
      expect(File(dl).existsSync(), isFalse);
      expect((await localFiles()).single.path, tone);
    });

    test('a file already in the library folder is indexed where it is',
        () async {
      final mine = p.join(root, 'Mine', 'a.mp3');
      Directory(p.dirname(mine)).createSync(recursive: true);
      File(p.join(music, 'a.mp3')).copySync(mine);
      final r = await imp.importFile(mine);
      expect(r.status, ImportStatus.imported);
      final row = (await localFiles()).single;
      expect(row.source, 'external');
      expect(row.path, mine);
      expect(Directory(root).listSync(recursive: true).whereType<File>(),
          hasLength(1));
    });

    test('a scan of the library folder adds the user files, not SnyBy ones',
        () async {
      await imp.importFile(p.join(music, 'a.mp3'));
      final mine = p.join(root, 'Mine', 'b.flac');
      Directory(p.dirname(mine)).createSync(recursive: true);
      File(p.join(music, 'sub', 'b.flac')).copySync(mine);
      final progress = await imp.importFolder(root).toList();
      expect(progress.last.total, 1);
      expect(progress.last.last!.status, ImportStatus.imported);
      final rows = {for (final f in await localFiles()) f.path: f.source};
      expect(rows, {tone: 'store', mine: 'external'});
      // Nothing new the second time.
      expect((await imp.importFolder(root).toList()).last.total, 0);
    });

    test('deleting a song removes its file and the folders it empties',
        () async {
      final r = await imp.importFile(p.join(music, 'a.mp3'));
      await service.deleteTrack(r.trackId!);
      expect(await localFiles(), isEmpty);
      expect(Directory(p.join(root, 'Fixture Artist')).existsSync(), isFalse);
    });

    test('a replaced file keeps the readable name', () async {
      final r = await imp.importFile(p.join(music, 'a.mp3'));
      final better = variant(7);
      final t = await imp.replaceFile(r.trackId!, better);
      final row = (await localFiles()).single;
      expect(row.path, tone);
      expect(row.contentHash, t.contentHash);
      expect(File(p.joinAll([root, ...tone.split('/')])).readAsBytesSync(),
          File(p.join(music, 'a.mp3')).readAsBytesSync() + [7]);
    });

    test('songs saved by hash are renamed, and still play', () async {
      // Saved by an older SnyBy, in the same folder.
      final old = Importer(
          db: db,
          repo: repo,
          store: ContentStore(root),
          tags: MetadataTagReader());
      final r = await old.importFile(p.join(music, 'a.mp3'));
      expect((await imp.hashNamedFiles()), hasLength(1));
      final steps = await imp.renameHashNamedFiles().toList();
      expect(steps.last, (1, 1));
      expect(await imp.hashNamedFiles(), isEmpty);
      expect((await localFiles()).single.path, tone);
      expect(Directory(p.join(root, 'objects')).existsSync(), isFalse);
      final t = (await repo.trackById(r.trackId!))!;
      expect(await service.resolvePath(t.contentHash),
          p.joinAll([root, ...tone.split('/')]));
    });

    test('new library tags rename the file', () async {
      final r = await imp.importFile(p.join(music, 'a.mp3'));
      await repo.updateTrackTags(r.trackId!, title: 'Renamed', album: 'Other');
      await imp.renameForTrack(r.trackId!);
      expect((await localFiles()).single.path,
          'Fixture Artist/Other/03 Renamed.mp3');
    });
  });
}

class _ThrowingTags implements TagReader {
  @override
  Future<TrackTags> read(String path) => throw StateError('boom');
  @override
  Future<Null> readCover(String path) async => null;
}
