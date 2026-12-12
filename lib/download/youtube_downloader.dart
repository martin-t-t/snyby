import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'process_runner.dart';

/// Why a download failed, as far as SnyBy needs to know.
enum DownloadErrorKind {
  /// YouTube asks to "confirm you're not a bot" or rate-limits: slow down.
  botCheck,

  /// Removed, private, blocked here or not a song: try another version.
  unavailable,

  /// No connection, DNS, timeouts: retry later.
  network,

  /// The user cancelled.
  cancelled,

  /// Anything else.
  failed,
}

class DownloadException implements Exception {
  DownloadException(this.kind, this.message);
  final DownloadErrorKind kind;
  final String message;
  @override
  String toString() => 'DownloadException(${kind.name}): $message';
}

class DownloadProgress {
  const DownloadProgress(this.received, this.total, {this.bytesPerSecond});
  final int received;
  final int? total;
  final double? bytesPerSecond;
  double? get fraction =>
      total == null || total == 0 ? null : (received / total!).clamp(0, 1);
}

/// Paths of the tools a download needs (from `ToolManager.ensure`).
class YtDlpTools {
  const YtDlpTools({required this.ytDlp, required this.deno, this.ffmpeg});
  final String ytDlp;
  final String deno;

  /// Needed for `-x` (audio only); without it yt-dlp keeps the container.
  final String? ffmpeg;
}

final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

bool isVideoId(String id) => _videoId.hasMatch(id);

/// Downloads one YouTube Music song's audio with yt-dlp (Windows, M3a).
class YoutubeDownloader {
  YoutubeDownloader(this.runner, this.tools,
      {this.timeout = const Duration(minutes: 15)});

  final ProcessRunner runner;
  final Future<YtDlpTools> Function() tools;
  final Duration timeout;

  static const _progressTag = '[snyby]';

  /// The exact argv for [videoId] (tested). One yt-dlp run per song: the
  /// catalog search already gave the video id, so nothing is probed first.
  static List<String> arguments(
          String videoId, Directory jobDir, YtDlpTools t) =>
      [
        '--ignore-config',
        '--no-plugin-dirs',
        '--no-playlist',
        '--newline',
        '--js-runtimes', 'deno:${t.deno}',
        if (t.ffmpeg != null) ...['--ffmpeg-location', t.ffmpeg!],
        '-f', 'bestaudio',
        '-x',
        // A short pause between yt-dlp's own requests to YouTube (page,
        // player clients, JS player): a burst is what trips the bot check.
        '--sleep-requests', '1',
        // Tags only. No --embed-thumbnail: that is one more fetch, and the
        // catalog tagger replaces the cover right after anyway.
        '--embed-metadata',
        '--progress-template',
        'download:$_progressTag %(progress.downloaded_bytes)s '
            '%(progress.total_bytes)s %(progress.total_bytes_estimate)s '
            '%(progress.speed)s',
        '--print', 'after_move:filepath',
        '-o', p.join(jobDir.path, '%(id)s.%(ext)s'),
        '--',
        'https://music.youtube.com/watch?v=$videoId',
      ];

  /// Downloads into [jobDir] and returns the audio file.
  Future<File> download(
    String videoId,
    Directory jobDir, {
    void Function(DownloadProgress progress)? onProgress,
    Future<void>? cancel,
  }) async {
    if (!isVideoId(videoId)) {
      throw DownloadException(DownloadErrorKind.failed, 'bad video id');
    }
    await jobDir.create(recursive: true);
    final t = await tools();
    String? printed;
    final r = await runner.run(
      t.ytDlp,
      arguments(videoId, jobDir, t),
      workingDirectory: jobDir.path,
      timeout: timeout,
      cancel: cancel,
      onStdout: (line) {
        if (line.startsWith(_progressTag)) {
          final pr = parseProgress(line.substring(_progressTag.length));
          if (pr != null) onProgress?.call(pr);
        } else if (line.trim().isNotEmpty) {
          printed = line.trim();
        }
      },
    );
    if (r.cancelled) {
      throw DownloadException(DownloadErrorKind.cancelled, 'cancelled');
    }
    if (r.timedOut) {
      throw DownloadException(DownloadErrorKind.network, 'timed out');
    }
    if (r.exitCode != 0) throw classify(r.stderr);

    final path = printed;
    if (path == null) {
      throw DownloadException(DownloadErrorKind.failed, 'no file reported');
    }
    // Only ever accept a file yt-dlp wrote inside the job directory.
    final abs = p.normalize(p.absolute(path));
    if (!p.isWithin(p.normalize(p.absolute(jobDir.path)), abs)) {
      throw DownloadException(DownloadErrorKind.failed, 'file outside job dir');
    }
    final f = File(abs);
    if (!await f.exists() || await f.length() == 0) {
      throw DownloadException(DownloadErrorKind.failed, 'file missing');
    }
    return f;
  }

  /// Parses " `downloaded` `total` `estimate` `speed`" ("NA" when unknown).
  static DownloadProgress? parseProgress(String s) {
    final parts = s.trim().split(RegExp(r'\s+'));
    if (parts.length < 4) return null;
    num? n(String v) => num.tryParse(v);
    final received = n(parts[0]);
    if (received == null) return null;
    final total = n(parts[1]) ?? n(parts[2]);
    return DownloadProgress(received.toInt(), total?.toInt(),
        bytesPerSecond: n(parts[3])?.toDouble());
  }

  /// Turns yt-dlp's error output into a [DownloadException].
  ///
  /// Only the `ERROR:` lines count (the last one is the message). yt-dlp
  /// prints `WARNING:` lines while it tries several YouTube clients, often
  /// "Sign in to confirm you're not a bot" for one of them before another
  /// works: such a warning says nothing about why the run failed, so it
  /// must never pause the queue. Without any `ERROR:` line, the last line
  /// that is not a warning is used.
  static DownloadException classify(String stderr) {
    final all = stderr
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final errors = [
      for (final l in all)
        if (l.startsWith('ERROR:')) l,
    ];
    final others = [
      for (final l in all)
        if (!l.startsWith('WARNING:') && !l.startsWith('[')) l,
    ];
    final msg = errors.isNotEmpty
        ? errors.last
        : others.isNotEmpty
            ? others.last
            : 'yt-dlp failed';
    var kind = kindOf(errors.isEmpty ? [msg] : errors);
    // No audio format left because some clients were refused or their
    // challenge failed: that may pass, so retry later instead of "Not
    // found" (and it is no bot check of its own).
    if (kind == DownloadErrorKind.unavailable &&
        msg.toLowerCase().contains('requested format is not available')) {
      final w = [
        for (final l in all)
          if (l.startsWith('WARNING:')) l.toLowerCase(),
      ].join('\n');
      if (w.contains('not a bot') ||
          w.contains('po token') ||
          w.contains('challenge')) {
        kind = DownloadErrorKind.failed;
      }
    }
    return DownloadException(kind, msg);
  }

  /// The kind of failure the error lines [lines] describe.
  static DownloadErrorKind kindOf(List<String> lines) {
    // Curly apostrophes as straight ones ("you’re not a bot").
    final l = lines.join('\n').toLowerCase().replaceAll('\u2019', "'");
    bool any(List<String> words) => words.any(l.contains);
    // "Sign in to confirm your age" is an age gate, not a bot check: no
    // amount of waiting gets that song without an account.
    if (any(const [
      'confirm your age',
      'age-restricted',
      'inappropriate for some users',
    ])) {
      return DownloadErrorKind.unavailable;
    }
    if (any(const [
      'not a bot',
      'http error 429',
      'too many requests',
      'rate-limited',
      'rate limited',
      "content isn't available, try again later",
    ])) {
      return DownloadErrorKind.botCheck;
    }
    if (any(const [
      'video unavailable',
      'is not available',
      'private video',
      'has been removed',
      'copyright',
      'not made this video available',
      'requested format is not available',
      'members-only',
      'join this channel',
    ])) {
      return DownloadErrorKind.unavailable;
    }
    if (any(const [
      'unable to download webpage',
      'getaddrinfo',
      'timed out',
      'connection',
      'network is unreachable',
    ])) {
      return DownloadErrorKind.network;
    }
    return DownloadErrorKind.failed;
  }
}
