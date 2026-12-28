import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/path_keys.dart';
import '../data/repo/library_repository.dart';

/// A music file SnyBy could not read (damaged, empty, or on a disk with
/// errors), as it was then.
class UnreadableSong {
  const UnreadableSong(this.path, this.size, this.mtime, {this.fails = 1});

  final String path;
  final int size;
  final int mtime; // epoch ms

  /// How many times in a row it could not be read, unchanged.
  final int fails;
}

/// The files of the user's folders that could not be read. After
/// [maxFails] tries the scan at start leaves them alone until they change
/// or the user asks: reading a damaged file can hold a disk up for a minute.
/// The second try is for a file another app had open. Per device, never
/// synced.
class UnreadableSongs {
  UnreadableSongs(this.repo, {required this.caseInsensitivePaths});

  final LibraryRepository repo;
  final bool caseInsensitivePaths;

  static const prefKey = 'unreadable_songs';
  static const maxFails = 2;

  final _byKey = <String, UnreadableSong>{};
  final _songs = ValueNotifier<List<UnreadableSong>>(const []);
  Future<void>? _loaded;
  Future<void> _saving = Future.value();

  /// What could not be read, once [load] is done.
  ValueListenable<List<UnreadableSong>> get songs => _songs;

  String _key(String path) =>
      pathKey(path, caseInsensitive: caseInsensitivePaths);

  Future<void> load() => _loaded ??= _load();

  Future<void> _load() async {
    final raw = await repo.pref(prefKey);
    if (raw == null) return;
    try {
      for (final e in jsonDecode(raw) as List<dynamic>) {
        if (e
            case {
              'path': final String path,
              'size': final int size,
              'mtime': final int mtime,
              'fails': final int fails,
            }) {
          _byKey[_key(path)] = UnreadableSong(path, size, mtime, fails: fails);
        }
      }
    } on Object {
      // Not ours any more: found again by the next scans.
    }
    _songs.value = List.unmodifiable(_byKey.values);
  }

  /// `(size, mtime)` of the files not to try again, by path.
  Future<Map<String, (int, int)>> leftAlone() async {
    await load();
    return {
      for (final s in _byKey.values)
        if (s.fails >= maxFails) s.path: (s.size, s.mtime),
    };
  }

  Future<void> failed(String path, int size, int mtime) async {
    await load();
    final before = _byKey[_key(path)];
    final same =
        before != null && before.size == size && before.mtime == mtime;
    _byKey[_key(path)] = UnreadableSong(path, size, mtime,
        fails: same ? before.fails + 1 : 1);
    await _save();
  }

  /// [path] was read.
  Future<void> forget(String path) async {
    await load();
    if (_byKey.remove(_key(path)) != null) await _save();
  }

  /// Forgets the files deleted from [root]. An unplugged folder keeps its
  /// list.
  Future<void> forgetGone(String root) async {
    await load();
    if (!await Directory(root).exists()) return;
    var changed = false;
    for (final s in _byKey.values.toList()) {
      if (p.isWithin(root, s.path) && !await File(s.path).exists()) {
        _byKey.remove(_key(s.path));
        changed = true;
      }
    }
    if (changed) await _save();
  }

  /// One write at a time, so the newest list is the one kept.
  Future<void> _save() {
    _songs.value = List.unmodifiable(_byKey.values);
    return _saving = _saving
        .then((_) => repo.setPref(
            prefKey,
            jsonEncode([
              for (final s in _byKey.values)
                {
                  'path': s.path,
                  'size': s.size,
                  'mtime': s.mtime,
                  'fails': s.fails,
                },
            ])))
        .catchError((Object _) {});
  }
}
