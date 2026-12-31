import 'dart:async';

import '../data/repo/anime_repository.dart';
import 'anilist.dart';

/// Where the Anime list stands, for the header line ("updated 3 min ago",
/// "offline · updated 2 h ago") and the error card.
class AnimeStatus {
  const AnimeStatus(
      {this.refreshing = false,
      this.lastUpdated,
      this.offline = false,
      this.privateOrUnknown = false});

  final bool refreshing;

  /// The last successful refresh, on any start of SnyBy on this device.
  final DateTime? lastUpdated;

  /// The last try couldn't reach AniList: the saved list shows.
  final bool offline;

  /// The last try found no public list for the username.
  final bool privateOrUnknown;

  AnimeStatus copyWith(
          {bool? refreshing,
          DateTime? lastUpdated,
          bool? offline,
          bool? privateOrUnknown}) =>
      AnimeStatus(
          refreshing: refreshing ?? this.refreshing,
          lastUpdated: lastUpdated ?? this.lastUpdated,
          offline: offline ?? this.offline,
          privateOrUnknown: privateOrUnknown ?? this.privateOrUnknown);
}

/// Keeps the AniList list fresh (spec §4.1): at start, every 30 minutes
/// while the Anime part shows, and on demand. One request per refresh;
/// nothing is sent without a username.
class AnimeService {
  AnimeService({
    required this.anime,
    required this.client,
    DateTime Function()? now,
    Timer Function(Duration every, void Function() tick)? periodic,
    this.every = const Duration(minutes: 30),
  })  : _now = now ?? DateTime.now,
        _periodic = periodic ??
            ((d, f) => Timer.periodic(d, (_) => f()));

  final AnimeRepository anime;
  final AniListClient client;
  final Duration every;
  final DateTime Function() _now;
  final Timer Function(Duration, void Function()) _periodic;

  /// Device pref: the last successful refresh, epoch ms.
  static const updatedKey = 'anime_updated_at';

  final _status = StreamController<AnimeStatus>.broadcast();
  AnimeStatus _current = const AnimeStatus();
  Timer? _timer;
  Future<void>? _running;
  bool _loaded = false;

  AnimeStatus get status => _current;

  /// The status now, then each change.
  Stream<AnimeStatus> watchStatus() async* {
    await _loadUpdated();
    yield _current;
    yield* _status.stream;
  }

  void _set(AnimeStatus s) {
    _current = s;
    if (!_status.isClosed) _status.add(s);
  }

  Future<void> _loadUpdated() async {
    if (_loaded) return;
    _loaded = true;
    final ms = int.tryParse(await anime.repo.pref(updatedKey) ?? '');
    if (ms != null && _current.lastUpdated == null) {
      _set(_current.copyWith(
          lastUpdated: DateTime.fromMillisecondsSinceEpoch(ms)));
    }
  }

  /// Whether the Anime part is on screen: the timer only runs then. Coming
  /// back after [every] or more refreshes at once.
  void setVisible(bool visible) {
    if (!visible) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null) return;
    _timer = _periodic(every, () => unawaited(refresh()));
    unawaited(() async {
      await _loadUpdated();
      final last = _current.lastUpdated;
      if (last == null || _now().difference(last) >= every) await refresh();
    }());
  }

  /// Asks AniList for the list now (one at a time: a second call joins the
  /// first). Without a username, does nothing. Never throws: the outcome
  /// is in [status].
  Future<void> refresh() => _running ??= _refresh().whenComplete(() {
        _running = null;
      });

  Future<void> _refresh() async {
    await _loadUpdated();
    final user = await anime.userName();
    if (user == null) {
      _set(const AnimeStatus());
      return;
    }
    _set(_current.copyWith(refreshing: true));
    try {
      final list = await client.watching(user);
      await anime.saveWatching(list);
      final at = _now();
      await anime.repo.setPref(updatedKey, '${at.millisecondsSinceEpoch}');
      _set(AnimeStatus(lastUpdated: at));
    } on AniListPrivateOrUnknown {
      _set(_current.copyWith(
          refreshing: false, offline: false, privateOrUnknown: true));
    } on AniListUnavailable {
      _set(_current.copyWith(
          refreshing: false, offline: true, privateOrUnknown: false));
    }
  }

  /// When each show off the list was last read from AniList.
  final _read = <int, DateTime>{};

  /// Keeps a show found by a search, to open its page.
  Future<void> keep(AniListEntry found) async {
    _read[found.mediaId] = _now();
    await anime.keepFound(found);
  }

  /// Reads a show that is not on the list again, [every] at most: the
  /// list's refresh leaves it out, and its next episodes would never show.
  /// Never throws: the saved one stays.
  Future<void> refreshOffList(int mediaId) async {
    final last = _read[mediaId];
    if (last != null && _now().difference(last) < every) return;
    _read[mediaId] = _now();
    try {
      final s = await client.show(mediaId);
      if (s != null) await anime.keepFound(s);
    } on Object {
      _read.remove(mediaId);
    }
  }

  void dispose() {
    _timer?.cancel();
    unawaited(_status.close());
  }
}

/// "updated 3 min ago", "offline · updated 2 h ago", "not updated yet".
String animeStatusLine(AnimeStatus s, DateTime now) {
  if (s.refreshing) return 'updating…';
  final last = s.lastUpdated;
  final when = last == null
      ? 'not updated yet'
      : 'updated ${_ago(now.difference(last))}';
  return s.offline ? 'offline · $when' : when;
}

String _ago(Duration d) {
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
}
