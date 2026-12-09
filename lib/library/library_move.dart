import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/library_location.dart';
import '../data/db/database.dart';
import 'content_store.dart';
import 'store_names.dart';

final _log = Logger('library_move');

/// Pref set in the same transaction as the index update: the move to this
/// folder is committed, only the clean-up may be left.
const _committedKey = 'library_moved_to';

/// Moves SnyBy's own files (index rows with source 'store', in the old
/// `objects/` layout or the readable one) from [from] into the music
/// folder [to], named `Artist\Album\NN Title.ext` after their tracks, and
/// points the index at them. The user's own files (source 'external', in
/// added folders or the old music folder) are not touched.
///
/// Safe to run again after an interruption: each file's new name is
/// written to [journal] before the file moves, and the index changes in one
/// transaction at the end. A file whose source is gone and that never
/// moved loses its row (the next sync downloads it again). Returns the
/// number of files moved.
Future<int> moveLibrary({
  required AppDatabase db,
  required String from,
  required String to,
  required File journal,
  void Function(int done, int total)? onProgress,
}) async {
  final committed = await _pref(db, _committedKey);
  final plan = await _readJournal(journal);
  if (committed != null && p.equals(committed, to)) {
    // The index already points into [to] (stopped before the setting was
    // saved): only the clean-up is left.
    await _cleanUp(from, plan, journal);
    return 0;
  }
  if (committed != null) await _clearPref(db, _committedKey);

  final source = ContentStore(from);
  final target = ContentStore(to, readable: true);
  final rows = await (db.select(db.localFiles)
        ..where((f) => f.source.equals('store')))
      .get();
  final names = <String, StoreName>{};
  for (final t in await db.select(db.tracks).get()) {
    if (!t.deleted || !names.containsKey(t.contentHash)) {
      names[t.contentHash] = StoreName.fromTrack(t);
    }
  }

  final moved = <String, String>{}; // old relative path -> new one
  var done = 0;
  onProgress?.call(0, rows.length);
  await Directory(to).create(recursive: true);
  for (final row in rows) {
    final String src;
    try {
      src = source.resolveRelative(row.path);
    } on ArgumentError {
      continue;
    }
    final srcFile = File(src);
    final planned = plan[row.path];
    if (planned != null) {
      final planDst = File(target.resolveRelative(planned));
      final srcThere = await srcFile.exists();
      final dstSize = await planDst.exists() ? await planDst.length() : null;
      if (!srcThere) {
        // Moved before the interruption (or lost: the row goes).
        if (dstSize != null && dstSize > 0) {
          moved[row.path] = planned;
        } else if (dstSize == 0) {
          await planDst.delete(); // our empty claim
        }
        onProgress?.call(++done, rows.length);
        continue;
      }
      final size = await srcFile.length();
      if (dstSize == size && size > 0) {
        // Copied before the interruption: the original goes.
        await srcFile.delete();
        moved[row.path] = planned;
        onProgress?.call(++done, rows.length);
        continue;
      }
      if (dstSize == 0) {
        // The name was claimed, the file had not arrived.
        await ContentStore.fillClaimed(src, planDst.path, move: true);
        moved[row.path] = planned;
        onProgress?.call(++done, rows.length);
        continue;
      }
      // Anything else at that name is not ours: a fresh name below.
    }
    if (!await srcFile.exists()) {
      _log.warning('store file ${row.path} is missing; its row goes');
      onProgress?.call(++done, rows.length);
      continue;
    }
    final ext = p.extension(src).replaceFirst('.', '').toLowerCase();
    final name = names[row.contentHash] ??
        StoreName(title: row.contentHash.substring(0, 12));
    final dst = await target.claim(name, ext);
    final rel = target.relative(dst);
    await journal.parent.create(recursive: true);
    await journal.writeAsString('${jsonEncode([row.path, rel])}\n',
        mode: FileMode.append, flush: true);
    plan[row.path] = rel;
    try {
      await ContentStore.fillClaimed(src, dst, move: true);
    } catch (_) {
      // The claimed name is ours and empty: free it.
      try {
        if (await File(dst).length() == 0) await File(dst).delete();
      } on FileSystemException catch (_) {}
      rethrow;
    }
    moved[row.path] = rel;
    onProgress?.call(++done, rows.length);
  }

  // One transaction: the index points at the new files, all at once.
  await db.transaction(() async {
    await (db.delete(db.localFiles)..where((f) => f.source.equals('store')))
        .go();
    for (final row in rows) {
      final rel = moved[row.path];
      if (rel == null) continue;
      final f = File(target.resolveRelative(rel));
      await db.into(db.localFiles).insertOnConflictUpdate(row
          .toCompanion(false)
          .copyWith(
              path: Value(rel),
              size: Value(await f.length()),
              mtime: Value((await f.stat()).modified.millisecondsSinceEpoch),
              missing: const Value(false)));
    }
    await db.into(db.devicePrefs).insertOnConflictUpdate(
        DevicePrefsCompanion.insert(key: _committedKey, value: to));
  });
  await _cleanUp(from, plan, journal);
  return moved.length;
}

/// Removes the folders the move emptied in [from] (never [from] itself),
/// then the journal.
Future<void> _cleanUp(
    String from, Map<String, String> plan, File journal) async {
  final source = ContentStore(from);
  for (final old in plan.keys) {
    try {
      await pruneEmptyDirsUpTo(p.dirname(source.resolveRelative(old)), from);
    } on ArgumentError catch (_) {}
  }
  final objects = Directory(p.join(from, 'objects'));
  if (await objects.exists()) await removeEmptyDirs(objects);
  if (await journal.exists()) await journal.delete();
}

Future<Map<String, String>> _readJournal(File journal) async {
  final plan = <String, String>{};
  if (!await journal.exists()) return plan;
  for (final line in await journal.readAsLines()) {
    if (line.trim().isEmpty) continue;
    try {
      final e = (jsonDecode(line) as List<dynamic>).cast<String>();
      plan[e[0]] = e[1]; // later lines win
    } on Object catch (_) {
      // A line cut short by the interruption: its file had not moved.
    }
  }
  return plan;
}

Future<String?> _pref(AppDatabase db, String key) async =>
    (await (db.select(db.devicePrefs)..where((x) => x.key.equals(key)))
            .getSingleOrNull())
        ?.value;

Future<void> _clearPref(AppDatabase db, String key) =>
    (db.delete(db.devicePrefs)..where((x) => x.key.equals(key))).go();
