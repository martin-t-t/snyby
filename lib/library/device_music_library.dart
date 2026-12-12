import 'dart:io';

import 'package:flutter/services.dart';

import 'song_matcher.dart';

/// Whether SnyBy may read the iPhone's Music library.
enum MusicAccess {
  /// Not asked yet.
  unknown,
  allowed,

  /// Refused, or restricted (Screen Time): asked again only from Settings.
  denied,

  /// No such library here (not an iPhone).
  unavailable,
}

/// The iPhone's own Music library (`ios/Runner/AppDelegate.swift`,
/// `MediaLibraryChannel`): only songs stored on the iPhone without DRM
/// (synced from Finder or iTunes, DRM-free purchases). Apple Music and
/// cloud songs are never listed nor read.
abstract class DeviceMusicLibrary {
  Future<MusicAccess> status();

  /// Shows the system prompt when not asked yet.
  Future<MusicAccess> requestAccess();

  /// Every song stored on this device without DRM.
  Future<List<DeviceSong>> songs();

  /// When the Music library last changed (epoch ms; null: unknown). The
  /// songs are listed again only when it moved.
  Future<int?> lastModified();

  /// Copies the song [persistentId] next to [destPath] (`.m4a`), as it is
  /// when possible: [destPath] itself, or the same name with the extension
  /// of the container its audio fits in (`.mov` for an MP3). Returns the
  /// path written. Throws when it is gone or cannot be read.
  Future<String> export(String persistentId, String destPath);

  /// The artwork of the song [persistentId] (JPEG, at most [maxSize] px on
  /// its longer side), or null when it has none or is gone.
  Future<Uint8List?> artwork(String persistentId, {int maxSize = 512});

  /// The iPhone's library on iOS; nothing elsewhere.
  static DeviceMusicLibrary forPlatform() =>
      Platform.isIOS ? IosMusicLibrary() : const NoDeviceMusicLibrary();
}

/// No Music library (Windows, tests).
class NoDeviceMusicLibrary implements DeviceMusicLibrary {
  const NoDeviceMusicLibrary();

  @override
  Future<MusicAccess> status() async => MusicAccess.unavailable;
  @override
  Future<MusicAccess> requestAccess() async => MusicAccess.unavailable;
  @override
  Future<List<DeviceSong>> songs() async => const [];
  @override
  Future<int?> lastModified() async => null;
  @override
  Future<String> export(String persistentId, String destPath) async =>
      throw StateError('no Music library on this device');
  @override
  Future<Uint8List?> artwork(String persistentId, {int maxSize = 512}) async =>
      null;
}

/// `snyby/media_library` (iOS, `MPMediaLibrary`).
class IosMusicLibrary implements DeviceMusicLibrary {
  static const _channel = MethodChannel('snyby/media_library');

  static MusicAccess _access(String? s) => switch (s) {
        'authorized' => MusicAccess.allowed,
        'notDetermined' => MusicAccess.unknown,
        'denied' || 'restricted' => MusicAccess.denied,
        _ => MusicAccess.unavailable,
      };

  @override
  Future<MusicAccess> status() async =>
      _access(await _channel.invokeMethod<String>('authorizationStatus'));

  @override
  Future<MusicAccess> requestAccess() async =>
      _access(await _channel.invokeMethod<String>('requestAuthorization'));

  @override
  Future<List<DeviceSong>> songs() async {
    final raw = await _channel.invokeListMethod<Object?>('songs') ?? [];
    return [
      for (final r in raw) ?DeviceSong.fromMap(r),
    ];
  }

  @override
  Future<int?> lastModified() =>
      _channel.invokeMethod<int>('lastModified');

  @override
  Future<String> export(String persistentId, String destPath) async =>
      await _channel.invokeMethod<String>('export',
          {'persistentID': persistentId, 'destPath': destPath}) ??
      destPath;

  @override
  Future<Uint8List?> artwork(String persistentId, {int maxSize = 512}) =>
      _channel.invokeMethod<Uint8List>(
          'artwork', {'persistentID': persistentId, 'maxSize': maxSize});
}
