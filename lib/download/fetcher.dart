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

/// Small HTTP(S) GET helper for tool downloads (follows redirects).
abstract interface class Fetcher {
  Future<String> getText(Uri uri);

  /// Downloads [uri] to [into] and returns the file's SHA-256 (lowercase hex).
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress});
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

  void close() => _client.close(force: true);

  Future<HttpClientResponse> _get(Uri uri) async {
    try {
      final req = await _client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw FetchException('${uri.host} answered ${res.statusCode}');
      }
      return res;
    } on TimeoutException {
      throw FetchException('${uri.host} did not answer in time');
    } on IOException catch (e) {
      throw FetchException('network error: $e');
    }
  }

  @override
  Future<String> getText(Uri uri) async {
    final res = await _get(uri);
    try {
      return await res.transform(utf8.decoder).join().timeout(timeout);
    } on TimeoutException {
      throw FetchException('${uri.host} stopped sending');
    }
  }

  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress}) async {
    final res = await _get(uri);
    final total = res.contentLength >= 0 ? res.contentLength : null;
    final sink = into.openWrite();
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var received = 0;
    try {
      await for (final chunk in res.timeout(timeout)) {
        hasher.add(chunk);
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
    } on TimeoutException {
      throw FetchException('${uri.host} stopped sending');
    } on IOException catch (e) {
      throw FetchException('network error: $e');
    } finally {
      await sink.close();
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
