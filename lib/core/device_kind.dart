import 'dart:io';

import 'package:flutter/foundation.dart';

/// The kinds of device SnyBy runs on.
enum DeviceOs { windows, ios, android, other }

/// What this device is, by meaning rather than by OS (Android, 0.9).
///
/// - [isPhone]: a touch device that syncs with a PC (iPhone, Android phone,
///   the AYN Thor): hash-named store, its own downloads, touch controls.
/// - [isApple]: what only iOS has or needs (the Music library, the
///   background grace period, the `en0` interface).
abstract final class DeviceKind {
  static DeviceOs _os = _detect();

  static DeviceOs _detect() {
    if (Platform.isWindows) return DeviceOs.windows;
    if (Platform.isIOS) return DeviceOs.ios;
    if (Platform.isAndroid) return DeviceOs.android;
    return DeviceOs.other;
  }

  static DeviceOs get os => _os;

  /// Tests pretend to be another device; `null` goes back to this one.
  @visibleForTesting
  static set debugOs(DeviceOs? os) => _os = os ?? _detect();

  static bool get isPhone => _os == DeviceOs.ios || _os == DeviceOs.android;
  static bool get isApple => _os == DeviceOs.ios;
  static bool get isAndroid => _os == DeviceOs.android;
  static bool get isDesktop => _os == DeviceOs.windows;

  /// "iPhone", "device" (Android: phones and handhelds alike) or "PC".
  static String get noun => switch (_os) {
        DeviceOs.ios => 'iPhone',
        DeviceOs.android => 'device',
        _ => 'PC',
      };

  /// "this iPhone", "this device" or "this PC".
  static String get here => 'this $noun';

  /// The music on this device that is not SnyBy's, as its owner knows it.
  static String get ownMusic =>
      isAndroid ? 'the music on this device' : 'the Music library';

  /// When a phone downloads by itself: Android goes on in the background.
  static String get downloadsWhen =>
      isAndroid ? 'even when you leave SnyBy' : 'while SnyBy is open';

  /// "iOS", "Android" or "Windows".
  static String get system => switch (_os) {
        DeviceOs.ios => 'iOS',
        DeviceOs.android => 'Android',
        _ => 'Windows',
      };
}
