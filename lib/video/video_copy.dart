import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'video_files.dart';
import 'video_store.dart';

final _log = Logger('video.copy');

/// Copies [deviceId]'s file of a video into a file (resuming).
typedef VideoFetch = Future<void> Function(
    String deviceId, VideoRef ref, File dest,
    {void Function(int received, int? total)? onProgress});

/// One copy in progress, or failed.
class VideoCopy {
  VideoCopy(this.ref);
  final VideoRef ref;
  int received = 0;
  int? total;
  String? error;

  double? get share =>
      total == null || total == 0 ? null : (received / total!).clamp(0.0, 1.0);
}

/// Copies videos from the PC to this device (0.7.8: the iPhone plays
/// what it has), one at a time, and removes copies to free space.
class VideoCopier extends ChangeNotifier {
  VideoCopier({required this.store, required this.fetchVideo,
      required this.root});

  final VideoStore store;
  final VideoFetch fetchVideo;

  /// The part's folder on this device (changed by Settings on the PC).
  String root;

  final _copies = <VideoRef, VideoCopy>{};
  Future<void> _queue = Future.value();

  /// The copy of a video in progress (or failed), if any.
  VideoCopy? copyFor(VideoRef ref) => _copies[ref];

  /// Copies [from] (another device's file) here. Waits behind the copies
  /// already asked for.
  Future<void> copyVideo(VideoFile from) {
    final running = _copies[from.ref];
    if (running != null && running.error == null) return _queue;
    final c = VideoCopy(from.ref)..total = from.size;
    _copies[from.ref] = c;
    notifyListeners();
    return _queue = _queue.then((_) => _run(from, c));
  }

  Future<void> _run(VideoFile from, VideoCopy c) async {
    final dir = Directory(copiesFolder(root, from.ref.showId));
    final name = videoFileName(from.path);
    final dest = File(p.join(dir.path, name));
    final part = File('${dest.path}.part');
    try {
      await dir.create(recursive: true);
      var last = DateTime.now();
      await fetchVideo(from.deviceId, from.ref, part,
          onProgress: (got, total) {
        c
          ..received = got
          ..total = total ?? c.total;
        final now = DateTime.now();
        if (now.difference(last).inMilliseconds >= 250) {
          last = now;
          notifyListeners();
        }
      });
      final size = await part.length();
      if (from.size > 0 && size != from.size) {
        throw StateError('got $size of ${from.size} bytes');
      }
      if (dest.existsSync()) await dest.delete();
      await part.rename(dest.path);
      await store.addFile(
        from.ref,
        path: dest.path,
        size: size,
        source: EpisodeSource.copy,
        durationMs: from.durationMs,
        releaseName: from.releaseName,
      );
      _copies.remove(from.ref);
      _log.info('copied ${from.ref} ($size bytes)');
    } on Object catch (e) {
      _log.warning('copy of ${from.ref} failed', e);
      c.error = e is SocketException || e is HandshakeException
          ? 'Your PC can’t be reached. Open SnyBy on it, on the same Wi-Fi.'
          : '$e';
    }
    notifyListeners();
  }

  /// Forgets a failed copy (its partial file is kept to resume).
  void dismissCopy(VideoRef ref) {
    if (_copies.remove(ref) != null) notifyListeners();
  }

  /// Deletes this device's copy of a video.
  Future<void> removeVideo(VideoFile here) async {
    final path = fileOnDisk(root, here);
    if (path != null) {
      try {
        await File(path).delete();
      } on FileSystemException catch (e) {
        _log.warning('could not delete $path', e);
      }
    }
    await store.removeFile(here.ref);
    notifyListeners();
  }
}
