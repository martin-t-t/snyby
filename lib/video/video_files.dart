import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/safe_file_name.dart';
import 'video_store.dart';

final _log = Logger('video.files');

/// The video files SnyBy downloads and plays.
const videoExtensions = {'mkv', 'mp4', 'webm', 'avi'};

/// Whether [path] names a video file SnyBy plays (by its extension).
bool isVideoPath(String path) {
  final name = path.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  return dot > 0 &&
      videoExtensions.contains(name.substring(dot + 1).toLowerCase());
}

/// A show title as a folder and file name on Windows: no forbidden
/// character, no trailing dot or space, no device name (CON, NUL, COM1…).
String safeName(String s) {
  var t = stripTrailingDotsAndSpaces(s
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim());
  if (t.length > 80) t = stripTrailingDotsAndSpaces(t.substring(0, 80).trim());
  return t.isEmpty ? 'Show' : avoidWindowsDeviceName(t);
}

/// The folder of a show's copied videos on this device.
String copiesFolder(String root, String showId) => p.join(root, showId);

/// The file name of [path], written on Windows or here.
String videoFileName(String path) =>
    path.contains(r'\') ? p.windows.basename(path) : p.basename(path);

/// Where this device's video file is now. On the iPhone the app's folder
/// moves with each update, so a recorded path may be stale: the file is
/// looked for again by its name in [root] — in the show's folder of
/// copies (`<show id>`), in the folder the path named (downloads go to
/// `<Show>/<Show> - 06.mkv`), then in any folder right inside it.
String? videoFileHere(String root, {required String showId,
    required String path}) {
  if (File(path).existsSync()) return path;
  final name = videoFileName(path);
  if (!_plainName(name)) return null;
  String? at(String dir) {
    final f = p.join(dir, name);
    return File(f).existsSync() ? f : null;
  }

  final byId = at(copiesFolder(root, showId));
  if (byId != null) return byId;
  final folder = videoFileName(_parentOf(path));
  if (_plainName(folder)) {
    final byShow = at(p.join(root, folder));
    if (byShow != null) return byShow;
  }
  try {
    for (final d in Directory(root).listSync(followLinks: false)) {
      if (d is! Directory) continue;
      final f = at(d.path);
      if (f != null) return f;
    }
  } on FileSystemException {
    // No folder here (yet).
  }
  return null;
}

/// [videoFileHere] for a recorded file.
String? fileOnDisk(String root, VideoFile f) =>
    videoFileHere(root, showId: f.ref.showId, path: f.path);

/// A file or folder name that stays where it is joined.
bool _plainName(String s) =>
    s.isNotEmpty && s != '.' && s != '..' && !s.contains(RegExp(r'[/\\]'));

/// The folder of [path], written on Windows or here.
String _parentOf(String path) =>
    path.contains(r'\') ? p.windows.dirname(path) : p.dirname(path);

/// Deletes [files] from this device's disk and forgets them. A file that
/// is already gone is only forgotten; one that can't be deleted (in use,
/// say) stays recorded and is returned.
Future<List<F>> deleteVideoFiles<F extends VideoFile>(
  VideoStore store,
  String root,
  Iterable<F> files,
) async {
  final failed = <F>[];
  for (final f in files) {
    if (f.deviceId != store.deviceId) continue;
    // On the iPhone the recorded path may be stale: look again.
    final path = fileOnDisk(root, f);
    if (path != null && !isVideoPath(path)) {
      // Never a file other than a video, whatever the row says.
      _log.warning('not deleting $path: not a video');
      failed.add(f);
      continue;
    }
    if (path != null) {
      try {
        await File(path).delete();
      } on FileSystemException catch (e) {
        _log.warning('could not delete $path', e);
        failed.add(f);
        continue;
      }
    }
    await store.removeFile(f.ref);
  }
  return failed;
}
