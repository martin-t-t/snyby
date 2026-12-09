import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/library_move.dart';

/// Settings › Library folder › Change…: SnyBy's files move into the new
/// music folder by artist and album; the user's files stay put.
void main() {
  late Directory tmp;
  late String from;
  late String to;
  late File journal;
  late AppDatabase db;
  late LibraryRepository repo;

  List<int> content(int i) => List.generate(500, (j) => (i * 17 + j) % 256);
  String hashOf(int i) => sha256.convert(content(i)).toString();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_move_');
    from = p.join(tmp.path, 'old', 'SnyBy');
    to = p.join(tmp.path, 'Music');
    journal = File(p.join(tmp.path, 'support', 'library_move.journal'));
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// Song i: a track and its store file at [rel] under [from].
  Future<String> song(int i, {String? rel, bool file = true}) async {
    await repo.createTrack(NewTrack(
        contentHash: hashOf(i),
        title: 'Song $i',
        artist: 'Artist',
        album: 'Album',
        trackNo: i,
        fileExt: 'mp3',
        fileSize: 500));
    final path = rel ?? 'objects/${hashOf(i).substring(0, 2)}/${hashOf(i)}.mp3';
    if (file) {
      File(p.joinAll([from, ...p.posix.split(path)]))
        ..createSync(recursive: true)
        ..writeAsBytesSync(content(i));
    }
    await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
        path: path, contentHash: hashOf(i), source: 'store', size: 500, mtime: 0));
    return path;
  }

  Future<Map<String, LocalFile>> rows() async =>
      {for (final r in await db.select(db.localFiles).get()) r.contentHash: r};

  File at(String root, String rel) => File(p.joinAll([root, ...p.posix.split(rel)]));

  Future<int> move() =>
      moveLibrary(db: db, from: from, to: to, journal: journal);

  test('old layout: files move by artist and album; the user\'s stay',
      () async {
    await song(1);
    await song(2, rel: 'Artist/Album/02 Song 2.mp3'); // readable already
    // The user's file in an added folder under the old root: untouched.
    final theirs = File(p.join(from, 'mine', 'mine.mp3'))
      ..createSync(recursive: true)
      ..writeAsStringSync('mine');
    await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
        path: theirs.path, contentHash: hashOf(9), source: 'external', size: 4,
        mtime: 0));
    // A user's file at one of the new names in the music folder.
    final taken = File(p.join(to, 'Artist', 'Album', '01 Song 1.mp3'))
      ..createSync(recursive: true)
      ..writeAsStringSync('the user\'s own');

    final progress = <int>[];
    final moved = await moveLibrary(
        db: db,
        from: from,
        to: to,
        journal: journal,
        onProgress: (d, t) => progress.add(d));
    expect(moved, 2);
    expect(progress.last, 2);

    final r = await rows();
    expect(r[hashOf(1)]!.path, 'Artist/Album/01 Song 1 (2).mp3');
    expect(r[hashOf(2)]!.path, 'Artist/Album/02 Song 2.mp3');
    expect(at(to, r[hashOf(1)]!.path).readAsBytesSync(), content(1));
    expect(at(to, r[hashOf(2)]!.path).readAsBytesSync(), content(2));
    expect(taken.readAsStringSync(), 'the user\'s own');
    expect(r[hashOf(9)]!.path, theirs.path);
    expect(theirs.existsSync(), isTrue);
    // The folders SnyBy emptied are gone, the old root stays.
    expect(Directory(p.join(from, 'objects')).existsSync(), isFalse);
    expect(Directory(p.join(from, 'Artist')).existsSync(), isFalse);
    expect(Directory(from).existsSync(), isTrue);
    expect(journal.existsSync(), isFalse);

    // Running again (the setting was not saved yet) changes nothing.
    expect(await move(), 0);
    expect((await rows())[hashOf(1)]!.path, 'Artist/Album/01 Song 1 (2).mp3');
    expect(at(to, r[hashOf(1)]!.path).existsSync(), isTrue);
  });

  test('resumes after an interruption without losing or doubling files',
      () async {
    final claimed = await song(1); // name claimed, file not moved yet
    final renamed = await song(2); // moved, index not updated yet
    final copied = await song(3); // copied, original not deleted yet
    final fresh = await song(4); // not started
    at(to, 'Artist/Album/01 Song 1.mp3').createSync(recursive: true);
    at(from, renamed).renameSync(
        at(to, 'Artist/Album/02 Song 2.mp3').path);
    at(to, 'Artist/Album/03 Song 3.mp3').writeAsBytesSync(content(3));
    journal
      ..createSync(recursive: true)
      ..writeAsStringSync([
        jsonEncode([claimed, 'Artist/Album/01 Song 1.mp3']),
        jsonEncode([renamed, 'Artist/Album/02 Song 2.mp3']),
        jsonEncode([copied, 'Artist/Album/03 Song 3.mp3']),
        '["cut sh', // the last line, cut by the crash
      ].join('\n'));

    await move();
    final r = await rows();
    for (var i = 1; i <= 4; i++) {
      expect(r[hashOf(i)]!.path, 'Artist/Album/0$i Song $i.mp3', reason: '$i');
      expect(at(to, r[hashOf(i)]!.path).readAsBytesSync(), content(i));
      expect(r[hashOf(i)]!.size, 500);
    }
    expect(Directory(p.join(to, 'Artist', 'Album')).listSync(), hasLength(4));
    for (final old in [claimed, renamed, copied, fresh]) {
      expect(at(from, old).existsSync(), isFalse);
    }
  });

  test('a store file that is gone loses its row; the same name in the new '
      'folder is not taken for it', () async {
    await song(1, rel: 'Artist/Album/01 Song 1.mp3', file: false);
    final theirs = at(to, 'Artist/Album/01 Song 1.mp3')
      ..createSync(recursive: true)
      ..writeAsStringSync('mine');
    await move();
    expect(await rows(), isEmpty); // the next sync downloads it again
    expect(theirs.readAsStringSync(), 'mine');
  });

  test('moving back and forth', () async {
    await song(1);
    await move();
    final first = (await rows())[hashOf(1)]!.path;
    // to -> from (another music folder), then back.
    expect(
        await moveLibrary(db: db, from: to, to: from, journal: journal), 1);
    expect(await moveLibrary(db: db, from: from, to: to, journal: journal), 1);
    final r = (await rows())[hashOf(1)]!;
    expect(r.path, first);
    expect(at(to, r.path).readAsBytesSync(), content(1));
    expect(r.missing, isFalse);
    expect(r.excluded, isFalse);
    expect(r.source, 'store');
    expect(await db.select(db.devicePrefs).get(), isNotEmpty);
  });
}
