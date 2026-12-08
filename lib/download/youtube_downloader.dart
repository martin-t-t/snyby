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

  /// The exact argv for [videoId] (tested).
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
        '--embed-metadata',
        '--embed-thumbnail',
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

  /// Parses " <downloaded> <total> <estimate> <speed>" ("NA" when unknown).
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
  static DownloadException classify(String stderr) {
    final lines = stderr
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.startsWith('ERROR:'))
        .toList();
    final msg = lines.isEmpty
        ? (stderr.trim().isEmpty ? 'yt-dlp failed' : stderr.trim().split('\n').last)
        : lines.last;
    final l = stderr.toLowerCase();
    final kind = switch (l) {
      _ when l.contains('not a bot') ||
              l.contains('sign in to confirm') ||
              l.contains('http error 429') ||
              l.contains('too many requests') =>
        DownloadErrorKind.botCheck,
      _ when l.contains('video unavailable') ||
              l.contains('is not available') ||
              l.contains('private video') ||
              l.contains('has been removed') ||
              l.contains('copyright') ||
              l.contains('not made this video available') ||
              l.contains('requested format is not available') =>
        DownloadErrorKind.unavailable,
      _ when l.contains('unable to download webpage') ||
              l.contains('getaddrinfo') ||
              l.contains('timed out') ||
              l.contains('connection') =>
        DownloadErrorKind.network,
      _ => DownloadErrorKind.failed,
    };
    return DownloadException(kind, msg);
  }
}
