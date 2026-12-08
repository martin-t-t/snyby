import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../data/db/database.dart';
import 'download_queue.dart';
import 'youtube_downloader.dart';

final _log = Logger('dart_youtube');

/// One audio-only stream of a video.
class AudioStream {
  const AudioStream({
    required this.url,
    required this.container,
    required this.codec,
    required this.bitrate,
    this.size,
  });

  final Uri url;

  /// "mp4" or "webm".
  final String container;

  /// E.g. "mp4a.40.2" or "opus".
  final String codec;

  /// Bits per second.
  final int bitrate;
  final int? size;

  bool get isAac => container == 'mp4' && codec.startsWith('mp4a');
  bool get isOpus => codec.contains('opus');

  /// The file extension SnyBy stores it under.
  String get extension => container == 'mp4' ? 'm4a' : 'webm';
}

/// Where the streams come from (YouTube's player API in the app, a fake in
/// tests).
abstract interface class AudioStreamSource {
  Future<List<AudioStream>> audioStreams(String videoId);
}

/// The stream to download: AAC (the iPhone plays and tags it natively) at
/// the highest bitrate, else Opus, else whatever there is.
AudioStream? pickAudioStream(List<AudioStream> streams, {bool preferAac = true}) {
  if (streams.isEmpty) return null;
  int best(AudioStream a, AudioStream b) => b.bitrate.compareTo(a.bitrate);
  final aac = streams.where((s) => s.isAac).toList()..sort(best);
  final opus = streams.where((s) => s.isOpus).toList()..sort(best);
  final first = preferAac ? aac : opus;
  final second = preferAac ? opus : aac;
  if (first.isNotEmpty) return first.first;
  if (second.isNotEmpty) return second.first;
  return (streams.toList()..sort(best)).first;
}

// ------------------------------------------------------- ranged download

/// Downloads in ranges of [chunk] bytes (YouTube throttles single long
/// requests), resuming from what is already on disk.
class RangedDownloader {
  RangedDownloader(
      {HttpClient? client,
      this.chunk = 10 * 1024 * 1024,
      this.timeout = const Duration(seconds: 30),
      this.retries = 3})
      : _client = client ?? HttpClient();

  final HttpClient _client;
  final int chunk;
  final Duration timeout;

  /// Network errors tolerated per chunk.
  final int retries;

  void close() => _client.close(force: true);

  Future<File> download(
    Uri url,
    File into, {
    int? size,
    void Function(DownloadProgress progress)? onProgress,
    Future<void>? cancel,
  }) async {
    var stop = false;
    unawaited(cancel?.then((_) => stop = true));
    final sink = into.openSync(mode: FileMode.append);
    try {
      var have = sink.lengthSync();
      int? total = size;
      final started = DateTime.now();
      final startHave = have;
      var failures = 0;
      while (total == null || have < total) {
        if (stop) {
          throw DownloadException(DownloadErrorKind.cancelled, 'cancelled');
        }
        final end = total == null
            ? have + chunk - 1
            : (have + chunk - 1 < total ? have + chunk - 1 : total - 1);
        try {
          final req = await _client.getUrl(url).timeout(timeout);
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-$end');
          final res = await req.close().timeout(timeout);
          if (res.statusCode == 403 || res.statusCode == 429) {
            await res.drain<void>();
            throw DownloadException(DownloadErrorKind.botCheck,
                'YouTube answered ${res.statusCode}');
          }
          if (res.statusCode == 416) {
            await res.drain<void>();
            break; // nothing left
          }
          if (res.statusCode != 206 && res.statusCode != 200) {
            await res.drain<void>();
            throw DownloadException(
                DownloadErrorKind.failed, 'YouTube answered ${res.statusCode}');
          }
          final known = total ?? _totalFrom(res);
          total = known;
          if (res.statusCode == 200 && have > 0) {
            // The server ignored the range: start over.
            sink.truncateSync(0);
            sink.setPositionSync(0);
            have = 0;
          }
          var got = 0;
          await for (final data in res.timeout(timeout)) {
            if (stop) break;
            sink.writeFromSync(data);
            have += data.length;
            got += data.length;
            final secs =
                DateTime.now().difference(started).inMilliseconds / 1000;
            onProgress?.call(DownloadProgress(have, known,
                bytesPerSecond: secs > 0 ? (have - startHave) / secs : null));
          }
          // Unknown size: a short answer means the end.
          if (known == null && got < chunk) break;
          if (res.statusCode == 200) break;
          failures = 0;
        } on DownloadException {
          rethrow;
        } on Object catch (e) {
          if (e is! IOException && e is! TimeoutException) rethrow;
          if (++failures > retries) {
            throw DownloadException(DownloadErrorKind.network, '$e');
          }
          _log.fine('chunk failed ($e), retrying');
          await Future<void>.delayed(Duration(seconds: failures));
        }
      }
      if (stop) throw DownloadException(DownloadErrorKind.cancelled, 'cancelled');
      return into;
    } finally {
      sink.closeSync();
    }
  }

  static int? _totalFrom(HttpClientResponse res) {
    final range = res.headers.value(HttpHeaders.contentRangeHeader);
    final m = range == null ? null : RegExp(r'/(\d+)$').firstMatch(range);
    if (m != null) return int.parse(m[1]!);
    return res.statusCode == 200 && res.contentLength >= 0
        ? res.contentLength
        : null;
  }
}

// ------------------------------------------------------------ the iPhone

/// YouTube Music audio without yt-dlp (iPhone, M3b): the stream URL from
/// YouTube's player API, then a ranged download. Tags come from the
/// catalog after import ([LibrarySongImporter.catalogTags]).
class DartYoutubeDownloader implements SongDownloader {
  DartYoutubeDownloader(this.source, this.http, {this.preferAac = true});
  final AudioStreamSource source;
  final RangedDownloader http;
  final bool preferAac;

  @override
  Future<File> fetch(
    WantedSong song,
    Directory jobDir, {
    void Function(DownloadProgress progress)? onProgress,
    Future<void>? cancel,
  }) async {
    if (!song.sourceKey.startsWith('ytm:')) {
      throw DownloadException(
          DownloadErrorKind.unavailable, 'unknown source ${song.sourceKey}');
    }
    final videoId = song.sourceKey.substring(4);
    if (!isVideoId(videoId)) {
      throw DownloadException(DownloadErrorKind.unavailable, 'bad video id');
    }
    final stream = pickAudioStream(await source.audioStreams(videoId),
        preferAac: preferAac);
    if (stream == null) {
      throw DownloadException(DownloadErrorKind.unavailable, 'no audio stream');
    }
    await jobDir.create(recursive: true);
    final file = File(p.join(jobDir.path, '$videoId.${stream.extension}'));
    return http.download(stream.url, file,
        size: stream.size, onProgress: onProgress, cancel: cancel);
  }
}

/// [AudioStreamSource] through youtube_explode_dart, with the clients that
/// return direct URLs.
class ExplodeStreamSource implements AudioStreamSource {
  ExplodeStreamSource([yt.YoutubeExplode? client])
      : _yt = client ?? yt.YoutubeExplode();
  final yt.YoutubeExplode _yt;

  void close() => _yt.close();

  @override
  Future<List<AudioStream>> audioStreams(String videoId) async {
    try {
      final manifest = await _yt.videos.streams.getManifest(videoId,
          ytClients: [yt.YoutubeApiClient.ios, yt.YoutubeApiClient.androidVr]);
      return [
        for (final s in manifest.audioOnly)
          if (s.container != yt.StreamContainer.m3u8)
            AudioStream(
              url: s.url,
              container: s.container.name,
              codec: s.audioCodec,
              bitrate: s.bitrate.bitsPerSecond,
              size: s.size.totalBytes,
            ),
      ];
    } on Object catch (e) {
      throw DownloadException(classifyExplodeError(e), '$e');
    }
  }
}

/// What a youtube_explode_dart error means for the queue.
DownloadErrorKind classifyExplodeError(Object e) {
  if (e is DownloadException) return e.kind;
  if (e is yt.RequestLimitExceededException) return DownloadErrorKind.botCheck;
  if (e is yt.TransientFailureException) return DownloadErrorKind.network;
  if (e is yt.VideoUnavailableException ||
      e is yt.VideoRequiresPurchaseException ||
      e is yt.VideoUnplayableException) {
    final text = '$e'.toLowerCase();
    if (text.contains('bot') || text.contains('sign in to confirm')) {
      return DownloadErrorKind.botCheck;
    }
    return DownloadErrorKind.unavailable;
  }
  if (e is IOException || e is TimeoutException) return DownloadErrorKind.network;
  final text = '$e'.toLowerCase();
  if (text.contains('confirm you') || text.contains('bot')) {
    return DownloadErrorKind.botCheck;
  }
  return DownloadErrorKind.failed;
}
