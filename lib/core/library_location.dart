import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('library_location');

/// Where the music lives on Windows, as the user chose it. Kept in a small
/// file next to the database (not in it: it is needed before the library
/// opens, and the files must move while nothing uses them).
class LibrarySetting {
  const LibrarySetting({this.root, this.moveFrom, this.musicFolder = false});

  /// The chosen folder; null until the user chose one.
  final String? root;

  /// The previous folder while its files still have to move to [root].
  final String? moveFrom;

  /// [root] is the user's music folder, used as chosen: it is scanned like
  /// an added folder, and SnyBy's own files go in it as `Artist\Album\NN
  /// Title.ext`. False for folders chosen before (a "SnyBy" folder holding
  /// `objects\`), which keep working as they are until another is chosen.
  final bool musicFolder;

  bool get chosen => root != null;
}

class LibraryLocation {
  LibraryLocation(this.appSupport);
  final String appSupport;

  File get _file => File(p.join(appSupport, 'library_location.json'));

  /// `%USERPROFILE%\Music\SnyBy`: the folder used before the choice existed.
  static String defaultRoot() =>
      p.join(Platform.environment['USERPROFILE'] ?? '', 'Music', 'SnyBy');

  /// `%USERPROFILE%\Music`: offered on first start.
  static String defaultMusicFolder() =>
      p.join(Platform.environment['USERPROFILE'] ?? '', 'Music');

  Future<LibrarySetting> read() async {
    try {
      if (!await _file.exists()) return const LibrarySetting();
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      return LibrarySetting(
          root: j['root'] as String?,
          moveFrom: j['moveFrom'] as String?,
          musicFolder: j['musicFolder'] == true);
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
      if (s.musicFolder) 'musicFolder': true,
    }));
    await tmp.rename(_file.path);
  }
}

/// Why [to] cannot hold the library (null: it can). [from] is the current
/// folder.
Future<String?> checkLibraryFolder(String to, {String? from}) async {
  final target = p.normalize(p.absolute(to));
  if (from != null) {
    final current = p.normalize(p.absolute(from));
    if (p.equals(target, current)) return 'This is already the library folder.';
    if (p.isWithin(p.join(current, 'objects'), target) ||
        p.isWithin(p.join(current, '.snyby'), target)) {
      return 'Choose a folder outside the current library.';
    }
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

/// Moves the content store (`objects/`) from [from] to [to], file by file:
/// a rename on the same drive, else copy then delete. Files already at the
/// destination with the same size are kept (the store is named by content
/// hash). Safe to run again after an interruption. Returns the files moved.
Future<int> moveStore(String from, String to,
    {void Function(int done, int total)? onProgress}) async {
  final src = Directory(p.join(from, 'objects'));
  if (!await src.exists()) return 0;
  final files = await src
      .list(recursive: true, followLinks: false)
      .where((e) => e is File)
      .cast<File>()
      .where((f) => !f.path.endsWith('.part'))
      .toList();
  var done = 0;
  onProgress?.call(0, files.length);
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
    onProgress?.call(++done, files.length);
  }
  await removeEmptyDirs(src);
  return done;
}

/// Deletes the empty folders under [d], and [d] if that leaves it empty.
Future<void> removeEmptyDirs(Directory d) async {
  if (!await d.exists()) return;
  await for (final e in d.list(followLinks: false)) {
    if (e is Directory) await removeEmptyDirs(e);
  }
  if (await d.list().isEmpty) await d.delete();
}
