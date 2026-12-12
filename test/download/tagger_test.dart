import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/cover_url.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/download/tagger.dart';

import 'fake_runner.dart';

const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4];

void main() {
  late Directory job;
  late HttpServer server;
  late IoFetcher fetcher;
  var serveCover = true;
  List<int> cover = _jpeg;

  setUp(() async {
    job = await Directory.systemTemp.createTemp('snyby_tag_');
    serveCover = true;
    cover = _jpeg;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (serveCover) {
        req.response.add(cover);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    fetcher = IoFetcher();
  });
  tearDown(() async {
    fetcher.close();
    await server.close(force: true);
    await job.delete(recursive: true);
  });

  /// ffmpeg stand-in: writes its output file (the last argument).
  FakeRun ffmpegOk() => FakeRun(
      effect: (args) => File(args.last).writeAsString('tagged audio'));

  const tags = SongTags(
    title: 'Get Lucky = 1; #1',
    artist: 'Daft Punk',
    album: 'Random Access Memories',
    albumArtist: 'Daft Punk',
    trackNo: 8,
    year: 2013,
  );

  CatalogTagger tagger(FakeRunner r) =>
      CatalogTagger(r, () async => '/tools/ffmpeg.exe', fetcher);

  test('opus: tags and cover go in the FFmetadata file, stream copy', () async {
    final audio = File(p.join(job.path, 'abc.opus'))..writeAsStringSync('a');
    final r = FakeRunner([ffmpegOk()]);
    final out = await tagger(r).tag(
        audio,
        SongTags(
            title: tags.title,
            artist: tags.artist,
            album: tags.album,
            trackNo: 8,
            year: 2013,
            coverUrl: 'http://127.0.0.1:${server.port}/cover.jpg'),
        job);
    // http is not https: the cover is skipped, never fetched.
    expect(out.path, p.join(job.path, 'tagged.opus'));
    final args = r.calls.single.arguments;
    expect(r.calls.single.executable, '/tools/ffmpeg.exe');
    expect(args, containsAllInOrder(['-c', 'copy']));
    expect(args, containsAllInOrder(['-map_metadata:s:a:0', '1:g']));
    // Every input reads local files only.
    for (var i = 0; i < args.length; i++) {
      if (args[i] != '-i') continue;
      final at = args.lastIndexOf('-protocol_whitelist', i);
      expect(at, greaterThanOrEqualTo(0));
      expect(args[at + 1], 'file,pipe');
      expect(args.sublist(at + 2, i), isNot(contains('-i')));
    }
    expect(args, isNot(contains('attached_pic')));
    final meta = File(p.join(job.path, 'tags.ffmeta')).readAsStringSync();
    expect(meta, startsWith(';FFMETADATA1\n'));
    // Upper-case Vorbis comment names: some readers know only those.
    expect(meta, contains(r'TITLE=Get Lucky \= 1\; \#1'));
    expect(meta, contains('ARTIST=Daft Punk'));
    expect(meta, contains('TRACKNUMBER=8'));
    expect(meta, contains('DATE=2013'));
    expect(meta, isNot(contains('title=')));
    expect(meta, isNot(contains('METADATA_BLOCK_PICTURE')));
  });

  group('with a cover', () {
    // The tagger only fetches https covers: a fetcher that sends the https
    // URL to the local server stands in for the real host.
    CatalogTagger coverTagger(FakeRunner r) => CatalogTagger(r,
        () async => '/tools/ffmpeg.exe', _RedirectFetcher(fetcher, server.port));

    test('opus gets a METADATA_BLOCK_PICTURE comment', () async {
      final audio = File(p.join(job.path, 'abc.opus'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk()]);
      await coverTagger(r).tag(audio,
          SongTags(title: 'X', coverUrl: 'https://lh3.googleusercontent.com/c=w544'), job);
      final meta = File(p.join(job.path, 'tags.ffmeta')).readAsStringSync();
      final line = meta
          .split('\n')
          .firstWhere((l) => l.startsWith('METADATA_BLOCK_PICTURE='));
      final block = base64.decode(line.substring(23).replaceAll(r'\=', '='));
      expect(block.sublist(0, 4), [0, 0, 0, 3]);
      expect(utf8.decode(block.sublist(8, 18)), 'image/jpeg');
      expect(block.sublist(block.length - _jpeg.length), _jpeg);
    });

    test('m4a gets an attached picture', () async {
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk()]);
      final out = await coverTagger(r).tag(audio,
          SongTags(title: 'X', coverUrl: 'https://lh3.googleusercontent.com/c=w544'), job);
      expect(p.extension(out.path), '.m4a');
      final args = r.calls.single.arguments;
      expect(args, containsAllInOrder(['-i', p.join(job.path, 'cover.jpg')]));
      expect(args, containsAllInOrder(['-map', '2:v', '-disposition:v:0', 'attached_pic']));
    });

    test('a cover that cannot be fetched is skipped, the song is tagged',
        () async {
      serveCover = false;
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk()]);
      await coverTagger(r).tag(audio,
          SongTags(title: 'X', coverUrl: 'https://lh3.googleusercontent.com/c'), job);
      expect(r.calls.single.arguments, isNot(contains('attached_pic')));
    });

    test('the HD version of a Google cover is asked first', () async {
      final redirect = _RedirectFetcher(fetcher, server.port);
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk()]);
      await CatalogTagger(r, () async => '/tools/ffmpeg.exe', redirect).tag(
          audio,
          const SongTags(
              title: 'X',
              coverUrl: 'https://lh3.googleusercontent.com/c=w120-h120-l90-rj'),
          job);
      expect(redirect.asked.map((u) => '$u'),
          ['https://lh3.googleusercontent.com/c=w1200-h1200-l90-rj']);
      expect(r.calls.single.arguments, contains('attached_pic'));
    });

    test('a video thumbnail: maxresdefault, then hqdefault, cropped square',
        () async {
      final redirect = _RedirectFetcher(fetcher, server.port,
          missing: {'/vi/dQw4w9WgXcQ/maxresdefault.jpg'});
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk(), ffmpegOk()]);
      await CatalogTagger(r, () async => '/tools/ffmpeg.exe', redirect).tag(
          audio,
          const SongTags(
              title: 'X',
              coverUrl: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/sddefault.jpg'),
          job);
      expect(redirect.asked.map((u) => u.path), [
        '/vi/dQw4w9WgXcQ/maxresdefault.jpg',
        '/vi/dQw4w9WgXcQ/hqdefault.jpg',
      ]);
      // First run: the crop, from cover.jpg to cover-square.jpg.
      final crop = r.calls.first.arguments;
      expect(crop, containsAllInOrder(['-i', p.join(job.path, 'cover.jpg')]));
      expect(crop, contains(startsWith('crop=')));
      expect(crop.last, p.join(job.path, 'cover-square.jpg'));
      // Then the tagging, with the square cover.
      expect(r.calls.last.arguments,
          containsAllInOrder(['-i', p.join(job.path, 'cover-square.jpg')]));
    });

    test('a failed crop keeps the video frame', () async {
      final redirect = _RedirectFetcher(fetcher, server.port);
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([FakeRun(exitCode: 1), ffmpegOk()]);
      await CatalogTagger(r, () async => '/tools/ffmpeg.exe', redirect).tag(
          audio,
          const SongTags(
              title: 'X',
              coverUrl: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'),
          job);
      expect(r.calls.last.arguments,
          containsAllInOrder(['-i', p.join(job.path, 'cover.jpg')]));
    });

    test('no catalog cover, or none fetched: the fallback one, squared',
        () async {
      for (final catalog in [null, 'https://lh3.googleusercontent.com/c']) {
        final redirect = _RedirectFetcher(fetcher, server.port,
            missing: {
              '/c',
              '/c=w1200-h1200-l90-rj',
              '/vi/dQw4w9WgXcQ/maxresdefault.jpg',
            });
        final audio = File(p.join(job.path, 'abc.m4a'))
          ..writeAsStringSync('a');
        final r = FakeRunner([ffmpegOk(), ffmpegOk()]);
        await CatalogTagger(r, () async => '/tools/ffmpeg.exe', redirect)
            .tag(
                audio,
                SongTags(
                    title: 'X',
                    coverUrl: catalog,
                    fallbackCoverUrl:
                        'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'),
                job);
        expect(redirect.asked.map((u) => u.path).last,
            '/vi/dQw4w9WgXcQ/hqdefault.jpg');
        expect(r.calls.first.arguments, contains(startsWith('crop=')));
        expect(r.calls.last.arguments,
            containsAllInOrder(['-i', p.join(job.path, 'cover-square.jpg')]));
      }
    });

    test('a catalog cover fetched: the fallback is not asked', () async {
      final redirect = _RedirectFetcher(fetcher, server.port);
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk()]);
      await CatalogTagger(r, () async => '/tools/ffmpeg.exe', redirect).tag(
          audio,
          const SongTags(
              title: 'X',
              coverUrl: 'https://lh3.googleusercontent.com/c',
              fallbackCoverUrl:
                  'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'),
          job);
      expect(redirect.asked.map((u) => u.host), ['lh3.googleusercontent.com']);
      expect(r.calls.single.arguments, contains('attached_pic'));
    });

    test('a cover from another host is never fetched', () async {
      final redirect = _RedirectFetcher(fetcher, server.port);
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk()]);
      await CatalogTagger(r, () async => '/tools/ffmpeg.exe', redirect).tag(
          audio,
          const SongTags(title: 'X', coverUrl: 'https://192.168.1.1/admin'),
          job);
      expect(redirect.asked, isEmpty);
      expect(r.calls.single.arguments, isNot(contains('attached_pic')));
    });

    test('a cover over 5 MiB is skipped', () async {
      cover = List.filled(kMaxCoverBytes + 1, 0);
      final audio = File(p.join(job.path, 'abc.m4a'))..writeAsStringSync('a');
      final r = FakeRunner([ffmpegOk()]);
      await coverTagger(r).tag(audio,
          SongTags(title: 'X', coverUrl: 'https://lh3.googleusercontent.com/c'), job);
      expect(r.calls.single.arguments, isNot(contains('attached_pic')));
      expect(File(p.join(job.path, 'cover.jpg')).existsSync(), isFalse);
    });
  });

  test('ffmpeg failing is a TagException', () async {
    final audio = File(p.join(job.path, 'abc.opus'))..writeAsStringSync('a');
    final r = FakeRunner([
      FakeRun(exitCode: 1, stderr: ['Invalid data found when processing input'])
    ]);
    await expectLater(tagger(r).tag(audio, tags, job),
        throwsA(isA<TagException>()));
  });

  test('ffmetadata escapes the special characters', () {
    expect(ffmetadata({'title': 'a=b;c#d\\e\nf'}),
        ';FFMETADATA1\ntitle=a\\=b\\;c\\#d\\\\e\\\nf\n');
  });

  test('ffmetadata: carriage returns and control characters', () {
    expect(ffmetadata({'lyrics': 'one\r\ntwo\rthree\u0000\u001b\tx'}),
        ';FFMETADATA1\nlyrics=one\\\ntwo\\\nthree\tx\n');
    expect(ffmetadata({'title': 'a\rb'}), isNot(contains('\r')));
  });

  test('picture block mime types', () {
    final png = flacPictureBlock([0x89, 0x50, 0x4E, 0x47, 0]);
    expect(utf8.decode(png.sublist(8, 17)), 'image/png');
  });
}

/// Sends every https request to the local test server instead.
class _RedirectFetcher implements Fetcher {
  _RedirectFetcher(this.inner, this.port, {this.missing = const {}});
  final Fetcher inner;
  final int port;

  /// Paths answered with a 404.
  final Set<String> missing;
  final asked = <Uri>[];
  Uri _local(Uri u) {
    asked.add(u);
    return Uri.parse('http://127.0.0.1:$port${u.path}');
  }

  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress,
      int? maxBytes}) async {
    final local = _local(uri);
    if (missing.contains(uri.path)) throw FetchException('HTTP 404');
    return inner.download(local, into,
        onProgress: onProgress, maxBytes: maxBytes);
  }
  @override
  Future<String> getText(Uri uri, {int? maxBytes}) =>
      inner.getText(_local(uri), maxBytes: maxBytes);
}
