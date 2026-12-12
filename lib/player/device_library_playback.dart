import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../library/device_library.dart';
import 'player_service.dart';

final _log = Logger('player.device_library');

/// Plays the tracks whose song is in the iPhone's own Music library
/// ([DeviceLibrary]). The player cannot open a Music library song itself:
/// each is copied (exported, `.m4a`) into [cacheDir] when it is about to
/// play, and the song after it too (the player looks the next song up as
/// one starts). Only the [keep] most recently played copies are kept. A
/// song that cannot be copied any more (deleted in the Music app) is a
/// missing file, skipped as such, and its match is dropped: the next sync
/// downloads it.
///
/// Only the player resolves paths through this; the sync server never
/// does, so these songs are never sent to another device.
class DeviceLibraryPlayback {
  DeviceLibraryPlayback({
    required this.library,
    required this.cacheDir,
    this.keep = 50,
    this.copyAhead = 2,
  });

  final DeviceLibrary library;
  final String cacheDir;
  final int keep;

  /// How many of these songs, from the start of a new queue, are copied
  /// before it plays; the others when their turn comes.
  final int copyAhead;

  final _copying = <String, Future<String?>>{};

  static final _cacheName = RegExp(r'^\d+\.m4a$');

  /// Where the copy of the song [persistentId] goes.
  String cachePath(String persistentId) =>
      p.join(cacheDir, '$persistentId.m4a');

  /// [base], then the Music library.
  PathResolver resolver(PathResolver base) =>
      (hash) async => await base(hash) ?? await _play(hash);

  /// [base], then the Music library: the first [copyAhead] songs to verify
  /// (in queue order) are copied now; the others get the place their copy
  /// will have, and are looked up again before they play.
  BatchPathResolver batchResolver(BatchPathResolver base) =>
      (hashes, {Set<String> verify = const {}}) async {
        final all = hashes.toList();
        final out = await base(all, verify: verify);
        final rest = [
          for (final h in all)
            if (!out.containsKey(h)) h,
        ];
        if (rest.isEmpty) return out;
        final songs = await library.songsFor(rest);
        var copied = 0;
        for (final h in verify) {
          final id = songs[h];
          if (id == null) continue;
          if (copied++ < copyAhead) {
            final path = await _copy(h, id);
            if (path != null) out[h] = path;
          } else {
            out[h] = cachePath(id);
          }
        }
        for (final MapEntry(key: h, value: id) in songs.entries) {
          if (!verify.contains(h)) out[h] = cachePath(id);
        }
        return out;
      };

  Future<String?> _play(String hash) async {
    final id = (await library.songsFor([hash]))[hash];
    return id == null ? null : _copy(hash, id);
  }

  /// The copy of song [id] (content [hash]), made if needed; one at a time
  /// per song.
  Future<String?> _copy(String hash, String id) =>
      _copying[id] ??= _copyOnce(hash, id).whenComplete(() {
        // Not `=> remove(id)`: whenComplete would wait for that future,
        // itself.
        _copying.remove(id);
      });

  Future<String?> _copyOnce(String hash, String id) async {
    if (!_cacheName.hasMatch('$id.m4a')) return null;
    final dest = File(cachePath(id));
    if (await dest.exists() && await dest.length() > 0) {
      try {
        // Played again: kept the longest.
        await dest.setLastModified(DateTime.now());
      } on FileSystemException catch (e) {
        _log.fine('could not touch ${dest.path}: $e');
      }
      return dest.path;
    }
    try {
      await Directory(cacheDir).create(recursive: true);
      await library.music.export(id, dest.path);
      if (!await dest.exists()) {
        throw FileSystemException('no copy made', dest.path);
      }
    } on Object catch (e) {
      _log.warning('could not copy song $id from the Music library: $e');
      await library.forget(hash);
      return null;
    }
    await _prune(dest.path);
    return dest.path;
  }

  /// Keeps the [keep] most recently used copies (and [current]).
  Future<void> _prune(String current) async {
    try {
      final files = <(File, DateTime)>[];
      await for (final e in Directory(cacheDir).list()) {
        if (e is File && _cacheName.hasMatch(p.basename(e.path))) {
          files.add((e, (await e.stat()).modified));
        }
      }
      if (files.length <= keep) return;
      files.sort((a, b) => b.$2.compareTo(a.$2));
      for (final (f, _) in files.skip(keep)) {
        if (f.path != current) await f.delete();
      }
    } on FileSystemException catch (e) {
      _log.info('could not trim the Music library copies: $e');
    }
  }
}
