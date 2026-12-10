import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:pool/pool.dart';

import '../catalog/ytmusic.dart';
import '../download/fetcher.dart';

final _log = Logger('artist_pictures');

/// Finds catalog artists by name (YouTube Music's artist search).
typedef ArtistLookup = Future<List<CatalogArtist>> Function(String name);

/// Pictures for the library's artists, found in the catalog by name and
/// kept on disk, so they show offline once fetched.
///
/// Only an artist whose catalog name matches (case, spaces and punctuation
/// aside) is used: a wrong face is worse than the initial. A name with no
/// match is asked again after [retryAfter]; a network failure, next launch.
class ArtistPictures {
  ArtistPictures({
    required this.dir,
    required this.lookup,
    required this.fetcher,
    this.retryAfter = const Duration(days: 14),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Directory dir;
  final ArtistLookup lookup;
  final Fetcher fetcher;
  final Duration retryAfter;
  final DateTime Function() _now;

  /// A long artist list must not fire dozens of searches at once.
  final _pool = Pool(3);
  final _pending = <String, Future<File?>>{};

  static const pictureSize = 240;
  static const _maxBytes = 4 << 20;

  /// The picture for [name], or null (none, offline, or still unknown).
  Future<File?> picture(String name) {
    final n = name.trim();
    if (n.isEmpty) return Future.value();
    final key = sha1.convert(utf8.encode(n.toLowerCase())).toString();
    return _pending[key] ??= _load(n, key).catchError((Object e, StackTrace st) {
      // Offline or the catalog failed: forget it, so it is asked again.
      _pending.remove(key);
      _log.warning('picture for "$n" failed', e, st);
      return null;
    });
  }

  Future<File?> _load(String name, String key) async {
    final file = File(p.join(dir.path, '$key.jpg'));
    if (await file.exists()) return file;
    final none = File(p.join(dir.path, '$key.none'));
    if (await none.exists() &&
        _now().difference(await none.lastModified()) < retryAfter) {
      return null;
    }
    return _pool.withResource(() async {
      final want = normalizeArtistName(name);
      final found = await lookup(name);
      String? url;
      for (final a in found) {
        if (normalizeArtistName(a.name) == want) {
          url = a.cover(pictureSize);
          if (url != null) break;
        }
      }
      await dir.create(recursive: true);
      if (url == null || !url.startsWith('https://')) {
        await none.writeAsString('');
        await none.setLastModified(_now());
        return null;
      }
      final part = File('${file.path}.part');
      await fetcher.download(Uri.parse(url), part, maxBytes: _maxBytes);
      await part.rename(file.path);
      if (await none.exists()) await none.delete();
      return file;
    });
  }
}

/// "Kensuke Ushio", "kensuke ushio" and "KENSUKE-USHIO" are one artist.
String normalizeArtistName(String name) => name
    .toLowerCase()
    .replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');
