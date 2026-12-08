import 'dart:io';

import 'package:flutter/services.dart';

/// Keeps a sync alive for the few seconds iOS grants after the app leaves
/// the foreground (`UIApplication.beginBackgroundTask`, see
/// `ios/Runner/AppDelegate.swift`). A plain call on other platforms.
abstract final class IosBackground {
  static const _channel = MethodChannel('snyby/background');

  static Future<T> run<T>(Future<T> Function() body) async {
    if (!Platform.isIOS) return body();
    int? id;
    try {
      id = await _channel.invokeMethod<int>('begin');
    } on Object {
      id = null; // no grace period, but the sync itself still runs
    }
    try {
      return await body();
    } finally {
      if (id != null) {
        try {
          await _channel.invokeMethod<void>('end', id);
        } on Object {
          // already expired
        }
      }
    }
  }
}
