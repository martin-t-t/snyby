import 'dart:io' show Platform;

import 'package:path/path.dart' as p;

/// Compares file paths the way the file system does: on Windows `ABBA\x.mp3`
/// and `abba\x.mp3` are one file. For lookups only: a stored path keeps
/// its spelling. [caseInsensitive] defaults to Windows.
String pathKey(String path, {bool? caseInsensitive}) =>
    (caseInsensitive ?? Platform.isWindows)
        ? p.windows.normalize(path).toLowerCase()
        : p.normalize(path);
