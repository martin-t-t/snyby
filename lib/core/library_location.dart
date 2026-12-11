import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'hashing.dart';

final _log = Logger('library_location');

/// Where the music lives on Windows, as the user chose it. Kept in a small
/// file next to the database (not in it: it is needed before the library
/// opens, and the files must move while nothing uses them).
class LibrarySetting {
  const LibrarySetting({this.root, this.moveFrom});

  /// The chosen folder; null until the user chose one.
  final String? root;

  /// The previous folder while its files still have to move to [root].
  final String? moveFrom;

  bool get chosen => root != null;
}

class LibraryLocation {
  LibraryLocation(this.appSupport);
  final String appSupport;

  File get _file => File(p.join(appSupport, 'library_location.json'));

  /// `%USERPROFILE%\Music\SnyBy`: the folder used before the choice existed.
  static String defaultRoot() =>
      p.join(Platform.environment['USERPROFILE'] ?? '', 'Music', 'SnyBy');

  Future<LibrarySetting> read() async {
    try {
      if (!await _file.exists()) return const LibrarySetting();
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      return LibrarySetting(
          root: j['root'] as String?, moveFrom: j['moveFrom'] as String?);
    } on Object catch (e) {
      _log.warning('unreadable library location, asking again: $e');
      return const LibrarySetting();
    }
  }

  Future<void> write(LibrarySetting s) async {
    await Directory(appSupport).create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({
      'root': s.root,
      if (s.moveFrom != null) 'moveFrom': s.moveFrom,
    }));
    await tmp.rename(_file.path);
  }
}

/// The library folder for a folder the user picked: that folder itself
/// (0.7.8). Music already in it joins the library; downloads and imports
/// are saved in it as `Artist\Album\01 Title.ext`.
String libraryFolderIn(String picked) => p.normalize(picked);

/// Why [to] cannot hold the library (null: it can). [from] is the current
/// folder.
Future<String?> checkLibraryFolder(String to, {String? from}) async {
  final target = p.normalize(p.absolute(to));
  if (from != null) {
    final current = p.normalize(p.absolute(from));
    if (p.equals(target, current)) return 'This is already the library folder.';
    if (p.isWithin(p.join(current, 'objects'), target)) {
      return 'Choose a folder outside the current library.';
    }
  }
  // A whole drive would be scanned, system folders included.
  if (p.split(target).length < 2) {
    return 'Choose a folder, not a whole drive.';
  }
  try {
    final dir = Directory(target);
    await dir.create(recursive: true);
    final probe = File(p.join(target, '.snyby-write-test'));
    await probe.writeAsString('ok');
    await probe.delete();
    return null;
  } on FileSystemException catch (e) {
    return 'SnyBy cannot write to this folder (${e.osError?.message ?? e.message}).';
  }
}

/// Moves the files SnyBy owns from [from] to [to], file by file: a rename on
/// the same drive, else copy then delete. Safe to run again after an
/// interruption. Returns the files moved.
///
/// The hash-named store (`objects/`) moves whole; files already at the
/// destination with the same size are kept (they are named by content).
/// [owned] lists the other store files (`local_files` paths, relative, `/`):
/// the readable ones (`Artist/Album/01 Title.ext`). One whose place is taken
/// in [to] by another file goes to `… (2).ext`, and [renamed] gets
/// old → new path. The user's own files in [from] stay where they are.
Future<int> moveStore(String from, String to,
    {Iterable<String> owned = const [],
    Map<String, String>? renamed,
    void Function(int done, int total)? onProgress}) async {
  final src = Directory(p.join(from, 'objects'));
  final files = await src.exists()
      ? await src
          .list(recursive: true, followLinks: false)
          .where((e) => e is File)
          .cast<File>()
          .where((f) => !f.path.endsWith('.part'))
          .toList()
      : <File>[];
  final readable = [
    for (final rel in owned)
      if (!rel.startsWith('objects/')) rel,
  ];
  final total = files.length + readable.length;
  var done = 0;
  onProgress?.call(0, total);
  for (final f in files) {
    final rel = p.relative(f.path, from: src.path);
    final dest = File(p.join(to, 'objects', rel));
    await dest.parent.create(recursive: true);
    final size = await f.length();
    if (await dest.exists() && await dest.length() == size) {
      await f.delete();
    } else {
      try {
        await f.rename(dest.path);
      } on FileSystemException {
        // Another drive: copy, then swap in, then remove the original.
        final part = File('${dest.path}.part');
        await f.copy(part.path);
        if (await part.length() != size) {
          await part.delete();
          throw FileSystemException('copy is incomplete', f.path);
        }
        if (await dest.exists()) await dest.delete();
        await part.rename(dest.path);
        await f.delete();
      }
    }
    // Counted outside the call: `?.` skips its arguments without a listener.
    done++;
    onProgress?.call(done, total);
  }
  await _removeEmptyDirs(src);
  for (final rel in readable) {
    final f = File(p.joinAll([from, ...p.posix.split(rel)]));
    if (!p.isWithin(from, f.path)) continue;
    // Moved already (an interrupted move), or gone.
    if (!await f.exists()) {
      done++;
      onProgress?.call(done, total);
      continue;
    }
    final size = await f.length();
    var destRel = rel;
    for (var n = 2;; n++) {
      final dest = File(p.joinAll([to, ...p.posix.split(destRel)]));
      if (!await dest.exists()) break;
      // This very file, copied before an interruption.
      if (await dest.length() == size &&
          await sha256File(dest.path) == await sha256File(f.path)) {
        break;
      }
      final ext = p.posix.extension(rel);
      destRel = '${rel.substring(0, rel.length - ext.length)} ($n)$ext';
    }
    await _moveFile(f, File(p.joinAll([to, ...p.posix.split(destRel)])), size);
    if (destRel != rel) renamed?[rel] = destRel;
    await _removeEmptyParents(f.parent, from);
    done++;
    onProgress?.call(done, total);
  }
  return done;
}

/// Moves [f] to [dest]; a [dest] that exists is [f]'s own copy.
Future<void> _moveFile(File f, File dest, int size) async {
  await dest.parent.create(recursive: true);
  if (await dest.exists()) {
    await f.delete();
    return;
  }
  try {
    await f.rename(dest.path);
  } on FileSystemException {
    final part = File('${dest.path}.part');
    await f.copy(part.path);
    if (await part.length() != size) {
      await part.delete();
      throw FileSystemException('copy is incomplete', f.path);
    }
    await part.rename(dest.path);
    await f.delete();
  }
}

/// Removes [d] and its parents while they are empty, up to [root] (kept).
Future<void> _removeEmptyParents(Directory d, String root) async {
  var dir = d;
  while (p.isWithin(root, dir.path)) {
    try {
      if (!await dir.exists() || !await dir.list().isEmpty) return;
      await dir.delete();
    } on FileSystemException {
      return;
    }
    dir = dir.parent;
  }
}

Future<void> _removeEmptyDirs(Directory d) async {
  if (!await d.exists()) return;
  await for (final e in d.list(followLinks: false)) {
    if (e is Directory) await _removeEmptyDirs(e);
  }
  if (await d.list().isEmpty) await d.delete();
}
