import 'dart:async';

import 'package:logging/logging.dart';

import '../data/db/database.dart';
import '../player/play_queue.dart';
import '../player/player_service.dart';
import 'remote_state.dart';

final _log = Logger('second_screen');

/// The episode player, while it is open: what the second screen shows
/// and does instead of the music.
abstract interface class EpisodeRemote {
  RemoteState get remoteState;

  /// Fires when [remoteState] changed.
  Stream<void> get remoteChanges;

  Future<void> remoteCommand(RemoteCommand c);
}

/// Keeps the second screen in step with the app (0.9, the AYN Thor's
/// bottom screen): it sends a [RemoteState] on each change, at most every
/// [minGap] (positions move all the time), and runs the [RemoteCommand]s
/// the second screen sends back.
class SecondScreenBridge {
  SecondScreenBridge({
    required this.player,
    required this.send,
    this.coverPath,
    this.titles,
    this.onActive,
    this.minGap = const Duration(milliseconds: 250),
    this.keepPaused = const Duration(minutes: 2),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final PlayerService player;

  /// Sends an encoded [RemoteState] to the second screen.
  final Future<void> Function(String state) send;

  /// A cover file for a track, or null (cached by content hash here).
  final Future<String?> Function(Track t)? coverPath;

  /// Titles for queued songs the player has not loaded yet.
  final Future<Map<String, String>> Function(List<String> ids)? titles;
  final Duration minGap;

  /// The second screen is wanted (true) or not (false): only while
  /// something plays, an episode is open, or for [keepPaused] after a
  /// pause. The rest of the time the bottom screen stays the user's (the
  /// AYN launcher, another app).
  final void Function(bool active)? onActive;
  final Duration keepPaused;
  final DateTime Function() _now;

  static const upNextCount = 5;

  /// The bridge running in this app, for the episode player to find.
  static SecondScreenBridge? current;

  final _subs = <StreamSubscription<Object?>>[];
  StreamSubscription<void>? _episodeSub;
  EpisodeRemote? _episode;
  final _covers = <String, String?>{};
  final _titles = <String, String>{};
  final _asked = <String>{};
  Timer? _timer;
  DateTime? _lastSent;
  String? _lastState;
  bool _closed = false;
  bool? _active;
  DateTime? _pausedAt;
  Timer? _idleTimer;

  void start() {
    current = this;
    _subs.add(player.states.listen((_) => changed()));
    player.volume.addListener(changed);
    changed();
  }

  /// The episode player opened ([remote]) or closed (null).
  set episode(EpisodeRemote? remote) {
    unawaited(_episodeSub?.cancel());
    _episodeSub = null;
    _episode = remote;
    if (remote != null) _episodeSub = remote.remoteChanges.listen((_) => changed());
    changed();
  }

  EpisodeRemote? get episode => _episode;

  /// Something changed: send the new state now, or once [minGap] passed.
  void changed() {
    if (_closed || _timer != null) return;
    final last = _lastSent;
    final wait = last == null
        ? Duration.zero
        : minGap - DateTime.now().difference(last);
    if (wait <= Duration.zero) {
      unawaited(_publish());
    } else {
      _timer = Timer(wait, () {
        _timer = null;
        unawaited(_publish());
      });
    }
  }

  /// The second screen (re)started: it gets the state at once.
  Future<void> resend() async {
    _lastState = null;
    await _publish();
  }

  Future<void> _publish() async {
    if (_closed) return;
    _lastSent = DateTime.now();
    final s = state;
    final active = _isActive(s);
    if (active != _active) {
      _active = active;
      onActive?.call(active);
    }
    final encoded = s.encode();
    if (encoded == _lastState) return;
    _lastState = encoded;
    try {
      await send(encoded);
    } on Object catch (e) {
      _log.fine('second screen did not take the state: $e');
    }
  }

  /// Whether the second screen is wanted with [s] on it.
  bool _isActive(RemoteState s) {
    if (s.mode == RemoteMode.idle) {
      _pausedAt = null;
      return false;
    }
    if (s.mode == RemoteMode.episode || s.playing) {
      _pausedAt = null;
      _idleTimer?.cancel();
      _idleTimer = null;
      return true;
    }
    final now = _now();
    final since = _pausedAt ??= now;
    final left = keepPaused - now.difference(since);
    if (left <= Duration.zero) return false;
    _idleTimer ??= Timer(left, () {
      _idleTimer = null;
      changed();
    });
    return true;
  }

  /// What the second screen shows now.
  RemoteState get state {
    final episode = _episode;
    if (episode != null) return episode.remoteState;
    final p = player.state;
    final t = p.nowPlaying;
    if (t == null) return const RemoteState();
    final q = p.queue;
    final next = <String>[];
    final missing = <String>[];
    for (var i = q.index + 1;
        i < q.order.length && next.length < upNextCount;
        i++) {
      final id = q.order[i];
      final title = player.queuedTrack(id)?.title ?? _titles[id];
      if (title != null) {
        next.add(title);
      } else {
        missing.add(id);
      }
    }
    if (missing.isNotEmpty) _lookUpTitles(missing);
    final hash = t.contentHash;
    if (!_covers.containsKey(hash)) _lookUpCover(t);
    return RemoteState(
      mode: RemoteMode.music,
      title: t.title,
      subtitle: [t.artist, t.album].where((s) => s.isNotEmpty).join(' · '),
      coverPath: _covers[hash],
      position: p.position,
      duration: p.duration,
      playing: p.playing,
      volume: player.muted.value ? 0 : player.volume.value,
      upNext: next,
      shuffle: p.shuffle,
      repeat: p.repeat.name,
    );
  }

  void _lookUpTitles(List<String> ids) {
    final lookUp = titles;
    final fresh = ids.where(_asked.add).toList();
    if (lookUp == null || fresh.isEmpty) return;
    unawaited(lookUp(fresh).then((found) {
      _titles.addAll(found);
      changed();
    }, onError: (Object _) {}));
  }

  void _lookUpCover(Track t) {
    final lookUp = coverPath;
    _covers[t.contentHash] = null;
    if (lookUp == null) return;
    unawaited(lookUp(t).then((path) {
      if (path == null) return;
      _covers[t.contentHash] = path;
      changed();
    }, onError: (Object _) {}));
  }

  /// Runs a command the second screen sent.
  Future<void> handle(String message) async {
    final c = RemoteCommand.decode(message);
    if (c == null) return;
    final episode = _episode;
    if (episode != null) return episode.remoteCommand(c);
    switch (c.action) {
      case RemoteAction.playPause:
        await player.togglePlay();
      case RemoteAction.previous:
        await player.previous();
      case RemoteAction.next:
        await player.next();
      case RemoteAction.seek:
        final ms = c.value;
        if (ms != null) await player.seek(Duration(milliseconds: ms.toInt()));
      case RemoteAction.seekBy:
        final s = c.value;
        if (s == null) return;
        final p = player.state;
        var to = p.position + Duration(milliseconds: (s * 1000).round());
        if (to < Duration.zero) to = Duration.zero;
        if (p.duration > Duration.zero && to > p.duration) to = p.duration;
        await player.seek(to);
      case RemoteAction.jump:
        final i = c.value;
        if (i == null) return;
        final target = player.state.queue.index + 1 + i.toInt();
        if (target < player.state.queue.order.length) {
          await player.jumpTo(target);
        }
      case RemoteAction.volume:
        final v = c.value;
        if (v != null) await player.setVolume(v.toDouble());
      case RemoteAction.shuffle:
        await player.setShuffle(!player.state.shuffle);
      case RemoteAction.repeat:
        await player.setRepeat(switch (player.state.repeat) {
          RepeatMode.off => RepeatMode.all,
          RepeatMode.all => RepeatMode.one,
          RepeatMode.one => RepeatMode.off,
        });
      case RemoteAction.audio:
      case RemoteAction.subtitle:
      case RemoteAction.nextEpisode:
        return; // episodes only
    }
  }

  Future<void> dispose() async {
    _closed = true;
    _timer?.cancel();
    _idleTimer?.cancel();
    player.volume.removeListener(changed);
    await _episodeSub?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    if (identical(current, this)) current = null;
  }
}
