import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/path_keys.dart';
import 'content_store.dart';

final _log = Logger('scanner');

class FileCandidate {
  const FileCandidate(this.path, this.size, this.mtime);
  final String path;
  final int size;
  final int mtime; // epoch ms
}

/// Walks a folder for audio files.
class Scanner {
  const Scanner({this.caseInsensitive});

  /// Paths compare without case (Windows, the default there).
  final bool? caseInsensitive;

  /// All audio files under [root] (recursive, no symlinks, hidden entries
  /// skipped). Entries with `(size, mtime)` equal to [known]`[path]` are
  /// skipped (the path compared as the file system does: [pathKey]).
  /// Unreadable entries are logged and skipped.
  Stream<FileCandidate> scan(String root,
      {Map<String, (int, int)> known = const {}}) async* {
    final dir = Directory(root);
    if (!await dir.exists()) return;
    final keyed = {
      for (final MapEntry(:key, :value) in known.entries)
        pathKey(key, caseInsensitive: caseInsensitive): value,
    };
    final entries = dir.list(recursive: true, followLinks: false).handleError(
        (Object e) => _log.warning('skipping unreadable entry: $e'),
        test: (e) => e is FileSystemException);
    await for (final entity in entries) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: root);
      if (p.split(rel).any((part) => part.startsWith('.'))) continue;
      final ext = p.extension(entity.path).replaceFirst('.', '');
      if (!ContentStore.isAudioExtension(ext)) continue;
      try {
        final stat = await entity.stat();
        final mtime = stat.modified.millisecondsSinceEpoch;
        final k =
            keyed[pathKey(entity.path, caseInsensitive: caseInsensitive)];
        if (k != null && k.$1 == stat.size && k.$2 == mtime) continue;
        yield FileCandidate(entity.path, stat.size, mtime);
      } on FileSystemException catch (e) {
        _log.warning('stat failed for ${entity.path}: $e');
      }
    }
  }
}
