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

  /// The moves of a folder change, written before each file moves (see
  /// [moveStore]); removed once the move is done.
  File get journal => File(p.join(appSupport, 'library_move.journal'));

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

/// Why the chosen library folder [root] cannot be used at start (null: it
/// can). It must exist: SnyBy never creates it again at start, so a drive
/// that is unplugged (USB, NAS, SD card), or another drive that took its
/// letter, does not get an empty library.
Future<String?> libraryFolderUnavailable(String root) async {
  try {
    if (await Directory(root).exists()) return null;
  } on FileSystemException {
    // Unreachable: same as missing.
  }
  return 'The music folder $root is not available: plug the drive back in '
      'and retry, or choose another folder.';
}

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
///
/// With a [journal], each readable file's destination is written there
/// before it moves, so a move interrupted then run again still knows where
/// every file went (its `(2)` included). A file missing from [from] with no
/// journal entry is checked against its content hash ([hashes], path →
/// SHA-256) before it is taken as moved: the file at its old name in [to]
/// may be one of the user's own.
Future<int> moveStore(String from, String to,
    {Iterable<String> owned = const [],
    Map<String, String> hashes = const {},
    Map<String, String>? renamed,
    File? journal,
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
  final moves =
      journal == null ? null : await _MoveJournal.open(journal, from, to);
  try {
    for (final rel in readable) {
      final f = File(p.joinAll([from, ...p.posix.split(rel)]));
      if (!p.isWithin(from, f.path)) continue;
      // Moved already (an interrupted move), or gone.
      if (!await f.exists()) {
        final dest =
            moves?.moved[rel] ?? await _findMoved(to, rel, hashes[rel]);
        if (dest != null && dest != rel) renamed?[rel] = dest;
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
        destRel = _numbered(rel, n);
      }
      await moves?.record(rel, destRel);
      await _moveFile(
          f, File(p.joinAll([to, ...p.posix.split(destRel)])), size);
      if (destRel != rel) renamed?[rel] = destRel;
      await _removeEmptyParents(f.parent, from);
      done++;
      onProgress?.call(done, total);
    }
  } finally {
    await moves?.close();
  }
  return done;
}

/// `Artist/Single.mp3` → `Artist/Single (n).mp3`.
String _numbered(String rel, int n) {
  final ext = p.posix.extension(rel);
  return '${rel.substring(0, rel.length - ext.length)} ($n)$ext';
}

/// Where [rel], gone from the old folder with no journal entry, is in [to]:
/// the file at its name, or at `… (n)`, whose content is [hash]. Without a
/// hash, the file at its name is trusted (as before the journal); with one
/// and no match, null (logged).
Future<String?> _findMoved(String to, String rel, String? hash) async {
  if (hash == null) return rel;
  for (var n = 1;; n++) {
    final candidate = n == 1 ? rel : _numbered(rel, n);
    final f = File(p.joinAll([to, ...p.posix.split(candidate)]));
    if (!await f.exists()) {
      if (n == 1) continue;
      break;
    }
    if (await sha256File(f.path) == hash) return candidate;
  }
  _log.warning('$rel: not found in the new folder');
  return null;
}

/// The journal of a move: a first line with both folders, then one line per
/// file, `[old, new]`, written (and flushed) before the file moves.
class _MoveJournal {
  _MoveJournal(this._out, this.moved);

  final RandomAccessFile _out;

  /// Old → new path of the files whose move began earlier.
  final Map<String, String> moved;

  static Future<_MoveJournal> open(File file, String from, String to) async {
    final header = jsonEncode({'from': from, 'to': to});
    final moved = <String, String>{};
    var keep = false;
    var endsWithNewline = true;
    if (await file.exists()) {
      try {
        final text = await file.readAsString();
        final lines = const LineSplitter().convert(text);
        if (lines.isNotEmpty && lines.first == header) {
          keep = true;
          endsWithNewline = text.endsWith('\n');
          for (final line in lines.skip(1)) {
            try {
              final e = (jsonDecode(line) as List<dynamic>).cast<String>();
              moved[e[0]] = e[1];
            } on Object {
              // A line cut by the interruption: its file had not moved.
            }
          }
        }
      } on Object catch (e) {
        _log.warning('unreadable move journal, starting it again: $e');
      }
    }
    await file.parent.create(recursive: true);
    final out = await file.open(mode: keep ? FileMode.append : FileMode.write);
    if (!keep) {
      await out.writeString('$header\n');
    } else if (!endsWithNewline) {
      await out.writeString('\n');
    }
    await out.flush();
    return _MoveJournal(out, moved);
  }

  Future<void> record(String rel, String dest) async {
    moved[rel] = dest;
    await _out.writeString('${jsonEncode([rel, dest])}\n');
    await _out.flush();
  }

  Future<void> close() => _out.close();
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
