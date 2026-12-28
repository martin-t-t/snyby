import 'dart:io';
import 'dart:isolate';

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
  late File bad;
  late AppDatabase db;
  late LibraryRepository repo;
  late bool damaged;
  final tried = <String>[];

  Importer build() => Importer(
        db: db,
        repo: repo,
        store: ContentStore(p.join(tmp.path, 'lib')),
        tags: MetadataTagReader(),
        hasher: (path) async {
          tried.add(p.basename(path));
          if (damaged && p.equals(path, bad.path)) {
            // What Isolate.run answers when its isolate just ends.
            throw RemoteError('Computation ended without result', '');
          }
          return sha256File(path);
        },
      );

  Future<List<ImportProgress>> atStart(Importer i) =>
      i.importFolder(music, skipUnreadable: true).toList();

  setUp(() async {
    tried.clear();
    damaged = true;
    tmp = await Directory.systemTemp.createTemp('unread');
    music = p.join(tmp.path, 'music');
    Directory(music).createSync();
    File('test/fixtures/audio/tone.mp3').copySync(p.join(music, 'good.mp3'));
    bad = File('test/fixtures/audio/tone.flac')
        .copySync(p.join(music, 'bad.flac'));
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('a file that cannot be read fails alone; the others are added',
      () async {
    final importer = build();
    final progress = await atStart(importer);
    expect(progress.last.processed, 2);
    final failed = [
      for (final x in progress)
        if (x.last?.status == ImportStatus.failed) x.last!
    ];
    expect(failed.single.unreadable, isTrue);
    expect(await repo.watchTracks().first, hasLength(1));
    expect(importer.unreadable.songs.value.single.path, bad.path);
  });

  test('left alone after two starts, until it changes', () async {
    await atStart(build());
    await atStart(build());
    tried.clear();
    final third = build();
    await atStart(third);
    expect(tried, isEmpty);
    // Still listed, after a restart too.
    expect(third.unreadable.songs.value, hasLength(1));

    damaged = false;
    bad.writeAsBytesSync([0], mode: FileMode.append);
    await atStart(third);
    expect(tried, ['bad.flac']);
    expect(third.unreadable.songs.value, isEmpty);
    expect(await repo.watchTracks().first, hasLength(2));
  });

  test('a rescan the user asks for, and Try again, read it again', () async {
    final importer = build();
    await atStart(importer);
    await atStart(importer);
    tried.clear();
    await importer.importFolder(music).toList();
    expect(tried, ['bad.flac']);

    damaged = false;
    await importer.retryUnreadable();
    expect(importer.unreadable.songs.value, isEmpty);
    expect(await repo.watchTracks().first, hasLength(2));
  });

  test('an empty file is listed; a deleted one is forgotten', () async {
    damaged = false;
    final empty = File(p.join(music, 'empty.mp3'))..writeAsBytesSync([]);
    final importer = build();
    await atStart(importer);
    expect(importer.unreadable.songs.value.single.path, empty.path);
    empty.deleteSync();
    await atStart(importer);
    expect(importer.unreadable.songs.value, isEmpty);
  });

  test('an unplugged folder keeps its list', () async {
    final importer = build();
    await atStart(importer);
    Directory(music).renameSync('$music-away');
    await atStart(importer);
    await importer.retryUnreadable();
    expect(importer.unreadable.songs.value, hasLength(1));
  });
}
