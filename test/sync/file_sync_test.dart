import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/sync/file_sync.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late ContentStore store;
  late FileSync sync;

  /// Content i: 2000 bytes, distinct per i.
  List<int> content(int i) => List.generate(2000, (j) => (i * 31 + j) % 256);
  String hashOf(int i) => sha256.convert(content(i)).toString();

  Future<Track> track(int i) => repo.createTrack(NewTrack(
      contentHash: hashOf(i), title: 'T$i', fileExt: 'mp3', fileSize: 2000));

  /// Fake peer: serves content by hash, resuming like the real client.
  final served = <String, List<int>>{};
  Future<void> fetch(String hash, File dest, {int? maxBytes}) async {
    final have = await dest.exists() ? await dest.length() : 0;
    await dest.writeAsBytes(served[hash]!.sublist(have),
        mode: have > 0 ? FileMode.append : FileMode.write);
  }

  Future<void> addLocal(int i, String source,
          {bool missing = false, bool excluded = false, String? path}) =>
      db.into(db.localFiles).insert(LocalFilesCompanion.insert(
          path: path ?? store.relativeObjectPath(hashOf(i), 'mp3'),
          contentHash: hashOf(i),
          source: source,
          size: 2000,
          mtime: 0,
          missing: Value(missing),
          excluded: Value(excluded)));

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_fs_');
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-b'), deviceId: 'dev-b');
    store = ContentStore(p.join(tmp.path, 'lib'));
    sync = FileSync(db: db, store: store);
    served.clear();
    for (var i = 0; i < 10; i++) {
      served[hashOf(i)] = content(i);
    }
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('wanted = live tracks without a usable local copy', () async {
    await track(0); // no copy → wanted
    await track(1);
    await addLocal(1, 'store'); // has a copy
    await track(2);
    await addLocal(2, 'external', excluded: true, path: '/music/2.mp3');
    await track(3);
    await addLocal(3, 'external', missing: true, path: '/usb/3.mp3');
    final t4 = await track(4);
    await repo.deleteTrack(t4.id); // tombstoned → not wanted
    final wanted = (await sync.wanted()).map((w) => w.hash).toSet();
    expect(wanted, {hashOf(0), hashOf(2)});
  });

  test('a verified download is moved into the store and indexed', () async {
    await track(0);
    final r = await sync.download(fetch);
    expect(r.downloaded, 1);
    final dest = File(store.objectPath(hashOf(0), 'mp3'));
    expect(await dest.readAsBytes(), content(0));
    final row = (await db.select(db.localFiles).get()).single;
    expect(row.source, 'store');
    expect(row.path, store.relativeObjectPath(hashOf(0), 'mp3'));
    expect(await sync.wanted(), isEmpty);
    expect(Directory(sync.partialDir).listSync(), isEmpty);
  });

  test('at most 3 downloads run at once', () async {
    for (var i = 0; i < 8; i++) {
      await track(i);
    }
    var running = 0, peak = 0;
    final r = await sync.download((hash, dest, {maxBytes}) async {
      running++;
      peak = running > peak ? running : peak;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await fetch(hash, dest);
      running--;
    });
    expect(r.downloaded, 8);
    expect(peak, 3);
  });

  test('an interrupted download resumes from its partial file', () async {
    await track(0);
    await Directory(sync.partialDir).create(recursive: true);
    final part = File(p.join(sync.partialDir, '${hashOf(0)}.part'));
    await part.writeAsBytes(content(0).sublist(0, 700));
    final asked = <int>[];
    final r = await sync.download((hash, dest, {maxBytes}) async {
      asked.add(await dest.length());
      await fetch(hash, dest);
    });
    expect(asked, [700]);
    expect(r.downloaded, 1);
    expect(await File(store.objectPath(hashOf(0), 'mp3')).readAsBytes(),
        content(0));
  });

  test('a failed download keeps its partial file for next time', () async {
    await track(0);
    final r = await sync.download((hash, dest, {maxBytes}) async {
      await dest.writeAsBytes(content(0).sublist(0, 500));
      throw const SocketException('connection lost');
    });
    expect(r.failed, 1);
    expect(
        await File(p.join(sync.partialDir, '${hashOf(0)}.part')).length(), 500);
    expect(await db.select(db.localFiles).get(), isEmpty);
  });

  test('a hash mismatch discards the file and indexes nothing', () async {
    await track(0);
    served[hashOf(0)] = content(9);
    final r = await sync.download(fetch);
    expect(r.corrupt, 1);
    expect(r.downloaded, 0);
    expect(await File(store.objectPath(hashOf(0), 'mp3')).exists(), isFalse);
    expect(Directory(sync.partialDir).listSync(), isEmpty);
    expect(await db.select(db.localFiles).get(), isEmpty);
  });

  test('a download is bounded by the track size; too long is discarded',
      () async {
    await track(0);
    final limits = <int?>[];
    final r = await sync.download((hash, dest, {maxBytes}) async {
      limits.add(maxBytes);
      // A peer that ignores the limit (or a resumed file that grew).
      await dest.writeAsBytes(List.filled(3000, 0));
      throw const SocketException('too long');
    });
    expect(limits, [2000]);
    expect(r.failed, 1);
    expect(Directory(sync.partialDir).listSync(), isEmpty);
  });

  test('deleted tracks: store copy removed, external copy only excluded',
      () async {
    final t0 = await track(0);
    await sync.download(fetch);
    final ext = File(p.join(tmp.path, 'music', 'one.mp3'));
    await ext.parent.create(recursive: true);
    await ext.writeAsBytes(content(1));
    final t1 = await track(1);
    await addLocal(1, 'external', path: ext.path);

    // Both deleted on another device and merged here.
    await repo.deleteTrack(t0.id);
    await repo.deleteTrack(t1.id);

    expect(await sync.removeDeleted(), 1);
    expect(await File(store.objectPath(hashOf(0), 'mp3')).exists(), isFalse);
    expect(await ext.exists(), isTrue);
    final rows = await db.select(db.localFiles).get();
    expect(rows.single.path, ext.path);
    expect(rows.single.excluded, isTrue);
    expect(await sync.removeDeleted(), 0); // idempotent
  });

  test("an upgraded track's old store copy goes; the new one stays",
      () async {
    final t = await track(0);
    await addLocal(0, 'store');
    final old = File(store.objectPath(hashOf(0), 'mp3'));
    await old.create(recursive: true);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(1), fileExt: 'mp3', fileSize: 2000);
    await addLocal(1, 'store');
    final fresh = File(store.objectPath(hashOf(1), 'mp3'));
    await fresh.create(recursive: true);

    expect(await sync.removeDeleted(), 1);
    expect(await old.exists(), isFalse);
    expect(await fresh.exists(), isTrue);
    final rows = await db.select(db.localFiles).get();
    expect(rows.single.contentHash, hashOf(1));
    expect((await repo.trackById(t.id))!.originalHash, hashOf(0));
  });

  test("an upgraded track's old copy stays until the new one is here",
      () async {
    final t = await track(0);
    await addLocal(0, 'store');
    final old = File(store.objectPath(hashOf(0), 'mp3'));
    await old.create(recursive: true);
    // Upgraded on another device; its new file has not arrived yet.
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(1), fileExt: 'mp3', fileSize: 2000);
    expect(await sync.removeDeleted(), 0);
    expect(await old.exists(), isTrue);
  });

  test('a song rewritten twice: the in-between copy goes too', () async {
    // h0 → h1 → h2: this device had downloaded h1, h2 is here now.
    final t = await track(0);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(1), fileExt: 'mp3', fileSize: 2000);
    await addLocal(1, 'store');
    final middle = File(store.objectPath(hashOf(1), 'mp3'));
    await middle.create(recursive: true);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(2), fileExt: 'mp3', fileSize: 2000);
    await addLocal(2, 'store');
    final current = File(store.objectPath(hashOf(2), 'mp3'));
    await current.create(recursive: true);

    expect(await sync.removeDeleted(), 1);
    expect(await middle.exists(), isFalse);
    expect(await current.exists(), isTrue);
    expect((await db.select(db.localFiles).get()).single.contentHash,
        hashOf(2));
  });

  test('two PCs rewrote a song at once: the losing file goes', () async {
    final t = await track(0);
    // This PC wrote h1; the other PC's h2 won the merge and is here.
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(1), fileExt: 'mp3', fileSize: 2000);
    await addLocal(1, 'store');
    final mine = File(store.objectPath(hashOf(1), 'mp3'));
    await mine.create(recursive: true);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(2), fileExt: 'mp3', fileSize: 2000);
    expect(await sync.removeDeleted(), 1);
    expect(await mine.exists(), isFalse);
  });

  test('files in my folders are never deleted, even when unused', () async {
    final t = await track(0);
    final ext = File(p.join(tmp.path, 'music', 'one.mp3'));
    await ext.parent.create(recursive: true);
    await ext.writeAsBytes(content(1));
    await addLocal(1, 'external', path: ext.path);
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(2), fileExt: 'mp3', fileSize: 2000);
    expect(await sync.removeDeleted(), 0);
    expect(await ext.exists(), isTrue);
  });

  test('two peers wanting the same file download it once', () async {
    await track(2);
    var calls = 0;
    final gate = Completer<void>();
    Future<void> slow(String hash, File dest, {int? maxBytes}) async {
      calls++;
      await gate.future;
      await fetch(hash, dest);
    }

    final a = sync.download(slow);
    final b = sync.download(slow);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gate.complete();
    await Future.wait([a, b]);
    expect(calls, 1);
    expect(await File(store.objectPath(hashOf(2), 'mp3')).exists(), isTrue);
  });

  test('the new file of an upgraded track is wanted on other devices',
      () async {
    final t = await track(0);
    await addLocal(0, 'store');
    await repo.replaceTrackFile(t.id,
        contentHash: hashOf(1), fileExt: 'mp3', fileSize: 2000);
    expect((await sync.wanted()).map((w) => w.hash), [hashOf(1)]);
  });

  group('library folder with readable names (Windows)', () {
    late ContentStore named;
    late FileSync namedSync;
    late LibraryService service;

    setUp(() {
      named = ContentStore(p.join(tmp.path, 'Music'), readableNames: true);
      namedSync = FileSync(db: db, store: named);
      service = LibraryService(db: db, repo: repo, store: named);
    });

    Future<Track> song(int i) => repo.createTrack(NewTrack(
        contentHash: hashOf(i),
        title: 'Yokoku',
        artist: 'Ado',
        album: 'Kyougen',
        trackNo: 1,
        fileExt: 'mp3',
        fileSize: 2000));

    test('a synced file is saved under its song name and resolves', () async {
      await song(0);
      final r = await namedSync.download(fetch);
      expect(r.downloaded, 1);
      final row = (await db.select(db.localFiles).get()).single;
      expect(row.source, 'store');
      expect(row.path, 'Ado/Kyougen/01 Yokoku.mp3');
      final abs = p.join(named.root, 'Ado', 'Kyougen', '01 Yokoku.mp3');
      expect(await File(abs).readAsBytes(), content(0));
      // What the peer server and the player are given.
      expect(await service.resolvePath(hashOf(0)), abs);
      expect(await namedSync.wanted(), isEmpty);
    });

    test('two songs with one name both sync, and resolve apart', () async {
      await song(0);
      await song(1);
      await namedSync.download(fetch);
      final a = await service.resolvePath(hashOf(0));
      final b = await service.resolvePath(hashOf(1));
      expect({a, b}, hasLength(2));
      expect(await File(a!).readAsBytes(), content(0));
      expect(await File(b!).readAsBytes(), content(1));
    });

    test('a song deleted elsewhere: its readable file goes', () async {
      final t = await song(0);
      await namedSync.download(fetch);
      await repo.deleteTrack(t.id);
      expect(await namedSync.removeDeleted(), 1);
      expect(await db.select(db.localFiles).get(), isEmpty);
      expect(Directory(p.join(named.root, 'Ado')).existsSync(), isFalse);
    });

    test('hash-named files of an older SnyBy still resolve', () async {
      await track(0);
      await addLocal(0, 'store');
      final legacy = File(named.objectPath(hashOf(0), 'mp3'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(content(0));
      expect(await service.resolvePath(hashOf(0)), legacy.path);
    });
  });
}
