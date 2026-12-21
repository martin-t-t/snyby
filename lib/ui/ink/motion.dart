import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';

/// Settings › Appearance › "Animations" (per device, not synced). On by
/// default.
final animationsSettingProvider =
    NotifierProvider<AnimationsSetting, bool>(AnimationsSetting.new);

class AnimationsSetting extends Notifier<bool> {
  static const key = 'animations';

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

/// False while SnyBy is hidden, minimised or in the tray: nothing animates.
final appVisibleProvider = NotifierProvider<AppVisible, bool>(AppVisible.new);

class AppVisible extends Notifier<bool> {
  @override
  bool build() {
    final l = AppLifecycleListener(
        onStateChange: (s) => state = s == AppLifecycleState.resumed);
    ref.onDispose(l.dispose);
    return true;
  }
}

/// Whether the ink animations may run here: the system doesn't ask for
/// less motion, the Settings switch is on and SnyBy is showing. Pages that
/// aren't showing are already paused by [TickerMode].
bool motionAllowed(BuildContext context, WidgetRef ref) =>
    !MediaQuery.disableAnimationsOf(context) &&
    ref.watch(animationsSettingProvider) &&
    ref.watch(appVisibleProvider);

/// Whether music is playing (the drift only moves then).
bool musicPlaying(WidgetRef ref) =>
    ref.watch(playerStateProvider.select((s) => s.value?.playing ?? false));
