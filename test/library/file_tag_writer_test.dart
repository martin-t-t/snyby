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
import 'package:snyby/sync/file_sync.dart';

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
    // Ogg cannot hold a picture stream: audio only.
    expect(a.sublist(0, 14), [
      '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
      '-protocol_whitelist', 'file,pipe', '-i', 'in.opus',
      '-map', '0:a', '-map_metadata', '0', '-metadata',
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
    expect(mp3, containsAllInOrder(['-i', 'in.mp3', '-map', '0', '-map_metadata']));
  });

  /// Every `-i` is preceded by its own `-protocol_whitelist file,pipe`.
  void expectLocalInputs(List<String> args) {
    var inputs = 0;
    for (var i = 0; i < args.length; i++) {
      if (args[i] != '-i') continue;
      inputs++;
      final at = args.lastIndexOf('-protocol_whitelist', i);
      expect(at, greaterThanOrEqualTo(0), reason: args.join(' '));
      expect(args[at + 1], 'file,pipe');
      expect(args.sublist(at + 2, i), isNot(contains('-i')));
    }
    expect(inputs, greaterThan(0));
  }

  test('every FFmpeg input reads local files only', () {
    final t = Track(
        id: 'x', hlc: 'h', deleted: false, contentHash: 'c', mediaKind: 'audio',
        fileExt: 'mp3', fileSize: 1, addedAt: 0, durationMs: 0, tagsHlc: 'h',
        title: 'T', artist: '', album: '', albumArtist: '', genre: '');
    expectLocalInputs(FileTagWriter.arguments('in.mp3', 'out.mp3', t));
    expectLocalInputs(
        FileTagWriter.arguments('in.mp3', 'out.mp3', t, cover: 'c.png'));
    expectLocalInputs(FileTagWriter.arguments('in.opus', 'out.opus', t,
        pictureMeta: 'p.ffmeta'));
    expectLocalInputs(FileTagWriter.coverArguments('c.png', 'c.jpg'));
    expectLocalInputs(FileTagWriter.pictureArguments('in.opus', 'p.img'));
  });

  test('Ogg/Opus: the picture goes back as a comment, other tags kept', () {
    final t = Track(
        id: 'x', hlc: 'h', deleted: false, contentHash: 'c', mediaKind: 'audio',
        fileExt: 'opus', fileSize: 1, addedAt: 0, durationMs: 0, tagsHlc: 'h',
        title: 'T', artist: '', album: '', albumArtist: '', genre: '');
    final a = FileTagWriter.arguments('in.opus', 'out.opus', t,
        pictureMeta: 'p.ffmeta');
    expect(a, containsAllInOrder(['-i', 'in.opus', '-f', 'ffmetadata',
        '-protocol_whitelist', 'file,pipe', '-i', 'p.ffmeta', '-map', '0:a',
        '-map_metadata', '0', '-map_metadata:s:a:0', '0:s:a:0',
        '-map_metadata:s:a:0', '1:g', '-metadata', 'TITLE=T']));
    expect(a, isNot(contains('attached_pic')));
    expect(a, isNot(contains('-map_metadata:s:v:0')));
    expect(() => FileTagWriter.arguments('in.opus', 'out.opus', t, cover: 'c.png'),
        throwsArgumentError);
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

  /// A store song from [name] with [bytes] (not real audio: its tags
  /// cannot be read).
  Future<Track> importedBytes(String name, List<int> bytes) async {
    final path = p.join(music, name);
    File(path).writeAsBytesSync(bytes);
    final r = await importer.importFile(path);
    return (await repo.trackById(r.trackId!))!;
  }

  test('Opus: the current picture is kept as a METADATA_BLOCK_PICTURE',
      () async {
    final t = await importedBytes('s.opus', List.generate(300, (i) => i % 256));
    await repo.editTags([t.id], const TagEdit(title: Value('New')));
    String? meta;
    runner.script
      ..add(FakeRun(effect: (args) async {
        // The picture FFmpeg finds in the file.
        File(args.last).writeAsBytesSync([0xFF, 0xD8, 0xFF, 1, 2]);
      }))
      ..add(FakeRun(effect: (args) async {
        meta = File(args[args.indexOf('ffmetadata') + 4]).readAsStringSync();
        await ffmpegWrites().effect!(args);
      }));
    final r = await writer.writeTrack(t.id);
    expect(r.outcome, FileTagOutcome.written, reason: r.reason);
    expect(runner.calls.first.arguments,
        containsAllInOrder(['-map', '0:v:0', '-c', 'copy']));
    final write = runner.calls.last.arguments;
    expect(write, containsAllInOrder(['-map', '0:a', '-map_metadata:s:a:0', '1:g']));
    expect(write, isNot(contains('attached_pic')));
    expect(meta, contains('METADATA_BLOCK_PICTURE='));
  });

  test('Opus with no picture and a picked cover', () async {
    final t = await importedBytes('s.opus', List.generate(300, (i) => i % 256));
    // No picture: the extraction fails, the tags are written without one.
    runner.script
      ..add(FakeRun(exitCode: 1, stderr: ['matches no streams']))
      ..add(ffmpegWrites());
    await repo.editTags([t.id], const TagEdit(title: Value('New')));
    expect((await writer.writeTrack(t.id)).outcome, FileTagOutcome.written);
    expect(runner.calls.last.arguments, isNot(contains('ffmetadata')));

    // A picked cover is made a JPEG first, then goes in as a comment.
    runner.calls.clear();
    final cover = File(p.join(tmp.path, 'c.png'))..writeAsBytesSync([0x89, 0x50]);
    runner.script
      ..add(FakeRun(effect: (args) async {
        File(args.last).writeAsBytesSync([0xFF, 0xD8, 0xFF, 9]);
      }))
      ..add(ffmpegWrites());
    expect((await writer.writeTrack(t.id, cover: cover)).outcome,
        FileTagOutcome.written);
    expect(runner.calls.first.arguments,
        containsAllInOrder(['-i', cover.path, '-c:v', 'mjpeg']));
    expect(runner.calls.last.arguments, contains('ffmetadata'));
  });

  test('formats that cannot hold the tags are left alone, even in a batch',
      () async {
    final wav = await importedBytes('w.wav', List.generate(300, (i) => i % 7));
    await imported(); // tone.mp3, already tagged
    await repo.editTags([wav.id], const TagEdit(title: Value('New')));
    final r = await writer.writeTrack(wav.id);
    expect(r.outcome, FileTagOutcome.unsupported);
    expect(r.reason, contains('.wav'));
    expect(await writer.whyNotWritable(wav.id), contains('.wav'));
    final progress = await writer.writeAll().toList();
    expect(progress.last.total, 1); // only the mp3
    expect(runner.calls, isEmpty);
    expect(FileTagWriter.writableFormats, isNot(contains('aac')));
  });

  test('a batch skips files whose tags cannot be read', () async {
    final t = await importedBytes('s.opus', List.generate(300, (i) => i % 256));
    await repo.editTags([t.id], const TagEdit(title: Value('New')));
    expect((await writer.writeTrack(t.id, batch: true)).outcome,
        FileTagOutcome.unsupported);
    final progress = await writer.writeAll().toList();
    expect(progress.last.done, 1);
    expect(progress.last.written + progress.last.failed, 0);
    expect(runner.calls, isEmpty);
  });

  test('FFmpeg writing the same bytes is "same", not a failure', () async {
    final t = await imported();
    await repo.editTags([t.id], const TagEdit(title: Value('Other')));
    runner.script.add(FakeRun(effect: (args) async {
      await File(args[args.indexOf('-i') + 1]).copy(args.last);
    }));
    final r = await writer.writeTrack(t.id);
    expect(r.outcome, FileTagOutcome.same);
    expect((await repo.trackById(t.id))!.contentHash, t.contentHash);
    expect(Directory(p.join(tmp.path, 'jobs')).listSync(), isEmpty);
  });

  test('a folder file that cannot be replaced: nothing changes, no .part left',
      () async {
    final t = await imported(mode: ImportMode.reference);
    final path = p.join(music, 'a.mp3');
    await writer.setWriteFolderFiles(true);
    await repo.editTags([t.id], const TagEdit(album: Value('Tests')));
    final before = (await db.select(db.localFiles).get()).single;
    runner.script.add(FakeRun(effect: (args) async {
      await ffmpegWrites().effect!(args);
      // Stands for a file Windows will not let go of: the rename fails.
      File(path).deleteSync();
      Directory(path).createSync();
      File(p.join(path, 'x')).writeAsStringSync('x');
    }));
    final r = await writer.writeTrack(t.id);
    expect(r.outcome, FileTagOutcome.failed);
    expect(r.reason, FileTagWriter.busyMessage);
    expect(File('$path.part').existsSync(), isFalse);
    final row = (await db.select(db.localFiles).get()).single;
    expect(row.contentHash, before.contentHash);
    expect(row.size, before.size);
    final after = (await repo.trackById(t.id))!;
    expect(after.contentHash, t.contentHash);
    expect(after.originalHash, isNull);
  });

  test("an old store copy that can't be deleted yet: success, removed later",
      () async {
    final t = await imported();
    final old = File(store.objectPath(t.contentHash, 'mp3'));
    await repo.editTags([t.id], const TagEdit(title: Value('Locked')));
    Process.runSync('chmod', ['555', old.parent.path]);
    addTearDown(() => Process.runSync('chmod', ['755', old.parent.path]));
    runner.script.add(ffmpegWrites());
    final r = await writer.writeTrack(t.id);
    expect(r.outcome, FileTagOutcome.written, reason: r.reason);
    final after = (await repo.trackById(t.id))!;
    expect(after.contentHash, isNot(t.contentHash));
    expect(old.existsSync(), isTrue);

    Process.runSync('chmod', ['755', old.parent.path]);
    expect(await FileSync(db: db, store: store).removeDeleted(), 1);
    expect(old.existsSync(), isFalse);
    expect(File(store.objectPath(after.contentHash, 'mp3')).existsSync(), isTrue);
  }, skip: Platform.isWindows ? 'chmod' : false);

  test('why a song cannot be written here', () async {
    final stored = await imported();
    expect(await writer.whyNotWritable(stored.id), isNull);
    await db.delete(db.localFiles).go();
    expect(await writer.whyNotWritable(stored.id), contains('another device'));

    File('test/fixtures/audio/tone.mp3').copySync(p.join(music, 'b.mp3'));
    await File(p.join(music, 'b.mp3')).writeAsBytes([7], mode: FileMode.append);
    final r = await importer.importFile(p.join(music, 'b.mp3'),
        mode: ImportMode.reference);
    expect(await writer.whyNotWritable(r.trackId!), contains('folders'));
  });

  test('the batch belongs to the writer and reports its progress', () async {
    final a = await imported();
    await repo.editTags([a.id], const TagEdit(genre: Value('Batch')));
    runner.script.add(ffmpegWrites());
    final first = writer.startWriteAll();
    expect(identical(writer.startWriteAll(), first), isTrue);
    expect(writer.batchRunning, isNotNull);
    final p = await first;
    expect(p.finished, isTrue);
    expect(p.written, 1);
    expect(writer.batchProgress.value!.finished, isTrue);
    expect(writer.batchRunning, isNull);
  });
}
