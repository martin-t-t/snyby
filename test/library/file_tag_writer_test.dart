import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/file_tag_writer.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/tag_reader.dart';

import '../download/fake_runner.dart';

void main() {
  late Directory tmp;
  late String music;
  late AppDatabase db;
  late LibraryRepository repo;
  late ContentStore store;
  late Importer importer;
  late FakeRunner runner;
  late FileTagWriter writer;

  /// FFmpeg as far as these tests care: the output is the input with a few
  /// more bytes, so its hash changes.
  FakeRun ffmpegWrites() => FakeRun(effect: (args) async {
        final out = File(args.last);
        await File(args[args.indexOf('-i') + 1]).copy(out.path);
        await out.writeAsBytes(List.filled(32, 0), mode: FileMode.append);
      });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ftw');
    music = p.join(tmp.path, 'music');
    Directory(music).createSync(recursive: true);
    File('test/fixtures/audio/tone.mp3').copySync(p.join(music, 'a.mp3'));
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    store = ContentStore(p.join(tmp.path, 'lib'));
    importer = Importer(
        db: db, repo: repo, store: store, tags: MetadataTagReader());
    runner = FakeRunner();
    writer = FileTagWriter(
        db: db,
        repo: repo,
        store: store,
        importer: importer,
        runner: runner,
        ffmpeg: () async => 'ffmpeg.exe',
        jobsRoot: Directory(p.join(tmp.path, 'jobs')));
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<Track> imported({ImportMode mode = ImportMode.copy}) async {
    final r = await importer.importFile(p.join(music, 'a.mp3'), mode: mode);
    return (await repo.trackById(r.trackId!))!;
  }

  test('FFmpeg keeps everything and sets the library fields', () {
    final t = Track(
        id: 'x', hlc: 'h', deleted: false, contentHash: 'c', mediaKind: 'audio',
        fileExt: 'opus', fileSize: 1, addedAt: 0, durationMs: 0, tagsHlc: 'h',
        title: 'Title = 1; #2', artist: 'A', album: '', albumArtist: '',
        genre: 'Jazz', trackNo: 3, year: 2001);
    final a = FileTagWriter.arguments('in.opus', 'out.opus', t);
    expect(a.sublist(0, 12), [
      '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
      '-i', 'in.opus', '-map', '0', '-map_metadata', '0', '-metadata',
    ]);
    expect(a, containsAllInOrder(['-metadata', 'TITLE=Title = 1; #2',
        '-metadata:s:a:0', 'TITLE=Title = 1; #2']));
    expect(a, containsAllInOrder(['-metadata', 'ALBUM=']));
    expect(a, containsAllInOrder(['-metadata', 'TRACKNUMBER=3']));
    expect(a, containsAllInOrder(['-metadata', 'DISCNUMBER=']));
    expect(a.sublist(a.length - 3), ['-c', 'copy', 'out.opus']);

    final mp3 = FileTagWriter.arguments('in.mp3', 'out.mp3',
        t.copyWith(fileExt: 'mp3'));
    expect(mp3, containsAllInOrder(['-metadata', 'album_artist=']));
    expect(mp3, containsAllInOrder(['-id3v2_version', '3']));
    expect(mp3, isNot(contains('-metadata:s:a:0')));
  });

  test('a cover replaces the pictures, as a JPEG of at most 1200 px', () {
    final t = Track(
        id: 'x', hlc: 'h', deleted: false, contentHash: 'c', mediaKind: 'audio',
        fileExt: 'mp3', fileSize: 1, addedAt: 0, durationMs: 0, tagsHlc: 'h',
        title: 'T', artist: '', album: '', albumArtist: '', genre: '');
    final a = FileTagWriter.arguments('in.mp3', 'out.mp3', t, cover: 'c.png');
    expect(a, containsAllInOrder(['-i', 'in.mp3', '-i', 'c.png', '-map', '0:a',
        '-map', '1:v:0', '-disposition:v:0', 'attached_pic']));
    expect(a, isNot(containsAllInOrder(['-map', '0', '-map_metadata'])));
    expect(a, containsAllInOrder(['-c', 'copy', '-c:v', 'mjpeg']));
    expect(a.join(' '), contains("scale='min(1200,iw)':'min(1200,ih)'"));
    expect(a.last, 'out.mp3');
  });

  test('a cover is written even when the tags already match', () async {
    final t = await imported();
    final cover = File(p.join(tmp.path, 'c.jpg'))..writeAsBytesSync([0xFF, 0xD8, 0xFF]);
    runner.script.add(ffmpegWrites());
    final r = await writer.writeTrack(t.id, cover: cover);
    expect(r.outcome, FileTagOutcome.written);
    expect(runner.calls.single.arguments, contains(cover.path));
  });

  test('a store file gets the tags and keeps the song, playlists and favorite',
      () async {
    final before = await imported();
    final list = await repo.createPlaylist('Mix');
    await repo.addToPlaylist(list.id, before.id);
    await repo.setFavorite(before.id, true);
    await repo.editTags([before.id], const TagEdit(title: Value('Tone (edit)')));
    final oldObject = store.objectPath(before.contentHash, 'mp3');
    expect(File(oldObject).existsSync(), isTrue);

    runner.script.add(ffmpegWrites());
    final r = await writer.writeTrack(before.id);
    expect(r.outcome, FileTagOutcome.written);
    expect(runner.calls.single.arguments, contains('title=Tone (edit)'));

    final after = (await repo.trackById(before.id))!;
    expect(after.title, 'Tone (edit)');
    expect(after.contentHash, isNot(before.contentHash));
    expect(after.originalHash, before.contentHash);
    expect(File(oldObject).existsSync(), isFalse);
    expect(File(store.objectPath(after.contentHash, 'mp3')).existsSync(), isTrue);
    expect(await repo.playlistNamesFor(before.id), ['Mix']);
    expect((await repo.statsFor(before.id))!.favorite, isTrue);

    // A second edit: originalHash stays the first file's.
    await repo.editTags([before.id], const TagEdit(title: Value('Tone (2)')));
    runner.script.add(ffmpegWrites());
    await writer.writeTrack(before.id);
    final again = (await repo.trackById(before.id))!;
    expect(again.originalHash, before.contentHash);
    expect(again.id, before.id);
  });

  test('a file that already has the tags is left alone', () async {
    final t = await imported();
    expect((await writer.writeTrack(t.id)).outcome, FileTagOutcome.same);
    expect(runner.calls, isEmpty);
  });

  test('files in my folders: untouched unless the switch is on', () async {
    final t = await imported(mode: ImportMode.reference);
    final path = p.join(music, 'a.mp3');
    final bytes = File(path).readAsBytesSync();
    await repo.editTags([t.id], const TagEdit(album: Value('Tests')));

    expect(await writer.writeFolderFiles(), isFalse);
    expect((await writer.writeTrack(t.id)).outcome, FileTagOutcome.skippedFolder);
    expect(File(path).readAsBytesSync(), bytes);

    await writer.setWriteFolderFiles(true);
    runner.script.add(ffmpegWrites());
    expect((await writer.writeTrack(t.id)).outcome, FileTagOutcome.written);
    expect(File(path).lengthSync(), bytes.length + 32);
    expect(File('$path.part').existsSync(), isFalse);
    final after = (await repo.trackById(t.id))!;
    final row = (await db.select(db.localFiles).get()).single;
    expect(row.path, path);
    expect(row.contentHash, after.contentHash);
    expect(row.size, bytes.length + 32);

    // A rescan sees the file it knows: nothing new.
    await importer.importFolder(music).drain<void>();
    final live = await (db.select(db.tracks)..where((x) => x.deleted.equals(false))).get();
    expect(live.map((x) => x.id), [t.id]);
  });

  test('FFmpeg failing keeps the library edit and says why', () async {
    final t = await imported();
    await repo.editTags([t.id], const TagEdit(title: Value('New')));
    runner.script.add(FakeRun(exitCode: 1, stderr: ['Invalid data found']));
    final r = await writer.writeTrack(t.id);
    expect(r.outcome, FileTagOutcome.failed);
    expect(r.reason, 'Invalid data found');
    final after = (await repo.trackById(t.id))!;
    expect(after.title, 'New');
    expect(after.contentHash, t.contentHash);
    expect(Directory(p.join(tmp.path, 'jobs')).listSync(), isEmpty);
  });

  test('write all: only the songs that differ', () async {
    File('test/fixtures/audio/tone.mp3').copySync(p.join(music, 'b.mp3'));
    await File(p.join(music, 'b.mp3'))
        .writeAsBytes([1, 2, 3], mode: FileMode.append);
    final a = await imported();
    final b = (await repo.trackById(
        (await importer.importFile(p.join(music, 'b.mp3'))).trackId!))!;
    // (The fixture's own genre is "Test".)
    expect(await repo.editTags([b.id], const TagEdit(genre: Value('Edited genre'))), 1);
    runner.script.add(ffmpegWrites());
    final progress = await writer.writeAll().toList();
    expect(progress.last.total, 2);
    expect(progress.last.done, 2);
    expect(progress.last.written, 1);
    expect(runner.calls, hasLength(1));
    expect((await repo.trackById(a.id))!.contentHash, a.contentHash);
  });
}
