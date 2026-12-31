import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'video_files.dart';
import 'video_store.dart';

/// A video file found in a folder.
class FoundFile {
  const FoundFile(this.path, this.size);
  final String path;
  final int size;
}

/// A file matched to a video of the part.
typedef VideoMatch = ({FoundFile file, VideoRef ref, bool byHand});

typedef VideoScan = ({List<VideoMatch> matched, List<FoundFile> unmatched});

/// Lists the video files under a folder; tests give their own.
typedef ListVideos = Future<List<FoundFile>> Function(String folder);

Future<List<FoundFile>> listVideosOnDisk(String folder) async {
  final dir = Directory(folder);
  if (!await dir.exists()) return const [];
  final out = <FoundFile>[];
  await for (final e in dir.list(recursive: true, followLinks: false)
      .handleError((Object _) {})) {
    if (e is! File) continue;
    final ext = p.extension(e.path).replaceFirst('.', '').toLowerCase();
    if (!videoExtensions.contains(ext)) continue;
    try {
      out.add(FoundFile(e.path, await e.length()));
    } on FileSystemException {
      // Gone or locked: left out of this scan.
    }
  }
  return out;
}

/// Videos from folders you already have (plan 0.7.1, Task 5; spec §5.4).
/// The folders are this device's own (a device pref); files are referenced
/// where they are, never copied.
class VideoFolders {
  VideoFolders(this.store,
      {required this.foldersPref, required this.matchesPref, ListVideos? list})
      : _list = list ?? listVideosOnDisk;

  final VideoStore store;
  final ListVideos _list;

  /// The device prefs: the folders, and the files you matched by hand
  /// (path → the video, see [VideoStore.encodeRef]).
  final String foldersPref;
  final String matchesPref;

  Future<List<String>> folders() async =>
      _decodeList(await store.pref(foldersPref));

  Future<void> addFolder(String folder) async {
    final l = await folders();
    if (l.any((f) => p.equals(f, folder))) return;
    await store.setPref(foldersPref, jsonEncode([...l, folder]));
  }

  Future<void> removeFolder(String folder) async {
    final l = [for (final f in await folders()) if (!p.equals(f, folder)) f];
    await store.setPref(foldersPref, jsonEncode(l));
  }

  Future<Map<String, String>> _byHand() async {
    final s = await store.pref(matchesPref);
    if (s == null || s.isEmpty) return {};
    try {
      return {
        for (final e in (jsonDecode(s) as Map<String, dynamic>).entries)
          e.key: e.value as String
      };
    } on Object {
      return {};
    }
  }

  /// Matches a file yourself; it is kept for the next scans.
  Future<void> rememberMatch(String path, VideoRef ref) async {
    final m = await _byHand()..[path] = store.encodeRef(ref);
    await store.setPref(matchesPref, jsonEncode(m));
  }

  static List<String> _decodeList(String? s) {
    if (s == null || s.isEmpty) return const [];
    try {
      return [for (final x in jsonDecode(s) as List<dynamic>) x as String];
    } on Object {
      return const [];
    }
  }

  /// Reads the folders; [match] says which video a file is, for those you
  /// did not match by hand.
  Future<VideoScan> scanWith(VideoRef? Function(String path) match) async {
    final byHand = await _byHand();
    final matched = <VideoMatch>[];
    final unmatched = <FoundFile>[];
    final seen = <String>{};
    for (final folder in await folders()) {
      for (final f in await _list(folder)) {
        if (!seen.add(p.normalize(f.path))) continue;
        final text = byHand[f.path];
        final hand = text == null ? null : store.decodeRef(text);
        final ref = hand ?? match(f.path);
        if (ref == null) {
          unmatched.add(f);
        } else {
          matched.add((file: f, ref: ref, byHand: hand != null));
        }
      }
    }
    return (matched: matched, unmatched: unmatched);
  }

  /// Records what [scan] matched, and forgets folder files that are gone
  /// or no longer in a folder.
  Future<void> record(VideoScan scan) async {
    final keep = <VideoRef>{};
    for (final m in scan.matched) {
      keep.add(m.ref);
      final old = await store.fileHere(m.ref);
      // A download or link already there stays; a folder file is updated.
      if (old != null &&
          (!old.inOwnFolder ||
              (old.path == m.file.path && old.size == m.file.size))) {
        continue;
      }
      await store.addFile(
        m.ref,
        path: m.file.path,
        size: m.file.size,
        source: EpisodeSource.folder,
        releaseName: p.basename(m.file.path),
      );
    }
    for (final f in await store.filesHere(inOwnFolders: true)) {
      if (!keep.contains(f.ref)) await store.removeFile(f.ref);
    }
  }
}
