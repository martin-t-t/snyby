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
    this.tag,
    this.headers = const {},
  });

  final Uri url;

  /// YouTube's format id (itag): the same tag in a fresh manifest is the
  /// same bytes, so a download can go on from where it stopped.
  final int? tag;

  /// Headers the stream URL expects (the User-Agent of the client that
  /// asked for it).
  final Map<String, String> headers;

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
  /// The audio streams of [videoId]. [attempt] counts the times the stream
  /// URLs were refused already: a later attempt asks the clients in another
  /// order, so a fresh URL comes from somewhere else.
  Future<List<AudioStream>> audioStreams(String videoId, {int attempt = 0});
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

/// The stream URL answered 403 (or 410): expired, bound to another client
/// or wanting a token. Not a bot check: the caller asks for a fresh URL.
class StreamRefusedException implements Exception {
  StreamRefusedException(this.statusCode);
  final int statusCode;
  @override
  String toString() => 'StreamRefusedException($statusCode)';
}

/// Downloads in ranges of [chunk] bytes (YouTube throttles single long
/// requests; 10 MB, as yt-dlp uses), resuming from what is already on disk.
///
/// 429 is YouTube asking to slow down ([DownloadErrorKind.botCheck]); 403
/// and 410 mean this URL is refused ([StreamRefusedException]).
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
    Map<String, String> headers = const {},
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
          headers.forEach(req.headers.set);
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-$end');
          final res = await req.close().timeout(timeout);
          if (res.statusCode == 429) {
            await res.drain<void>();
            throw DownloadException(DownloadErrorKind.botCheck,
                'YouTube answered 429 (too many requests)');
          }
          if (res.statusCode == 403 || res.statusCode == 410) {
            await res.drain<void>();
            throw StreamRefusedException(res.statusCode);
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
        } on StreamRefusedException {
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
///
/// When YouTube refuses the stream URL (403), a fresh one is asked for (up
/// to [refreshes] times) and the download goes on from where it stopped
/// when it is the same format; after that the song fails and is retried
/// later. A refused URL is never taken for a bot check.
class DartYoutubeDownloader implements SongDownloader {
  DartYoutubeDownloader(this.source, this.http,
      {this.preferAac = true, this.refreshes = 2});
  final AudioStreamSource source;
  final RangedDownloader http;
  final bool preferAac;
  final int refreshes;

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
    await jobDir.create(recursive: true);
    AudioStream? previous;
    File? previousFile;
    for (var attempt = 0;; attempt++) {
      final stream = pickAudioStream(
          await source.audioStreams(videoId, attempt: attempt),
          preferAac: preferAac);
      if (stream == null) {
        throw DownloadException(
            DownloadErrorKind.unavailable, 'no audio stream');
      }
      final file = File(p.join(jobDir.path, '$videoId.${stream.extension}'));
      // Another format than the refused one: its bytes do not follow on.
      if (previousFile != null &&
          previous != null &&
          !_sameFormat(previous, stream) &&
          await previousFile.exists()) {
        await previousFile.delete();
      }
      try {
        return await http.download(stream.url, file,
            size: stream.size,
            headers: stream.headers,
            onProgress: onProgress,
            cancel: cancel);
      } on StreamRefusedException catch (e) {
        if (attempt >= refreshes) {
          throw DownloadException(DownloadErrorKind.failed,
              'YouTube refused the audio stream (HTTP ${e.statusCode})');
        }
        _log.info('$videoId: stream refused (${e.statusCode}), '
            'asking for a fresh one');
        previous = stream;
        previousFile = file;
      }
    }
  }

  static bool _sameFormat(AudioStream a, AudioStream b) =>
      a.tag != null &&
      a.tag == b.tag &&
      a.size == b.size &&
      a.extension == b.extension;
}

/// [AudioStreamSource] through youtube_explode_dart.
///
/// The clients are asked one at a time and the first with audio wins, so a
/// song costs one player request (plus youtube_explode_dart's own check of
/// the first URL), not one per client. No watch page is fetched: these
/// clients give direct URLs.
///
/// Clients: as yt-dlp's (2026-12). `IOS_PRODUCER` gives AAC that downloads
/// in full without a PO token, `VISIONOS` all formats. The `IOS`, `ANDROID`
/// and `ANDROID_VR` clients now want a PO token for their stream URLs:
/// YouTube serves the first megabyte, then answers 403.
class ExplodeStreamSource implements AudioStreamSource {
  ExplodeStreamSource(
      [yt.YoutubeExplode? client, List<yt.YoutubeApiClient>? clients])
      : _yt = client ?? yt.YoutubeExplode(),
        clients = clients ?? defaultClients;
  final yt.YoutubeExplode _yt;
  final List<yt.YoutubeApiClient> clients;

  static const _player =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';

  static const iosProducer = yt.YoutubeApiClient({
    'context': {
      'client': {
        'clientName': 'IOS_PRODUCER',
        'clientVersion': '0.147.945',
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'userAgent': 'com.google.ios.youtubeproducer/0.147.945 '
            '(iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
        'osName': 'iPhone',
        'osVersion': '18.3.2.22D82',
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
      },
    },
    'contentCheckOk': true,
    'racyCheckOk': true,
  }, _player);

  static const visionOs = yt.YoutubeApiClient({
    'context': {
      'client': {
        'clientName': 'VISIONOS',
        'clientVersion': '1.02',
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'userAgent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) '
            'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 '
            'Safari/605.1.15',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
      },
    },
    'contentCheckOk': true,
    'racyCheckOk': true,
  }, _player);

  static const defaultClients = [iosProducer, visionOs];

  void close() => _yt.close();

  /// [clients] starting at [attempt] (a refused URL: another client first).
  static List<T> rotate<T>(List<T> clients, int attempt) => [
        for (var i = 0; i < clients.length; i++)
          clients[(i + attempt) % clients.length],
      ];

  static String? _clientField(yt.YoutubeApiClient c, String name) {
    final context = c.payload['context'];
    final client =
        context is Map<String, dynamic> ? context['client'] : null;
    final value = client is Map<String, dynamic> ? client[name] : null;
    return value is String ? value : null;
  }

  /// The User-Agent the client's stream URLs are fetched with.
  static String? userAgentOf(yt.YoutubeApiClient c) =>
      _clientField(c, 'userAgent');

  @override
  Future<List<AudioStream>> audioStreams(String videoId,
      {int attempt = 0}) async {
    final errors = <Object>[];
    for (final c in rotate(clients, attempt)) {
      try {
        final manifest = await _yt.videos.streams
            .getManifest(videoId, ytClients: [c], requireWatchPage: false);
        final ua = userAgentOf(c);
        final streams = [
          for (final s in manifest.audioOnly)
            if (s.container != yt.StreamContainer.m3u8)
              AudioStream(
                url: s.url,
                container: s.container.name,
                codec: s.audioCodec,
                bitrate: s.bitrate.bitsPerSecond,
                size: s.size.totalBytes,
                tag: s.tag,
                headers: {if (ua != null) 'User-Agent': ua},
              ),
        ];
        if (streams.isNotEmpty) return streams;
      } on Object catch (e) {
        _log.info(
            '$videoId: no streams from ${_clientField(c, 'clientName')}: $e');
        errors.add(e);
        // Rate-limited: asking the next client would only make it worse.
        if (_isRateLimit(e)) break;
      }
    }
    if (errors.isEmpty) return const [];
    throw DownloadException(combineErrorKinds(errors), '${errors.last}');
  }
}

bool _isRateLimit(Object e) =>
    e is yt.RequestLimitExceededException ||
    (e is DownloadException && e.kind == DownloadErrorKind.botCheck);

/// What the clients' errors together mean: a rate limit anywhere is one;
/// the same answer from every client is that answer; a network error may
/// pass; anything else mixed is a failure (retried later).
DownloadErrorKind combineErrorKinds(List<Object> errors) {
  final kinds = errors.map(classifyExplodeError).toList();
  if (errors.any(_isRateLimit)) return DownloadErrorKind.botCheck;
  if (kinds.toSet().length == 1) return kinds.first;
  if (kinds.contains(DownloadErrorKind.network)) return DownloadErrorKind.network;
  return DownloadErrorKind.failed;
}

/// What a youtube_explode_dart error means for the queue.
///
/// A bot check only for a real rate limit (429,
/// [yt.RequestLimitExceededException]) or YouTube's own "confirm you're not
/// a bot". An age gate ("confirm your age") is unavailable: waiting does
/// not help.
DownloadErrorKind classifyExplodeError(Object e) {
  if (e is DownloadException) return e.kind;
  if (e is yt.RequestLimitExceededException) return DownloadErrorKind.botCheck;
  if (e is IOException || e is TimeoutException) return DownloadErrorKind.network;
  final text = '$e'.toLowerCase().replaceAll('\u2019', "'");
  if (text.contains('confirm your age') ||
      text.contains('age-restricted') ||
      text.contains('age restricted') ||
      text.contains('inappropriate for some users')) {
    return DownloadErrorKind.unavailable;
  }
  if (text.contains('not a bot') ||
      text.contains('http error 429') ||
      text.contains('too many requests')) {
    return DownloadErrorKind.botCheck;
  }
  if (e is yt.TransientFailureException) return DownloadErrorKind.network;
  if (e is yt.VideoUnavailableException ||
      e is yt.VideoRequiresPurchaseException ||
      e is yt.VideoUnplayableException) {
    return DownloadErrorKind.unavailable;
  }
  return DownloadErrorKind.failed;
}
