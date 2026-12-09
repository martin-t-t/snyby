import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'library_location.dart';

/// Where SnyBy keeps its files on the current platform.
class PlatformPaths {
  PlatformPaths(
      {required this.libraryRoot,
      required this.appSupport,
      this.musicFolder = false});

  /// Content store root (`objects/`, `Inbox/` on iOS), or the user's music
  /// folder ([musicFolder]).
  final String libraryRoot;

  /// Windows: [libraryRoot] is the music folder the user chose. It is
  /// scanned like an added folder and SnyBy's files go in it by artist and
  /// album ([LibrarySetting.musicFolder]).
  final bool musicFolder;

  /// Database, logs, identity.
  final String appSupport;

  String get inbox => p.join(libraryRoot, 'Inbox');

  static Future<PlatformPaths> resolve() async {
    final support = (await getApplicationSupportDirectory()).path;
    final String root;
    var musicFolder = false;
    if (Platform.isWindows) {
      // Chosen on first start (LibrarySetup), else the old default.
      final setting = await LibraryLocation(support).read();
      root = setting.root ?? LibraryLocation.defaultRoot();
      musicFolder = setting.root != null && setting.musicFolder;
    } else {
      root = p.join((await getApplicationDocumentsDirectory()).path, 'SnyBy');
    }
    await Directory(root).create(recursive: true);
    if (Platform.isIOS) {
      await Directory(p.join(root, 'Inbox')).create(recursive: true);
    }
    return PlatformPaths(
        libraryRoot: root, appSupport: support, musicFolder: musicFolder);
  }

  /// Converts a store path relative to [libraryRoot] (POSIX separators, as
  /// stored in the DB) to an absolute platform path.
  String absoluteStorePath(String relativePosix) =>
      p.joinAll([libraryRoot, ...p.posix.split(relativePosix)]);

  /// Converts an absolute path inside [libraryRoot] to the POSIX relative form
  /// stored in the DB.
  String relativeStorePath(String absolute) =>
      p.posix.joinAll(p.split(p.relative(absolute, from: libraryRoot)));
}
