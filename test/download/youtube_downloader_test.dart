import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/download/youtube_downloader.dart';

import 'fake_runner.dart';

const _id = 'khnokW3Mw24';
const _tools = YtDlpTools(
    ytDlp: '/tools/yt-dlp.exe', deno: '/tools/deno.exe', ffmpeg: '/tools/ffmpeg');

void main() {
  late Directory tmp;
  late Directory job;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_ytdlp_');
    job = Directory(p.join(tmp.path, 'job-1'));
  });
  tearDown(() => tmp.delete(recursive: true));

  YoutubeDownloader downloader(FakeRunner r) =>
      YoutubeDownloader(r, () async => _tools,
          timeout: const Duration(milliseconds: 300));

  /// A yt-dlp run that writes the file and prints its path.
  FakeRun success({String? printPath, List<String> progress = const []}) =>
      FakeRun(
        effect: (_) => File(p.join(job.path, '$_id.opus')).writeAsString('audio'),
        stdout: [...progress, printPath ?? p.join(job.path, '$_id.opus')],
      );

  test('argv: no config, no plugins, deno, audio only, file in the job dir',
      () {
    final args = YoutubeDownloader.arguments(_id, job, _tools);
    expect(args.sublist(0, 2), ['--ignore-config', '--no-plugin-dirs']);
    expect(args, containsAllInOrder(['--js-runtimes', 'deno:/tools/deno.exe']));
    expect(args, containsAllInOrder(['--ffmpeg-location', '/tools/ffmpeg']));
    expect(args, containsAllInOrder(['-f', 'bestaudio', '-x']));
    expect(args, contains('--embed-metadata'));
    // No extra thumbnail fetch: the catalog tagger sets the cover.
    expect(args, isNot(contains('--embed-thumbnail')));
    expect(args, containsAllInOrder(['--sleep-requests', '1']));
    // No cookies, no account, no other client tricks.
    expect(args.where((a) => a.contains('cookies')), isEmpty);
    expect(args, containsAllInOrder(['-o', p.join(job.path, '%(id)s.%(ext)s')]));
    // The URL comes last, after "--", so it can never be read as an option.
    expect(args.sublist(args.length - 2),
        ['--', 'https://music.youtube.com/watch?v=$_id']);
  });

  test('downloads, reports progress, returns the file', () async {
    final r = FakeRunner([
      success(progress: [
        '[snyby] 1024 4096 NA 2048.5',
        '[snyby] 4096 NA 4100 NA',
      ]),
    ]);
    final seen = <DownloadProgress>[];
    final f = await downloader(r).download(_id, job, onProgress: seen.add);
    expect(f.path, p.join(job.path, '$_id.opus'));
    expect(r.calls.single.executable, '/tools/yt-dlp.exe');
    expect(seen.map((s) => s.received), [1024, 4096]);
    expect(seen.first.fraction, 0.25);
    expect(seen.first.bytesPerSecond, 2048.5);
    expect(seen.last.total, 4100); // estimate when the total is unknown
  });

  test('a file reported outside the job dir is refused', () async {
    final r = FakeRunner([success(printPath: p.join(tmp.path, 'elsewhere.opus'))]);
    await expectLater(downloader(r).download(_id, job),
        throwsA(isA<DownloadException>()));
  });

  test('a reported file that does not exist is refused', () async {
    final r = FakeRunner([
      FakeRun(stdout: [p.join(job.path, '$_id.opus')]),
    ]);
    await expectLater(downloader(r).download(_id, job),
        throwsA(isA<DownloadException>()));
  });

  test('a bad video id is refused before running anything', () async {
    final r = FakeRunner();
    await expectLater(downloader(r).download('--exec rm', job),
        throwsA(isA<DownloadException>()));
    expect(r.calls, isEmpty);
  });

  Future<DownloadErrorKind> kindOf(FakeRun run) async {
    try {
      await downloader(FakeRunner([run])).download(_id, job);
    } on DownloadException catch (e) {
      return e.kind;
    }
    fail('no error');
  }

  test('errors are classified', () async {
    expect(
        await kindOf(FakeRun(exitCode: 1, stderr: [
          "ERROR: [youtube] $_id: Sign in to confirm you're not a bot. "
              'Use --cookies-from-browser or --cookies for the authentication.',
        ])),
        DownloadErrorKind.botCheck);
    expect(
        await kindOf(FakeRun(
            exitCode: 1,
            stderr: ['ERROR: unable to download video data: HTTP Error 429: Too Many Requests'])),
        DownloadErrorKind.botCheck);
    expect(
        await kindOf(FakeRun(
            exitCode: 1, stderr: ['ERROR: [youtube] $_id: Video unavailable'])),
        DownloadErrorKind.unavailable);
    expect(
        await kindOf(FakeRun(exitCode: 1, stderr: [
          'ERROR: [youtube] $_id: Unable to download webpage: '
              '<urlopen error [Errno 11001] getaddrinfo failed>'
        ])),
        DownloadErrorKind.network);
    expect(await kindOf(FakeRun(exitCode: 2, stderr: ['ERROR: something odd'])),
        DownloadErrorKind.failed);
  });

  group('classify (real-looking yt-dlp stderr)', () {
    const botWarning = "WARNING: [youtube] $_id: Sign in to confirm you're "
        'not a bot. This helps protect our community. Learn more';

    DownloadException c(List<String> lines) =>
        YoutubeDownloader.classify(lines.join('\n'));

    test('a bot warning, then a success: one run, no error', () async {
      final r = FakeRunner([
        FakeRun(
          effect: (_) =>
              File(p.join(job.path, '$_id.opus')).writeAsString('audio'),
          stdout: [p.join(job.path, '$_id.opus')],
          stderr: [
            botWarning,
            'WARNING: [youtube] $_id: Some tv client https formats have '
                'been skipped as they are missing a url.',
          ],
        ),
      ]);
      final f = await downloader(r).download(_id, job);
      expect(f.existsSync(), isTrue);
      expect(r.calls, hasLength(1));
    });

    test('a bot warning, then an unrelated error is not a bot check', () {
      final e = c([
        botWarning,
        'ERROR: Postprocessing: audio conversion failed: Error opening '
            'output files: Invalid argument',
      ]);
      expect(e.kind, DownloadErrorKind.failed);
      expect(e.message, startsWith('ERROR: Postprocessing'));

      expect(
          c([
            botWarning,
            'ERROR: [youtube] $_id: Video unavailable. This video is no '
                'longer available because the YouTube account associated '
                'with this video has been terminated.',
          ]).kind,
          DownloadErrorKind.unavailable);

      expect(
          c([
            botWarning,
            'ERROR: [youtube] $_id: Unable to download webpage: <urlopen '
                'error [Errno 11001] getaddrinfo failed> (caused by '
                "URLError(gaierror(11001, 'getaddrinfo failed')))",
          ]).kind,
          DownloadErrorKind.network);
    });

    test('no format left after refused clients: retried, not "Not found"',
        () {
      final e = c([
        botWarning,
        'WARNING: [youtube] $_id: n challenge solving failed: Some formats '
            'may be missing.',
        'ERROR: [youtube] $_id: Requested format is not available. Use '
            '--list-formats for a list of available formats',
      ]);
      expect(e.kind, DownloadErrorKind.failed);
      // Without such warnings it really is not there.
      expect(
          c([
            'ERROR: [youtube] $_id: Requested format is not available. Use '
                '--list-formats for a list of available formats',
          ]).kind,
          DownloadErrorKind.unavailable);
    });

    test('a real bot check (ERROR line) is one', () {
      final e = c([
        botWarning,
        "ERROR: [youtube] $_id: Sign in to confirm you’re not a bot. "
            'Use --cookies-from-browser or --cookies for the authentication. '
            'See  https://github.com/yt-dlp/yt-dlp/wiki/FAQ#how-do-i-pass-'
            'cookies-to-yt-dlp  for how to manually pass cookies.',
      ]);
      expect(e.kind, DownloadErrorKind.botCheck);
      expect(e.message, contains('not a bot'));
      expect(
          c([
            "ERROR: [youtube] $_id: This content isn't available, try again "
                'later. The current session has been rate-limited by '
                'YouTube for up to an hour.',
          ]).kind,
          DownloadErrorKind.botCheck);
    });

    test('429 is a bot check', () {
      expect(
          c([
            '[download] Destination: x.webm',
            'ERROR: unable to download video data: HTTP Error 429: Too Many '
                'Requests',
          ]).kind,
          DownloadErrorKind.botCheck);
    });

    test('an age gate is no bot check: waiting will not help', () {
      expect(
          c([
            'ERROR: [youtube] $_id: Sign in to confirm your age. This video '
                'may be inappropriate for some users.',
          ]).kind,
          DownloadErrorKind.unavailable);
    });

    test('warnings alone never make a bot check', () {
      final e = c([botWarning, 'something went wrong']);
      expect(e.kind, DownloadErrorKind.failed);
      expect(e.message, 'something went wrong');
      expect(c([botWarning]).kind, DownloadErrorKind.failed);
      expect(c(const []).message, 'yt-dlp failed');
    });
  });

  test('cancel and timeout', () async {
    final cancel = Completer<void>();
    final run =
        downloader(FakeRunner([FakeRun(hang: true)])).download(_id, job, cancel: cancel.future);
    cancel.complete();
    await expectLater(
        run,
        throwsA(isA<DownloadException>()
            .having((e) => e.kind, 'kind', DownloadErrorKind.cancelled)));

    await expectLater(
        downloader(FakeRunner([FakeRun(hang: true)])).download(_id, job),
        throwsA(isA<DownloadException>()
            .having((e) => e.kind, 'kind', DownloadErrorKind.network)));
  });
}
