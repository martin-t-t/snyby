import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../library/device_library.dart';
import 'player_service.dart';

final _log = Logger('player.device_library');

/// Plays the tracks whose song is in the phone's own music
/// ([DeviceLibrary]). The player cannot open a Music library song itself:
/// each is copied (exported) into [cacheDir], as it is (no conversion.
/// iPhone: an `.m4a` for AAC and ALAC, a QuickTime `.mov` for MP3 and the
/// others; Android: the file itself, [ownFormat]), so a copy takes about as
/// long as copying the file.
///
/// Only the song that is starting is waited for ([resolver]); the songs
/// around it are copied in the background ([aheadResolver], [warm]), at
/// most [background] at a time, so a skip finds its song ready. Each song
/// is copied once at a time, whoever asks. The copies used last are kept,
/// up to [maxBytes] in all. A song that cannot be copied any more (deleted
/// in the Music app) is a missing file, skipped as such, and its match is
/// dropped: the next sync downloads it.
///
/// Only the player resolves paths through this; the sync server never
/// does, so these songs are never sent to another device.
class DeviceLibraryPlayback {
  DeviceLibraryPlayback({
    required this.library,
    required this.cacheDir,
    this.maxBytes = defaultMaxBytes,
    this.copyAhead = 2,
    this.background = 2,
    this.ownFormat = false,
  });

  final DeviceLibrary library;
  final String cacheDir;

  /// Android: a copy keeps its song's own extension (`.mp3`, `.flac`…).
  final bool ownFormat;

  /// The copies are the songs themselves (3 to 10 MB for an MP3 or AAC
  /// song, 20 to 40 MB for ALAC): 2 GB keeps a few hundred songs, the
  /// queue around the one playing many times over, in the app's cache
  /// folder (iOS may empty it when the iPhone runs out of space; songs are
  /// copied again when they play).
  static const defaultMaxBytes = 2 * 1024 * 1024 * 1024;
  final int maxBytes;

  /// How many songs after the start of a new queue are copied in the
  /// background as it starts (the start song itself is waited for).
  final int copyAhead;

  /// Background copies at the same time. The song that is starting never
  /// waits for them.
  final int background;

  /// Copies being made, by song.
  final _copying = <String, Future<String?>>{};

  /// Background copies not started yet: the songs next to the one playing
  /// first, then those further on ([warm]).
  final _waiting = <_Job>[];
  int _running = 0;

  /// The copy of each song known to exist (its extension is the format's).
  final _known = <String, String>{};

  static final _songId = RegExp(r'^\d+(-\d+)*$');

  /// The extensions a copy may have; Android's are those of
  /// `MediaLibrary.kt`.
  List<String> get _extensions =>
      ownFormat ? _ownExtensions : const ['m4a', 'mov'];
  static const _ownExtensions = [
    'mp3', 'm4a', 'flac', 'ogg', 'opus', 'wav', 'aac', 'wma', 'mp4', 'oga', //
    'mka', 'aif', 'aiff', 'ape', 'wv', 'm4b',
  ];

  /// A copy, or what is left of one that was cut (`.part`, Android).
  static final _cacheName = RegExp(r'^\d+(-\d+)*\.\w+$');

  /// Where the copy of the song [persistentId] goes: `.m4a`; the native
  /// side writes a `.mov` next to it instead when the audio does not fit
  /// an `.m4a`.
  String cachePath(String persistentId) =>
      p.join(cacheDir, '$persistentId.m4a');

  /// Where the copy of [persistentId] is, or will most likely be: the
  /// extension guessed from the track's format ([fileExt]), so the
  /// player's playlist rarely changes once the copy is made.
  String _placeOf(String persistentId, String fileExt) =>
      _known[persistentId] ??
      p.join(cacheDir, '$persistentId.${_guess(fileExt)}');

  String _guess(String fileExt) {
    if (!ownFormat) return extensionFor(fileExt);
    final own = fileExt.toLowerCase().replaceFirst('.', '');
    return _ownExtensions.contains(own) ? own : 'mp3';
  }

  /// iPhone: the extension of the copy of a song in the format [fileExt]
  /// (`mp3`).
  static String extensionFor(String fileExt) =>
      switch (fileExt.toLowerCase().replaceFirst('.', '')) {
        '' || 'm4a' || 'mp4' || 'aac' || 'alac' || 'm4b' => 'm4a',
        _ => 'mov',
      };

  /// [base], then the Music library: the song is copied now (a song about
  /// to play).
  PathResolver resolver(PathResolver base) =>
      (hash) async => await base(hash) ?? await _resolve(hash, now: true);

  /// [resolver] for a song that plays soon (the next one, the previous
  /// one): copied in the background, among the others.
  PathResolver aheadResolver(PathResolver base) =>
      (hash) async => await base(hash) ?? await _resolve(hash, now: false);

  /// [base], then the Music library. The first song to verify that can
  /// play (the start song of a new queue) is copied now, the [copyAhead]
  /// after it in the background. The others get the place their copy will
  /// have, and are looked up again before they play.
  BatchPathResolver batchResolver(BatchPathResolver base) =>
      (hashes, {Set<String> verify = const {}}) async {
        final all = hashes.toList();
        final out = await base(all, verify: verify);
        final rest = [
          for (final h in all)
            if (!out.containsKey(h)) h,
        ];
        if (rest.isEmpty) return out;
        final songs = await library.matchesFor(rest);
        for (final MapEntry(key: h, value: m) in songs.entries) {
          out[h] = _placeOf(m.persistentId, m.fileExt);
        }
        var started = false;
        var ahead = 0;
        for (final h in verify) {
          final m = songs[h];
          if (!started) {
            if (m == null) {
              // Its own file plays: nothing to wait for.
              started = out.containsKey(h);
              continue;
            }
            final path = await _copy(h, m.persistentId);
            if (path == null) {
              // Gone: the next one starts instead.
              out.remove(h);
              continue;
            }
            out[h] = path;
            started = true;
            continue;
          }
          if (ahead++ >= copyAhead) break;
          if (m != null) unawaited(_soon(h, m.persistentId));
        }
        return out;
      };

  /// Copies the songs of [hashes] (a few further on in the queue) in the
  /// background, after the songs next to the one playing. The songs an
  /// earlier call asked for and not started yet are dropped.
  Future<void> warm(Iterable<String> hashes) async {
    try {
      final songs = await library.songsFor(hashes);
      final wanted = songs.values.toSet();
      _waiting.removeWhere((j) {
        final drop = j.later && !wanted.contains(j.id);
        if (drop) j.done.complete(null);
        return drop;
      });
      for (final MapEntry(key: h, value: id) in songs.entries) {
        unawaited(_soon(h, id, later: true));
      }
    } on Object catch (e) {
      _log.fine('could not copy the songs ahead: $e');
    }
  }

  Future<String?> _resolve(String hash, {required bool now}) async {
    final id = (await library.songsFor([hash]))[hash];
    if (id == null) return null;
    return now ? _copy(hash, id) : _soon(hash, id);
  }

  /// The copy of song [id] (content [hash]), made now if needed: it is
  /// about to play, it does not wait for the background copies.
  Future<String?> _copy(String hash, String id) {
    final busy = _copying[id];
    if (busy != null) return busy;
    final i = _waiting.indexWhere((j) => j.id == id);
    final copy = _start(hash, id);
    if (i >= 0) _waiting.removeAt(i).done.complete(copy);
    return copy;
  }

  /// The copy of song [id], made in the background if needed. [later]:
  /// after the songs next to the one playing.
  Future<String?> _soon(String hash, String id, {bool later = false}) {
    final busy = _copying[id];
    if (busy != null) return busy;
    final i = _waiting.indexWhere((j) => j.id == id);
    if (i >= 0) {
      final job = _waiting[i];
      if (!later && job.later) {
        // Wanted sooner now.
        _waiting.removeAt(i);
        _queue(_Job(job.hash, job.id, false, job.done));
      }
      return job.done.future;
    }
    final job = _Job(hash, id, later, Completer<String?>());
    _queue(job);
    _pump();
    return job.done.future;
  }

  void _queue(_Job job) {
    final at = job.later ? -1 : _waiting.indexWhere((j) => j.later);
    if (at < 0) {
      _waiting.add(job);
    } else {
      _waiting.insert(at, job);
    }
  }

  void _pump() {
    while (_running < background && _waiting.isNotEmpty) {
      final job = _waiting.removeAt(0);
      final busy = _copying[job.id];
      if (busy != null) {
        job.done.complete(busy);
        continue;
      }
      _running++;
      final copy = _start(job.hash, job.id);
      job.done.complete(copy);
      unawaited(copy.then((_) {}, onError: (Object _) {}).whenComplete(() {
        _running--;
        _pump();
      }));
    }
  }

  Future<String?> _start(String hash, String id) {
    final copy = _copyOnce(hash, id).whenComplete(() {
      // Not `=> remove(id)`: whenComplete would wait for that future,
      // itself.
      _copying.remove(id);
    });
    _copying[id] = copy;
    return copy;
  }

  Future<String?> _copyOnce(String hash, String id) async {
    if (!_songId.hasMatch(id)) return null;
    final have = await _existing(id);
    if (have != null) {
      try {
        // Played again: kept the longest.
        await File(have).setLastModified(DateTime.now());
      } on FileSystemException catch (e) {
        _log.fine('could not touch $have: $e');
      }
      return have;
    }
    final String made;
    try {
      await Directory(cacheDir).create(recursive: true);
      made = await library.music.export(id, cachePath(id));
      if (!await File(made).exists()) {
        throw FileSystemException('no copy made', made);
      }
    } on Object catch (e) {
      _log.warning('could not copy song $id from the Music library: $e');
      try {
        await library.forget(hash);
      } on Object catch (e) {
        _log.warning('could not drop the match of song $id: $e');
      }
      return null;
    }
    _known[id] = made;
    await _prune(made);
    return made;
  }

  /// The copy of [id] already made, if any.
  Future<String?> _existing(String id) async {
    for (final path in {
      ?_known[id],
      for (final e in _extensions) p.join(cacheDir, '$id.$e'),
    }) {
      final s = await FileStat.stat(path);
      if (s.type == FileSystemEntityType.file && s.size > 0) {
        _known[id] = path;
        return path;
      }
    }
    _known.remove(id);
    return null;
  }

  /// Keeps the copies used last, up to [maxBytes] in all (and [current]).
  Future<void> _prune(String current) async {
    try {
      final files = <(File, FileStat)>[];
      await for (final e in Directory(cacheDir).list()) {
        if (e is File && _cacheName.hasMatch(p.basename(e.path))) {
          files.add((e, await e.stat()));
        }
      }
      files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      var total = 0;
      for (final (f, s) in files) {
        total += s.size;
        if (total <= maxBytes || f.path == current) continue;
        await f.delete();
        final id = p.basenameWithoutExtension(f.path);
        if (_known[id] == f.path) _known.remove(id);
      }
    } on Object catch (e) {
      _log.info('could not trim the Music library copies: $e');
    }
  }
}

/// A background copy waiting its turn.
class _Job {
  _Job(this.hash, this.id, this.later, this.done);

  final String hash;
  final String id;
  final bool later;
  final Completer<String?> done;
}
