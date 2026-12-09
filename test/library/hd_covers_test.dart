import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/file_tag_writer.dart';
import 'package:snyby/library/hd_covers.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/tag_reader.dart';

import '../download/fake_runner.dart';
import 'cover_cache_test.dart' show jpegHeader;

/// Serves [image] for every link not in [missing]; records what was asked.
class _FakeFetcher implements Fetcher {
  _FakeFetcher(this.image, {this.missing = const {}});
  final List<int> image;
  final Set<String> missing;
  final asked = <String>[];

  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress,
      int? maxBytes}) async {
    asked.add('$uri');
    if (missing.contains('$uri')) throw FetchException('HTTP 404');
    await into.writeAsBytes(image);
    return 'hash';
  }

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async => '';
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late Importer importer;
  late FakeRunner runner;
  late FileTagWriter writer;
  late String trackId;

  /// FFmpeg as far as these tests care: the output is the input with a few
  /// more bytes, so its hash changes.
  FakeRun ffmpegWrites() => FakeRun(effect: (args) async {
        final out = File(args.last);
        await File(args[args.indexOf('-i') + 1]).copy(out.path);
        await out.writeAsBytes(List.filled(32, 0), mode: FileMode.append);
      });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('hdc');
    final music = p.join(tmp.path, 'music');
    Directory(music).createSync(recursive: true);
    File('test/fixtures/audio/tone.mp3').copySync(p.join(music, 'a.mp3'));
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    final store = ContentStore(p.join(tmp.path, 'lib'));
    importer =
        Importer(db: db, repo: repo, store: store, tags: MetadataTagReader());
    runner = FakeRunner();
    writer = FileTagWriter(
        db: db,
        repo: repo,
        store: store,
        importer: importer,
        runner: runner,
        ffmpeg: () async => 'ffmpeg.exe',
        jobsRoot: Directory(p.join(tmp.path, 'jobs')));
    final r = await importer.importFile(p.join(music, 'a.mp3'),
        mode: ImportMode.copy);
    trackId = r.trackId!;
    final w = await repo.addWanted(const NewWanted(
        sourceKey: 'ytm:abc',
        title: 'Tone',
        coverUrl: 'https://lh3.googleusercontent.com/c=w120-h120-l90-rj'));
    await repo.resolveWanted(w.id, trackId);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  HdCoverService service(_FakeFetcher fetcher, Uint8List? current) =>
      HdCoverService(
        db: db,
        fetcher: fetcher,
        writer: writer,
        runner: runner,
        ffmpeg: () async => 'ffmpeg.exe',
        jobsRoot: Directory(p.join(tmp.path, 'jobs')),
        currentCover: (_) async => current,
      );

  test('lists downloaded songs with a cover link', () async {
    final s = service(_FakeFetcher(jpegHeader(1200, 1200)), null);
    expect(await s.candidates(), [
      (trackId, 'https://lh3.googleusercontent.com/c=w120-h120-l90-rj'),
    ]);
  });

  test('writes the HD cover into a song with a small one', () async {
    final fetcher = _FakeFetcher(jpegHeader(1200, 1200));
    runner.script.add(ffmpegWrites());
    final s = service(fetcher, jpegHeader(120, 120));
    final before = (await repo.trackById(trackId))!.contentHash;

    final done = await s.start();
    expect(done.finished, isTrue);
    expect(done.total, 1);
    expect(done.updated, 1);
    expect(fetcher.asked,
        ['https://lh3.googleusercontent.com/c=w1200-h1200-l90-rj']);
    // The cover went to FFmpeg, and the file changed.
    expect(runner.calls.single.arguments, contains('attached_pic'));
    expect((await repo.trackById(trackId))!.contentHash, isNot(before));
    expect(s.progress.value!.updated, 1);
  });

  test('leaves HD covers alone', () async {
    final fetcher = _FakeFetcher(jpegHeader(1200, 1200));
    final s = service(fetcher, jpegHeader(544, 544));
    expect(await s.updateTrack(trackId, 'https://lh3.googleusercontent.com/c'),
        HdCoverOutcome.alreadyHd);
    expect(fetcher.asked, isEmpty);
    expect(runner.calls, isEmpty);
  });

  test('keeps the cover when the fetched one is not larger', () async {
    final fetcher = _FakeFetcher(jpegHeader(120, 120));
    final s = service(fetcher, jpegHeader(226, 226));
    expect(
        await s.updateTrack(
            trackId, 'https://lh3.googleusercontent.com/c=w120-h120'),
        HdCoverOutcome.noBetter);
    expect(runner.calls, isEmpty);
  });

  test('cancel stops before the next song', () async {
    final s = service(_FakeFetcher(jpegHeader(1200, 1200)), null);
    final run = s.start();
    s.cancel();
    final done = await run;
    expect(done.cancelled, isTrue);
    expect(done.updated, 0);
    expect(runner.calls, isEmpty);
  });
}
