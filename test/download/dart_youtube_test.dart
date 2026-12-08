import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/data/db/database.dart';
import 'package:snyby/download/dart_youtube.dart';
import 'package:snyby/download/youtube_downloader.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

AudioStream _s(String container, String codec, int kbps, {String? url}) =>
    AudioStream(
      url: Uri.parse(url ?? 'https://example.invalid/$codec/$kbps'),
      container: container,
      codec: codec,
      bitrate: kbps * 1000,
    );

/// Serves [body] with Range support; [onRequest] can answer instead.
class RangeServer {
  RangeServer(this.body);
  final List<int> body;
  late HttpServer _server;
  final ranges = <String?>[];
  bool ignoreRange = false;

  /// Answers the n-th request (0-based) with this status, or drops the
  /// connection when -1.
  final failures = <int, int>{};

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/audio');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final n = ranges.length;
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      final res = req.response;
      final fail = failures[n];
      if (fail == -1) {
        final socket = await res.detachSocket(writeHeaders: false);
        await socket.close();
        return;
      }
      if (fail != null) {
        res.statusCode = fail;
        await res.close();
        return;
      }
      final m = range == null || ignoreRange
          ? null
          : RegExp(r'bytes=(\d+)-(\d+)?').firstMatch(range);
      if (m == null) {
        res.contentLength = body.length;
        res.add(body);
        await res.close();
        return;
      }
      final from = int.parse(m[1]!);
      if (from >= body.length) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        await res.close();
        return;
      }
      final to = min(int.tryParse(m[2] ?? '') ?? body.length - 1,
          body.length - 1);
      res.statusCode = HttpStatus.partialContent;
      res.headers
          .set(HttpHeaders.contentRangeHeader, 'bytes $from-$to/${body.length}');
      res.contentLength = to - from + 1;
      res.add(body.sublist(from, to + 1));
      await res.close();
    });
  }

  Future<void> stop() => _server.close(force: true);
}

class FakeSource implements AudioStreamSource {
  FakeSource(this.streams);
  final List<AudioStream> streams;
  final asked = <String>[];
  Object? error;

  @override
  Future<List<AudioStream>> audioStreams(String videoId) async {
    asked.add(videoId);
    final e = error;
    if (e != null) throw e;
    return streams;
  }
}

WantedSong _wanted(String sourceKey) => WantedSong(
      id: 'w1',
      hlc: '',
      deleted: false,
      sourceKey: sourceKey,
      title: 'Song',
      artist: 'Artist',
      album: '',
      durationMs: 0,
      addedAt: 0,
      addedBy: 'phone',
      stateHlc: '',
      state: 'wanted',
    );

void main() {
  group('pickAudioStream', () {
    test('AAC at the highest bitrate, then Opus', () {
      final streams = [
        _s('webm', 'opus', 160),
        _s('mp4', 'mp4a.40.5', 48),
        _s('mp4', 'mp4a.40.2', 128),
        _s('webm', 'opus', 70),
      ];
      final best = pickAudioStream(streams)!;
      expect(best.codec, 'mp4a.40.2');
      expect(best.extension, 'm4a');
      expect(pickAudioStream(streams, preferAac: false)!.bitrate, 160000);
      expect(pickAudioStream([_s('webm', 'opus', 70)])!.extension, 'webm');
      expect(pickAudioStream([]), isNull);
    });
  });

  group('RangedDownloader', () {
    late Directory tmp;
    late RangeServer server;
    final body = List<int>.generate(2500, (i) => i % 251);

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('snyby_ranged_');
      server = RangeServer(body);
      await server.start();
    });
    tearDown(() async {
      await server.stop();
      await tmp.delete(recursive: true);
    });

    RangedDownloader http() => RangedDownloader(
        chunk: 1000, timeout: const Duration(seconds: 5), retries: 2);

    test('downloads in ranges; the size comes from the first answer',
        () async {
      final progress = <int>[];
      final f = await http().download(server.url, File(p.join(tmp.path, 'a')),
          onProgress: (pr) => progress.add(pr.received));
      expect(await f.readAsBytes(), body);
      expect(server.ranges,
          ['bytes=0-999', 'bytes=1000-1999', 'bytes=2000-2499']);
      expect(progress.last, 2500);
    });

    test('resumes from what is on disk, with a known size', () async {
      final file = File(p.join(tmp.path, 'b'))
        ..writeAsBytesSync(body.sublist(0, 1200));
      await http().download(server.url, file, size: body.length);
      expect(await file.readAsBytes(), body);
      expect(server.ranges, ['bytes=1200-2199', 'bytes=2200-2499']);
    });

    test('a server ignoring ranges: starts over, one request', () async {
      server.ignoreRange = true;
      final file = File(p.join(tmp.path, 'c'))..writeAsBytesSync([1, 2, 3]);
      await http().download(server.url, file);
      expect(await file.readAsBytes(), body);
      expect(server.ranges, hasLength(1));
    });

    test('a dropped connection is retried', () async {
      server.failures[1] = -1;
      final f = await http().download(server.url, File(p.join(tmp.path, 'd')),
          size: body.length);
      expect(await f.readAsBytes(), body);
      // The dropped range is asked again; nothing is downloaded twice.
      expect(server.ranges,
          ['bytes=0-999', 'bytes=1000-1999', 'bytes=1000-1999', 'bytes=2000-2499']);
    });

    test('403 and 429 are bot checks; 404 a failure', () async {
      server.failures[0] = 403;
      await expectLater(
          http().download(server.url, File(p.join(tmp.path, 'e'))),
          throwsA(isA<DownloadException>()
              .having((e) => e.kind, 'kind', DownloadErrorKind.botCheck)));
      server.failures[1] = 429;
      await expectLater(
          http().download(server.url, File(p.join(tmp.path, 'f'))),
          throwsA(isA<DownloadException>()
              .having((e) => e.kind, 'kind', DownloadErrorKind.botCheck)));
      server.failures[2] = 404;
      await expectLater(
          http().download(server.url, File(p.join(tmp.path, 'g'))),
          throwsA(isA<DownloadException>()
              .having((e) => e.kind, 'kind', DownloadErrorKind.failed)));
    });

    test('cancel stops the download', () async {
      final cancel = Completer<void>()..complete();
      await expectLater(
          http().download(server.url, File(p.join(tmp.path, 'h')),
              cancel: cancel.future),
          throwsA(isA<DownloadException>()
              .having((e) => e.kind, 'kind', DownloadErrorKind.cancelled)));
    });
  });

  group('DartYoutubeDownloader', () {
    late Directory tmp;
    late RangeServer server;
    final body = List<int>.generate(300, (i) => i % 256);

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('snyby_dyt_');
      server = RangeServer(body);
      await server.start();
    });
    tearDown(() async {
      await server.stop();
      await tmp.delete(recursive: true);
    });

    test('fetches the best audio stream into the job dir', () async {
      final source = FakeSource([
        _s('webm', 'opus', 160, url: 'http://127.0.0.1:1/never'),
        AudioStream(
            url: server.url,
            container: 'mp4',
            codec: 'mp4a.40.2',
            bitrate: 128000,
            size: body.length),
      ]);
      final d = DartYoutubeDownloader(source, RangedDownloader());
      final job = Directory(p.join(tmp.path, 'job'));
      final f = await d.fetch(_wanted('ytm:dQw4w9WgXcQ'), job);
      expect(source.asked, ['dQw4w9WgXcQ']);
      expect(p.equals(p.dirname(f.path), job.path), isTrue);
      expect(p.basename(f.path), 'dQw4w9WgXcQ.m4a');
      expect(await f.readAsBytes(), body);
    });

    test('bad source keys, no stream, source errors', () async {
      final d = DartYoutubeDownloader(FakeSource([]), RangedDownloader());
      final job = Directory(p.join(tmp.path, 'job'));
      Matcher kind(DownloadErrorKind k) => throwsA(
          isA<DownloadException>().having((e) => e.kind, 'kind', k));
      await expectLater(d.fetch(_wanted('slsk:x'), job),
          kind(DownloadErrorKind.unavailable));
      await expectLater(d.fetch(_wanted('ytm:../../etc'), job),
          kind(DownloadErrorKind.unavailable));
      await expectLater(d.fetch(_wanted('ytm:dQw4w9WgXcQ'), job),
          kind(DownloadErrorKind.unavailable));

      final failing = FakeSource([])
        ..error = DownloadException(DownloadErrorKind.botCheck, 'bot');
      await expectLater(
          DartYoutubeDownloader(failing, RangedDownloader())
              .fetch(_wanted('ytm:dQw4w9WgXcQ'), job),
          kind(DownloadErrorKind.botCheck));
    });
  });

  test('youtube_explode_dart errors are classified', () {
    expect(classifyExplodeError(yt.RequestLimitExceededException('429')),
        DownloadErrorKind.botCheck);
    expect(classifyExplodeError(yt.VideoUnavailableException('gone')),
        DownloadErrorKind.unavailable);
    expect(
        classifyExplodeError(yt.VideoUnplayableException(
            'Sign in to confirm you’re not a bot')),
        DownloadErrorKind.botCheck);
    expect(classifyExplodeError(const SocketException('down')),
        DownloadErrorKind.network);
    expect(classifyExplodeError(StateError('?')), DownloadErrorKind.failed);
  });
}
