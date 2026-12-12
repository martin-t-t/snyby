import 'dart:io';

import 'package:flutter/services.dart';

/// The device's own media volume, when the app's volume is that one
/// (iPhone: the volume buttons and Control Center move the app's slider,
/// the app's slider moves the iPhone's volume).
abstract class SystemVolume {
  /// The volume now, 0 to 1.
  Future<double> read();

  /// Sets the volume, 0 to 1.
  Future<void> write(double level);

  /// Each change, whoever made it (the app included), 0 to 1. The volume
  /// now comes first.
  Stream<double> get changes;

  /// The iPhone's; null elsewhere (Windows keeps an app volume of its own).
  static SystemVolume? forPlatform() => Platform.isIOS ? IosSystemVolume() : null;
}

/// `snyby/volume` (ios/Runner/AppDelegate.swift, `SystemVolumeChannel`):
/// `AVAudioSession.outputVolume`, set through a hidden `MPVolumeView`.
class IosSystemVolume implements SystemVolume {
  static const _methods = MethodChannel('snyby/volume');
  static const _events = EventChannel('snyby/volume/changes');

  @override
  Future<double> read() async =>
      (await _methods.invokeMethod<double>('get')) ?? 1;

  @override
  Future<void> write(double level) async {
    await _methods.invokeMethod<void>('set', level.clamp(0.0, 1.0));
  }

  @override
  late final Stream<double> changes = _events
      .receiveBroadcastStream()
      .map((e) => (e as num).toDouble().clamp(0.0, 1.0));
}
