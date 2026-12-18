import 'package:flutter/services.dart';

import 'updates.dart';

/// Android's package installer, through `MainActivity.kt` (0.9).
abstract final class AndroidInstaller {
  static const _channel = MethodChannel('snyby/install');

  /// Opens Android's "Install this update?" for the APK at [path]. The
  /// first time, Android must let SnyBy install apps: its setting opens
  /// instead, and this asks to try again.
  static Future<void> install(String path) async {
    final String? answer;
    try {
      answer = await _channel.invokeMethod<String>('install', path);
    } on PlatformException catch (e) {
      throw UpdateException('The installer could not start (${e.message})');
    }
    if (answer == 'needs_permission') {
      throw const UpdateException(
          'Allow SnyBy to install apps in the setting Android opened, then '
          'tap Install again.');
    }
  }
}
