import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/device_kind.dart';
import '../library/cover_cache.dart';
import '../providers.dart';
import '../ui/widgets/cover_art.dart' show coverCacheProvider;
import 'bridge.dart';

final _log = Logger('second_screen');

/// The Android side (`SecondScreen.kt`): finds a second display (the AYN
/// Thor's bottom screen), shows the second Flutter engine on it, and
/// relays messages between the two engines.
abstract final class SecondScreenChannel {
  static const _channel = MethodChannel('snyby/second_screen');

  /// A command from the second screen.
  static Future<void> Function(String command)? onCommand;

  /// The second screen started and waits for a state.
  static Future<void> Function()? onReady;

  /// A display was added or removed.
  static void Function()? onDisplaysChanged;

  static bool _listening = false;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'command':
          final c = call.arguments;
          if (c is String) await onCommand?.call(c);
        case 'ready':
          await onReady?.call();
        case 'displays':
          onDisplaysChanged?.call();
      }
      return null;
    });
  }

  static Future<T?> _call<T>(String method, [Object? args]) async {
    if (!DeviceKind.isAndroid) return null;
    _listen();
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      _log.warning('$method failed: ${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// There is a second display to show the player on.
  static Future<bool> available() async => await _call<bool>('available') ?? false;

  /// "AYN Thor", or the maker and model of this Android device.
  static Future<String?> deviceModel() => _call<String>('model');

  static Future<bool> show() async => await _call<bool>('show') ?? false;

  static Future<void> hide() => _call<void>('hide');

  static Future<void> send(String state) => _call<void>('send', state);
}

/// Settings › Playback › Second screen: on by default where there is one.
final secondScreenSettingProvider =
    NotifierProvider<SecondScreenSetting, bool>(SecondScreenSetting.new);

class SecondScreenSetting extends Notifier<bool> {
  static const key = 'second_screen';

  @override
  bool build() {
    unawaited(_load());
    return true;
  }

  Future<void> _load() async {
    final v = await ref.read(repoProvider).pref(key);
    if (v == '0') state = false;
  }

  Future<void> set(bool on) async {
    state = on;
    await ref.read(repoProvider).setPref(key, on ? '1' : '0');
  }
}

/// Whether this device has a second display (Android only).
final secondScreenAvailableProvider = FutureProvider<bool>((ref) {
  if (!DeviceKind.isAndroid) return false;
  SecondScreenChannel.onDisplaysChanged = ref.invalidateSelf;
  ref.onDispose(() => SecondScreenChannel.onDisplaysChanged = null);
  return SecondScreenChannel.available();
});

/// Runs the second screen while the setting is on and a second display is
/// there. Watched by the shell, like the lock-screen covers.
final secondScreenProvider = Provider<void>((ref) {
  if (!DeviceKind.isAndroid) return;
  if (!ref.watch(secondScreenSettingProvider)) {
    unawaited(SecondScreenChannel.hide());
    return;
  }
  // The value only: a display change re-asks, and the controls must not
  // blink while it does.
  if (ref.watch(secondScreenAvailableProvider.select((a) => a.value)) !=
      true) {
    return;
  }
  final player = ref.watch(playerProvider);
  final repo = ref.watch(repoProvider);
  final cache = ref.watch(coverCacheProvider);
  final covers = Directory(p.join(Directory.systemTemp.path, 'second_screen'));
  final bridge = SecondScreenBridge(
    player: player,
    send: SecondScreenChannel.send,
    coverPath: (t) async {
      final full = await cache.full(t.contentHash);
      if (full != null) {
        await covers.create(recursive: true);
        final f = File(p.join(covers.path, '${t.contentHash}.img'));
        if (!await f.exists()) await f.writeAsBytes(full);
        return f.path;
      }
      final thumb = await cache.thumb(t.contentHash,
          albumKey: CoverCache.albumKey(t.album, t.albumArtist, t.artist));
      return thumb?.path;
    },
    // On the bottom screen only while something plays (review, 0.9).
    onActive: (on) =>
        unawaited(on ? SecondScreenChannel.show() : SecondScreenChannel.hide()),
    titles: (ids) async => {
      for (final e in (await repo.tracksByIds(ids)).entries)
        e.key: e.value.title,
    },
  );
  SecondScreenChannel.onCommand = bridge.handle;
  SecondScreenChannel.onReady = bridge.resend;
  bridge.start();
  ref.onDispose(() {
    SecondScreenChannel.onCommand = null;
    SecondScreenChannel.onReady = null;
    unawaited(bridge.dispose());
    unawaited(SecondScreenChannel.hide());
  });
});
