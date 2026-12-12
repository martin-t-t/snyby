import 'dart:io';

import 'database.dart';

/// Opens the database in [file] and reads from it once, which opens it for
/// real and runs any upgrade. Throws when that fails (a damaged or locked
/// file, an upgrade that failed); the database is closed then.
Future<AppDatabase> openAppDatabase(File file) async {
  final db = AppDatabase.file(file);
  try {
    await db.customSelect('SELECT COUNT(*) AS n FROM device_prefs').get();
    return db;
  } on Object {
    try {
      await db.close().timeout(const Duration(seconds: 5));
    } on Object {
      // Failed to open: nothing to close.
    }
    rethrow;
  }
}

/// Puts a database that cannot open aside: [file] (and its `-wal` and
/// `-shm` files) is renamed `<name>.broken-<time>`, never deleted. Returns
/// the new path. When a rename fails, what was renamed is put back and the
/// error is thrown: the database stays as it was.
Future<String> setAsideDatabase(File file, {DateTime? now}) async {
  final stamp = (now ?? DateTime.now())
      .toIso8601String()
      .replaceAll(RegExp(r'[:.]'), '-');
  final aside = '${file.path}.broken-$stamp';
  final moved = <String>[];
  try {
    for (final suffix in const ['', '-wal', '-shm']) {
      final f = File('${file.path}$suffix');
      if (!await f.exists()) continue;
      await f.rename('$aside$suffix');
      moved.add(suffix);
    }
  } on Object {
    for (final suffix in moved.reversed) {
      try {
        await File('$aside$suffix').rename('${file.path}$suffix');
      } on Object {
        // Still under its new name: kept anyway.
      }
    }
    rethrow;
  }
  return aside;
}
