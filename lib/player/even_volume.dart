import 'package:flutter/foundation.dart';

import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import 'loudness.dart';

/// "Even volume": quiet and loud songs play at about the same level. On by
/// default; per device, in `device_prefs`, never synced.
class EvenVolume extends ValueNotifier<bool> {
  EvenVolume([super.on = true]);

  static const prefKey = 'even_volume';
  LibraryRepository? _repo;

  Future<void> load(LibraryRepository repo) async {
    _repo = repo;
    value = await repo.pref(prefKey) != '0';
  }

  Future<void> set(bool on) async {
    value = on;
    await _repo?.setPref(prefKey, on ? '1' : '0');
  }

  /// What to add to [t] when it plays, in dB.
  double gainOf(Track t) => value
      ? Loudness.parse(t.loudness, contentHash: t.contentHash)?.gainDb ?? 0
      : 0;
}
