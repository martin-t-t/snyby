import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers.dart';
import 'theme.dart';

/// SnyBy's parts (0.7.0), one per circle of the icon: Music in pink, Anime
/// in blue, TV & Series in orange (not built yet: shown, never chosen).
enum AppPart {
  music('Music', '/library', Inks.pink),
  anime('Anime', '/anime', Inks.blue),
  tv('TV & Series', '', Inks.orange);

  const AppPart(this.label, this.home, this.ink);

  final String label;

  /// The part's first section.
  final String home;
  final Color ink;

  /// Whether it can be chosen yet.
  bool get available => this != tv;
}

/// The part chosen on this device before this start (device pref
/// [CurrentPart.key], not synced), read before the app starts. Null on a
/// first start: the picker shows. Tests get Music unless they override it.
final initialPartProvider = Provider<AppPart?>((ref) => AppPart.music);

/// Reads the part saved on this device, before the app starts.
Future<AppPart?> loadPart(Future<String?> Function(String key) pref) async =>
    AppPart.values.asNameMap()[await pref(CurrentPart.key)];

/// The part shown, or null until one is chosen.
final partProvider =
    NotifierProvider<CurrentPart, AppPart?>(CurrentPart.new);

class CurrentPart extends Notifier<AppPart?> {
  static const key = 'part';

  @override
  AppPart? build() => ref.watch(initialPartProvider);

  /// Shows [part] and remembers it on this device. TV can't be chosen yet.
  void choose(AppPart part) {
    if (!part.available || part == state) return;
    state = part;
    unawaited(ref.read(repoProvider).setPref(key, part.name));
  }
}
