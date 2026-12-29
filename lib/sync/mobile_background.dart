import 'dart:io';

import 'package:flutter/services.dart';

import '../app/background_work.dart';

/// Keeps a sync alive for the few seconds iOS grants after the app leaves
/// the foreground (`UIApplication.beginBackgroundTask`, see
/// `ios/Runner/AppDelegate.swift`), or on Android until it ends ([work]).
/// A plain call on the PC.
abstract final class MobileBackground {
  /// Android's work in the background, set when the app starts.
  static BackgroundWork? work;

  static const _channel = MethodChannel('snyby/background');

  static Future<T> run<T>(Future<T> Function() body) async {
    final w = work;
    if (w != null) return w.run('Syncing', body);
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
