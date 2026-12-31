import 'dart:convert';

import '../data/repo/tv_repository.dart';
import 'catalog.dart';

/// Reads titles from the catalog and keeps those on your list up to date.
class TvService {
  TvService({required this.tv, required this.catalog, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final TvRepository tv;
  final TvCatalog catalog;
  final DateTime Function() _now;

  /// How often a title on your list is read again: new episodes come to a
  /// series still running; the rest barely changes.
  static const everyRunning = Duration(days: 1);
  static const everyOther = Duration(days: 30);

  /// Device pref: when each title was last read here, `{id: epoch ms}`.
  static const readKey = 'tv_read_at';

  Future<Map<String, int>>? _readAt;
  Future<void>? _refreshing;

  /// Opens a title found by a search: saved, then read in full. Without the
  /// catalog what is known shows, and it is read the next time.
  Future<void> open(TvFound found) async {
    if (await tv.title(found.id) == null) {
      await tv.keep(TvTitleInfo.fromFound(found));
    }
    await refresh(found.id);
  }

  /// Puts a title found by a search on your list.
  Future<void> add(TvFound found, {TvStatus status = TvStatus.toWatch}) async {
    if (await tv.title(found.id) == null) {
      await tv.keep(TvTitleInfo.fromFound(found));
    }
    await tv.setStatus(found.id, status);
    await refresh(found.id);
  }

  /// Reads the title [id] again if it is time. Returns whether the catalog
  /// answered (or had nothing to be asked). Never throws: what is saved
  /// stays.
  Future<bool> refresh(String id) async {
    final t = await tv.title(id);
    if (t == null || t.byHand) return true;
    final read = await (_readAt ??= _load());
    final last = read[id];
    final now = _now().millisecondsSinceEpoch;
    final running = t.tvKind == TvKind.series && !t.ended;
    final every = running ? everyRunning : everyOther;
    // A date ahead of now (the clock was wrong) doesn't hold it back.
    if (last != null && last <= now && now - last < every.inMilliseconds) {
      return true;
    }
    try {
      final info = await catalog.title(t.tvKind, id);
      if (info != null) await tv.keep(info);
    } on TvCatalogUnavailable {
      return false;
    }
    read[id] = now;
    await tv.repo.setPref(readKey, jsonEncode(read));
    return true;
  }

  /// Reads again the titles on your list whose time has come, one at a time.
  /// Stops at the first the catalog doesn't answer for. A second call joins
  /// the first.
  Future<void> refreshList() =>
      _refreshing ??= _refreshList().whenComplete(() => _refreshing = null);

  Future<void> _refreshList() async {
    for (final t in await tv.list()) {
      if (!await refresh(t.id)) return;
    }
  }

  Future<Map<String, int>> _load() async {
    try {
      final json = jsonDecode(await tv.repo.pref(readKey) ?? '{}')
          as Map<String, dynamic>;
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is int) key: value,
      };
    } on Object {
      return {};
    }
  }
}
