import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:snyby/library/device_music_library.dart';
import 'package:snyby/library/song_matcher.dart';

/// An iPhone Music library in memory.
class FakeDeviceMusicLibrary implements DeviceMusicLibrary {
  FakeDeviceMusicLibrary({this.access = MusicAccess.allowed});

  MusicAccess access;

  /// What the user answers when asked.
  MusicAccess answer = MusicAccess.allowed;
  int asked = 0;
  List<DeviceSong> _songs = [];

  /// [lastModified]: moves when [songList] is set.
  int modified = 1;
  List<DeviceSong> get songList => _songs;
  set songList(List<DeviceSong> songs) {
    _songs = songs;
    modified++;
  }

  /// Thrown by [songs] when set.
  Object? songsError;
  int listed = 0;
  final exported = <String>[];

  /// Songs whose copy waits until their completer completes.
  final gates = <String, Completer<void>>{};

  /// Songs copied into a QuickTime `.mov` (an MP3's audio).
  final movs = <String>{};

  /// The extension of each song's own file (Android).
  final formats = <String, String>{};

  /// Copies being made now, and the most at the same time.
  int copying = 0;
  int mostAtOnce = 0;

  /// Artwork by persistent id; the ids asked, in order.
  final artworks = <String, Uint8List>{};
  final artworkAsked = <String>[];

  @override
  Future<MusicAccess> status() async => access;

  @override
  Future<MusicAccess> requestAccess() async {
    asked++;
    return access = answer;
  }

  @override
  Future<List<DeviceSong>> songs() async {
    listed++;
    final e = songsError;
    if (e != null) throw e;
    return List.of(songList);
  }

  @override
  Future<int?> lastModified() async => modified;

  @override
  Future<String> export(String persistentId, String destPath) async {
    exported.add(persistentId);
    copying++;
    if (copying > mostAtOnce) mostAtOnce = copying;
    try {
      await gates[persistentId]?.future;
      if (!songList.any((s) => s.persistentId == persistentId)) {
        throw StateError('song $persistentId is gone');
      }
      final path = switch (formats[persistentId]) {
        final ext? => p.setExtension(destPath, '.$ext'),
        _ when movs.contains(persistentId) =>
          p.setExtension(destPath, '.mov'),
        _ => destPath,
      };
      await File(path).writeAsBytes([1, 2, 3, persistentId.length]);
      return path;
    } finally {
      copying--;
    }
  }

  @override
  Future<Uint8List?> artwork(String persistentId, {int maxSize = 512}) async {
    artworkAsked.add(persistentId);
    return artworks[persistentId];
  }
}
