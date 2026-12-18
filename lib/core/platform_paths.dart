import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/device_kind.dart';
import 'library_location.dart';

/// Where SnyBy keeps its files on the current platform.
class PlatformPaths {
  PlatformPaths({required this.libraryRoot, required this.appSupport});

  /// The library folder. Windows: the user's music folder, where SnyBy
  /// saves songs as `Artist/Album/01 Title.ext` (and older ones under
  /// `objects/`). iOS: the app's own folder (`objects/`, `Inbox/`).
  final String libraryRoot;

  /// Database, logs, identity.
  final String appSupport;

  String get inbox => p.join(libraryRoot, 'Inbox');

  String? _animeRoot;

  /// Downloaded episodes (0.7.1, E3): `Anime/<Show>/<Show> - 06.mkv`. On
  /// Windows the folder the user chose (see `EpisodesFolder`), set
  /// at start and on a change; else `<library>/Anime`.
  String get animeRoot => _animeRoot ?? p.join(libraryRoot, 'Anime');
  set animeRoot(String folder) => _animeRoot = folder;

  static Future<PlatformPaths> resolve() async {
    final support = (await getApplicationSupportDirectory()).path;
    final String root;
    String? chosen;
    if (Platform.isWindows) {
      // Chosen on first start (LibrarySetup), else the old default.
      chosen = (await LibraryLocation(support).read()).root;
      root = chosen ?? LibraryLocation.defaultRoot();
    } else {
      root = p.join((await getApplicationDocumentsDirectory()).path, 'SnyBy');
    }
    // A folder the user chose is never created here: the setup checked it
    // is there (an unplugged drive must not get an empty library on
    // whatever drive takes its letter).
    if (chosen == null) await Directory(root).create(recursive: true);
    if (DeviceKind.isPhone) {
      await Directory(p.join(root, 'Inbox')).create(recursive: true);
    }
    return PlatformPaths(libraryRoot: root, appSupport: support);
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
