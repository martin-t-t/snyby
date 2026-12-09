import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

class FetchException implements Exception {
  FetchException(this.message);
  final String message;
  @override
  String toString() => 'FetchException: $message';
}

/// Small HTTP(S) GET helper for tool downloads (follows redirects, never
/// from https to plain http).
///
/// [maxBytes], when given, caps the body: a larger answer (by its
/// Content-Length or by what actually arrives) fails with [FetchException].
abstract interface class Fetcher {
  Future<String> getText(Uri uri, {int? maxBytes});

  /// Downloads [uri] to [into] and returns the file's SHA-256 (lowercase hex).
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress, int? maxBytes});
}

class IoFetcher implements Fetcher {
  IoFetcher(
      {HttpClient? client,
      this.timeout = const Duration(seconds: 30),
      this.userAgent = 'SnyBy'})
      : _client = client ?? HttpClient();

  final HttpClient _client;

  /// Longest wait between two chunks.
  final Duration timeout;

  /// Sent with every request (MusicBrainz asks for a contact URL).
  final String userAgent;

  static const maxRedirects = 5;

  void close() => _client.close(force: true);

  Future<HttpClientResponse> _get(Uri uri, int? maxBytes) async {
    try {
      var current = uri;
      for (var hops = 0;; hops++) {
        final req = await _client.getUrl(current).timeout(timeout);
        req
          ..followRedirects = false
          ..headers.set(HttpHeaders.userAgentHeader, userAgent);
        final res = await req.close().timeout(timeout);
        if (res.isRedirect) {
          await _discard(res);
          final location = res.headers.value(HttpHeaders.locationHeader);
          if (location == null || hops >= maxRedirects) {
            throw FetchException('${current.host}: too many redirects');
          }
          final next = current.resolve(location);
          // Never from https down to http (a plain http start, as in
          // tests on localhost, may go either way).
          if (next.scheme != 'https' &&
              (uri.scheme == 'https' || next.scheme != 'http')) {
            throw FetchException(
                '${current.host} redirected to a non-https address');
          }
          current = next;
          continue;
        }
        if (res.statusCode != 200) {
          await _discard(res);
          throw FetchException('${current.host} answered ${res.statusCode}');
        }
        if (maxBytes != null && res.contentLength > maxBytes) {
          await _discard(res);
          throw FetchException('${current.host} sent too much');
        }
        return res;
      }
    } on TimeoutException {
      throw FetchException('${uri.host} did not answer in time');
    } on IOException catch (e) {
      throw FetchException('network error: $e');
    }
  }

  /// Drops a response without reading it (closes the connection).
  static Future<void> _discard(HttpClientResponse res) async {
    try {
      await res.listen(null).cancel();
    } on Object {
      // already gone
    }
  }

  /// [s], failing once more than [maxBytes] have come.
  static Stream<List<int>> _capped(
      Stream<List<int>> s, int? maxBytes, Uri uri) async* {
    var received = 0;
    await for (final chunk in s) {
      received += chunk.length;
      if (maxBytes != null && received > maxBytes) {
        throw FetchException('${uri.host} sent too much');
      }
      yield chunk;
    }
  }

  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async {
    final res = await _get(uri, maxBytes);
    try {
      return await utf8
          .decodeStream(_capped(res.timeout(timeout), maxBytes, uri));
    } on TimeoutException {
      throw FetchException('${uri.host} stopped sending');
    } on IOException catch (e) {
      throw FetchException('network error: $e');
    }
  }

  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress,
      int? maxBytes}) async {
    final res = await _get(uri, maxBytes);
    final total = res.contentLength >= 0 ? res.contentLength : null;
    final sink = into.openWrite();
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var received = 0;
    var tooLarge = false;
    try {
      await for (final chunk in res.timeout(timeout)) {
        received += chunk.length;
        if (maxBytes != null && received > maxBytes) {
          tooLarge = true;
          throw FetchException('${uri.host} sent too much');
        }
        hasher.add(chunk);
        sink.add(chunk);
        onProgress?.call(received, total);
      }
    } on TimeoutException {
      throw FetchException('${uri.host} stopped sending');
    } on IOException catch (e) {
      throw FetchException('network error: $e');
    } finally {
      await sink.close();
      if (tooLarge && await into.exists()) await into.delete();
    }
    if (total != null && received != total) {
      throw FetchException('incomplete download');
    }
    hasher.close();
    return digest.value.toString();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
