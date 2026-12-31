import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/painting.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pool/pool.dart';

final _log = Logger('kept_pictures');

/// Pictures of the web kept on disk once seen: they show at once at the
/// next start, and offline. Past [maxBytes] the ones not seen for longest
/// go; each comes back from the web when it is needed again.
class KeptPictures {
  KeptPictures({
    required this.dir,
    this.maxBytes = 100 << 20,
    Future<Uint8List> Function(Uri uri)? fetch,
    DateTime Function()? now,
  })  : _fetch = fetch ?? fetchPicture,
        _now = now ?? DateTime.now;

  final Directory dir;
  final int maxBytes;
  final Future<Uint8List> Function(Uri uri) _fetch;
  final DateTime Function() _now;

  /// A long page must not ask for dozens at once.
  final _pool = Pool(6);
  final _pending = <String, Future<Uint8List>>{};

  /// What the folder holds, counted at the first picture saved.
  int? _size;
  Future<void> _tidying = Future.value();

  File _file(String url) =>
      File(p.join(dir.path, sha1.convert(utf8.encode(url)).toString()));

  /// The picture at [url], from disk when it is there.
  Future<Uint8List> read(String url) =>
      _pending[url] ??= _read(url).whenComplete(() {
        // Not returned: it would wait for itself.
        unawaited(_pending.remove(url));
      });

  Future<Uint8List> _read(String url) async {
    final file = _file(url);
    try {
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        await _seen(file);
        if (bytes.isNotEmpty) return bytes;
      }
    } on FileSystemException catch (e) {
      _log.fine('could not read a kept picture: $e');
    }
    final bytes = await _pool.withResource(() => _fetch(Uri.parse(url)));
    await _keep(file, bytes);
    return bytes;
  }

  /// Marks [file] as used, once a day at most.
  Future<void> _seen(File file) async {
    final now = _now();
    if (now.difference(await file.lastModified()) > const Duration(days: 1)) {
      await file.setLastModified(now);
    }
  }

  /// Saves [bytes]. A disk that is full or refuses only costs another
  /// download later.
  Future<void> _keep(File file, Uint8List bytes) async {
    try {
      await dir.create(recursive: true);
      // Whole or not at all: a picture half written is never read.
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes);
      await part.rename(file.path);
    } on FileSystemException catch (e) {
      _log.fine('could not keep a picture: $e');
      return;
    }
    await (_tidying = _tidying.then((_) => _tidy(bytes.length)));
  }

  Future<void> _tidy(int added) async {
    final known = _size;
    if (known != null && known + added <= maxBytes) {
      _size = known + added;
      return;
    }
    try {
      final files = [
        await for (final f in dir.list())
          if (f is File) (file: f, stat: await f.stat()),
      ]..sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      var size = files.fold(0, (n, f) => n + f.stat.size);
      if (size > maxBytes) {
        // A little more than needed, so the next one doesn't start over.
        for (final f in files) {
          if (size <= maxBytes * 9 ~/ 10) break;
          await f.file.delete();
          size -= f.stat.size;
        }
      }
      _size = size;
    } on FileSystemException catch (e) {
      _size = null;
      _log.fine('could not tidy the kept pictures: $e');
    }
  }

  /// Drops the picture at [url]: what came isn't one.
  Future<void> forget(String url) async {
    try {
      await _file(url).delete();
      _size = null;
    } on FileSystemException {
      // not there
    }
  }
}

/// Reads the picture at [uri] from the web.
Future<Uint8List> fetchPicture(Uri uri) async {
  const most = 8 << 20;
  const patience = Duration(seconds: 30);
  final req = await _client.getUrl(uri).timeout(patience);
  final res = await req.close().timeout(patience);
  if (res.statusCode != HttpStatus.ok) {
    await res.listen(null).cancel();
    throw HttpException('answered ${res.statusCode}', uri: uri);
  }
  final out = BytesBuilder(copy: false);
  await for (final chunk in res.timeout(patience)) {
    out.add(chunk);
    if (out.length > most) throw HttpException('sent too much', uri: uri);
  }
  if (res.contentLength >= 0 &&
      res.compressionState == HttpClientResponseCompressionState.notCompressed &&
      out.length != res.contentLength) {
    throw HttpException('stopped halfway', uri: uri);
  }
  return out.takeBytes();
}

final _client = HttpClient();

/// The picture at [url], kept on disk by [pictures].
class KeptImage extends ImageProvider<KeptImage> {
  const KeptImage(this.url, this.pictures);

  final String url;
  final KeptPictures pictures;

  @override
  Future<KeptImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(KeptImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
          codec: _load(decode), scale: 1, debugLabel: url);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await pictures.read(url);
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } on Object {
      await pictures.forget(url);
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is KeptImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
