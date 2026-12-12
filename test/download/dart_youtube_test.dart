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
  final userAgents = <String?>[];
  final paths = <String>[];
  bool ignoreRange = false;

  /// Paths whose ranges from this byte on are refused with 403, as YouTube
  /// does for a URL that wants a PO token (the first megabyte only).
  final refuseFrom = <String, int>{};

  /// Answers the n-th request (0-based) with this status, or drops the
  /// connection when -1.
  final failures = <int, int>{};

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/audio');
  Uri at(String path) => Uri.parse('http://127.0.0.1:${_server.port}/$path');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final n = ranges.length;
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      userAgents.add(req.headers.value(HttpHeaders.userAgentHeader));
      paths.add(req.uri.path.substring(1));
      final res = req.response;
      final limit = refuseFrom[req.uri.path.substring(1)];
      final start = range == null
          ? 0
          : int.tryParse(RegExp(r'bytes=(\d+)').firstMatch(range)?[1] ?? '') ?? 0;
      final fail = limit != null && (start >= limit || range == null)
          ? 403
          : failures[n];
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
  FakeSource(this.streams, {this.later = const []});
  final List<AudioStream> streams;

  /// What attempts 1, 2… return (the last one repeats).
  final List<List<AudioStream>> later;
  final asked = <String>[];
  final attempts = <int>[];
  Object? error;

  @override
  Future<List<AudioStream>> audioStreams(String videoId,
      {int attempt = 0}) async {
    asked.add(videoId);
    attempts.add(attempt);
    final e = error;
    if (e != null) throw e;
    if (attempt == 0 || later.isEmpty) return streams;
    return later[min(attempt, later.length) - 1];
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

    test('403 is a refused URL, not a bot check; 429 is; 404 a failure',
        () async {
      server.failures[0] = 403;
      await expectLater(
          http().download(server.url, File(p.join(tmp.path, 'e'))),
          throwsA(isA<StreamRefusedException>()
              .having((e) => e.statusCode, 'status', 403)));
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

    test('sends the given headers with every range', () async {
      await http().download(server.url, File(p.join(tmp.path, 'ua')),
          headers: {'User-Agent': 'client-ua/1.0'});
      expect(server.userAgents, ['client-ua/1.0', 'client-ua/1.0', 'client-ua/1.0']);
    });

    test('ranges stay at 10 MB by default', () {
      expect(RangedDownloader().chunk, 10 * 1024 * 1024);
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
        ..error = DownloadException(DownloadErrorKind.botCheck, 'not a bot');
      await expectLater(
          DartYoutubeDownloader(failing, RangedDownloader())
              .fetch(_wanted('ytm:dQw4w9WgXcQ'), job),
          kind(DownloadErrorKind.botCheck));
    });
  });

  group('a refused stream URL (403)', () {
    late Directory tmp;
    late RangeServer server;
    final body = List<int>.generate(3000, (i) => i % 253);

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('snyby_dyt403_');
      server = RangeServer(body);
      await server.start();
    });
    tearDown(() async {
      await server.stop();
      await tmp.delete(recursive: true);
    });

    AudioStream aac(String path, {int tag = 140}) => AudioStream(
        url: server.at(path),
        container: 'mp4',
        codec: 'mp4a.40.2',
        bitrate: 128000,
        size: body.length,
        tag: tag,
        headers: const {'User-Agent': 'client-ua/1.0'});

    DartYoutubeDownloader downloader(FakeSource source) =>
        DartYoutubeDownloader(
            source,
            RangedDownloader(
                chunk: 1000, timeout: const Duration(seconds: 5)));

    test('a fresh URL of the same format goes on from where it stopped',
        () async {
      server.refuseFrom['old'] = 1000; // the first chunk only, then 403
      final source = FakeSource([aac('old')], later: [
        [aac('new')],
      ]);
      final job = Directory(p.join(tmp.path, 'job'));
      final f = await downloader(source).fetch(_wanted('ytm:dQw4w9WgXcQ'), job);
      expect(await f.readAsBytes(), body);
      expect(source.attempts, [0, 1]);
      expect(server.paths, ['old', 'old', 'new', 'new']);
      expect(server.ranges, [
        'bytes=0-999', 'bytes=1000-1999', // refused
        'bytes=1000-1999', 'bytes=2000-2999',
      ]);
      expect(server.userAgents.toSet(), {'client-ua/1.0'});
    });

    test('another format starts over', () async {
      server.refuseFrom['old'] = 1000;
      final source = FakeSource([aac('old')], later: [
        [aac('new', tag: 139)],
      ]);
      final job = Directory(p.join(tmp.path, 'job'));
      final f = await downloader(source).fetch(_wanted('ytm:dQw4w9WgXcQ'), job);
      expect(await f.readAsBytes(), body);
      expect(server.ranges.sublist(2), ['bytes=0-999', 'bytes=1000-1999',
          'bytes=2000-2999']);
    });

    test('refused everywhere: a failure to retry later, never a bot check',
        () async {
      server.refuseFrom['old'] = 0;
      final source = FakeSource([aac('old')]);
      final job = Directory(p.join(tmp.path, 'job'));
      await expectLater(
          downloader(source).fetch(_wanted('ytm:dQw4w9WgXcQ'), job),
          throwsA(isA<DownloadException>()
              .having((e) => e.kind, 'kind', DownloadErrorKind.failed)
              .having((e) => e.message, 'message', contains('403'))));
      // The first URL, then two fresh ones: three tries in all.
      expect(source.attempts, [0, 1, 2]);
      expect(server.paths, ['old', 'old', 'old']);
    });

    test('429 is a bot check at once', () async {
      server.failures[0] = 429;
      final source = FakeSource([aac('old')]);
      final job = Directory(p.join(tmp.path, 'job'));
      await expectLater(
          downloader(source).fetch(_wanted('ytm:dQw4w9WgXcQ'), job),
          throwsA(isA<DownloadException>()
              .having((e) => e.kind, 'kind', DownloadErrorKind.botCheck)));
      expect(source.attempts, [0]);
    });
  });

  group('ExplodeStreamSource', () {
    test('a refused URL asks the clients in another order', () {
      expect(ExplodeStreamSource.rotate(['a', 'b'], 0), ['a', 'b']);
      expect(ExplodeStreamSource.rotate(['a', 'b'], 1), ['b', 'a']);
      expect(ExplodeStreamSource.rotate(['a', 'b'], 2), ['a', 'b']);
    });

    test('clients that serve whole files without a PO token, with their UA',
        () {
      final names = [
        for (final c in ExplodeStreamSource.defaultClients)
          ((c.payload['context'] as Map<String, dynamic>)['client']
              as Map<String, dynamic>)['clientName'],
      ];
      expect(names, ['IOS_PRODUCER', 'VISIONOS']);
      expect(ExplodeStreamSource.userAgentOf(ExplodeStreamSource.iosProducer),
          startsWith('com.google.ios.youtubeproducer/'));
      expect(ExplodeStreamSource.userAgentOf(ExplodeStreamSource.visionOs),
          startsWith('Mozilla/5.0'));
    });

    test("the clients' errors together", () {
      final bot = yt.VideoUnplayableException(
          'Sign in to confirm you\u2019re not a bot');
      final gone = yt.VideoUnavailableException('gone');
      expect(combineErrorKinds([bot, bot]), DownloadErrorKind.botCheck);
      expect(combineErrorKinds([gone, gone]), DownloadErrorKind.unavailable);
      // One client refuses, the other says it is gone: try again later.
      expect(combineErrorKinds([bot, gone]), DownloadErrorKind.failed);
      expect(combineErrorKinds([gone, const SocketException('down')]),
          DownloadErrorKind.network);
      expect(
          combineErrorKinds(
              [gone, yt.RequestLimitExceededException('429')]),
          DownloadErrorKind.botCheck);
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
    // "bot" inside other words is no bot check.
    expect(
        classifyExplodeError(
            yt.YoutubeExplodeException('both clients failed (robots)')),
        DownloadErrorKind.failed);
    // youtube_explode_dart's own check of the first URL.
    expect(
        classifyExplodeError(yt.YoutubeExplodeException(
            'Video x returned 403 (stream: 140)')),
        DownloadErrorKind.failed);
    // An age gate: waiting will not help.
    expect(
        classifyExplodeError(yt.VideoUnplayableException(
            'Sign in to confirm your age. This video may be inappropriate '
            'for some users.')),
        DownloadErrorKind.unavailable);
    expect(classifyExplodeError(yt.TransientFailureException('500')),
        DownloadErrorKind.network);
  });
}
