import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:logging/logging.dart';

import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import 'audio_engine.dart';
import 'play_queue.dart';
import 'stats_recorder.dart';

final _log = Logger('player');

/// Resolves a track's content hash to a playable absolute path (or null).
typedef PathResolver = Future<String?> Function(String contentHash);

/// Resolves many content hashes at once to playable absolute paths. Only
/// the hashes in `verify` must have their file checked on disk; hashes with
/// no usable copy are left out.
typedef BatchPathResolver = Future<Map<String, String>> Function(
    Iterable<String> contentHashes,
    {Set<String> verify});

class PlayerState {
  const PlayerState({
    this.queue = PlayQueue.empty,
    this.nowPlaying,
    this.playing = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
  });

  final PlayQueue queue;
  final Track? nowPlaying;
  final bool playing;
  final Duration position;
  final Duration duration;

  RepeatMode get repeat => queue.repeat;
  bool get shuffle => queue.isShuffled;

  PlayerState copyWith({
    PlayQueue? queue,
    Track? nowPlaying,
    bool clearNowPlaying = false,
    bool? playing,
    Duration? position,
    Duration? duration,
  }) =>
      PlayerState(
        queue: queue ?? this.queue,
        nowPlaying: clearNowPlaying ? null : (nowPlaying ?? this.nowPlaying),
        playing: playing ?? this.playing,
        position: position ?? this.position,
        duration: duration ?? this.duration,
      );
}

/// Glues queue + engine + stats. The engine playlist always mirrors
/// `queue.order` (same indexes), so gapless advance inside the engine maps
/// directly onto the queue.
class PlayerService {
  PlayerService({
    required this.repo,
    required this.engine,
    required this.resolvePath,
    this.resolvePaths,
    StatsRecorder? stats,
  }) : stats = stats ?? StatsRecorder(repo) {
    _subs = [
      engine.indexChanged.listen(_onIndex),
      engine.playing.listen(_onPlaying),
      engine.position.listen(_onPosition),
      engine.duration.listen(_onDuration),
      engine.completed.listen((_) => _onCompleted()),
    ];
  }

  final LibraryRepository repo;
  final AudioEngine engine;
  final PathResolver resolvePath;

  /// Many paths in one go ("Play all", a big append); without it, each
  /// path is read with [resolvePath].
  final BatchPathResolver? resolvePaths;
  final StatsRecorder stats;
  late final List<StreamSubscription<Object?>> _subs;

  static const _prefKey = 'player_queue';

  /// The queue (and its position) is saved this often while playing, so a
  /// crash or a killed app loses little.
  static const saveEvery = Duration(seconds: 10);

  /// How many songs from the start of a new queue have their file looked
  /// for on disk before it plays; the others are looked up again when
  /// their turn comes (a file gone is skipped then).
  static const verifyAhead = 5;
  static const volumeKey = 'player_volume';

  /// The music's volume, 0 to 1, and whether it is muted (the level is
  /// kept). Saved for the next start.
  final volume = ValueNotifier<double>(1);
  final muted = ValueNotifier<bool>(false);

  final _state = StreamController<PlayerState>.broadcast();
  final _missing = StreamController<List<String>>.broadcast();
  PlayerState _current = const PlayerState();

  /// Path and track of each id in the queue (only those). A path is read
  /// again before the engine gets it (a load, an edit, a skip, the next
  /// song coming up): files move while they wait in the queue (renamed
  /// after their tags, a new library folder) or go away.
  final Map<String, String> _paths = {};
  final Map<String, Track> _tracks = {};

  PlayerState get state => _current;

  /// A track in the queue (loaded when it was queued).
  Track? queuedTrack(String id) => _tracks[id];
  Stream<PlayerState> get states => _state.stream;

  /// Track ids that could not be played (no usable local file).
  Stream<List<String>> get missing => _missing.stream;

  void _emit(PlayerState s) {
    _current = s;
    if (!_state.isClosed) _state.add(s);
  }

  // ------------------------------------------------------------- commands

  /// Plays [trackIds] from [start]. [shuffle]: true shuffles them and starts
  /// on a random one (unless [start] is given), false plays them in order,
  /// null keeps the shuffle switch as it is (a tapped row while shuffling).
  Future<void> playTracks(List<String> trackIds,
          {int? start,
          bool autoplay = true,
          Duration from = Duration.zero,
          bool? shuffle,
          Random? random}) =>
      _playTracks(trackIds,
          start: start,
          autoplay: autoplay,
          from: from,
          shuffle: shuffle,
          random: random);

  /// [playTracks]; [original] restores a saved shuffled queue as it was
  /// (its unshuffled order), with [shuffle] false.
  Future<void> _playTracks(List<String> trackIds,
      {int? start,
      bool autoplay = true,
      Duration from = Duration.zero,
      bool? shuffle,
      Random? random,
      List<String>? original}) async {
    final shuffled = shuffle ?? _current.shuffle;
    start ??= shuffle == true && trackIds.isNotEmpty
        ? (random ?? Random()).nextInt(trackIds.length)
        : 0;
    final ok = await _prepareAll(trackIds, verifyFrom: start);
    final playable = <String>[];
    final missing = <String>[];
    // Index of the start track among playable ones; if the start track is
    // missing, the next playable track takes its place.
    var startIndex = 0;
    for (var i = 0; i < trackIds.length; i++) {
      if (i == start) startIndex = playable.length;
      final id = trackIds[i];
      if (ok.contains(id)) {
        playable.add(id);
      } else {
        missing.add(id);
      }
    }
    if (missing.isNotEmpty) _missing.add(missing);
    if (playable.isEmpty) return;
    startIndex = startIndex.clamp(0, playable.length - 1);
    final q = PlayQueue.from(playable,
        startIndex: startIndex,
        repeat: _current.queue.repeat,
        original: original);
    await _load(shuffled ? q.shuffle(random?.nextInt(1 << 30)) : q,
        from: from, autoplay: autoplay);
  }

  /// [_prepare] for many ids at once: the tracks in one go, the paths too
  /// when [resolvePaths] is there (only the [verifyAhead] songs from
  /// [verifyFrom] on have their file checked on disk). Returns the ids
  /// that can be queued.
  Future<Set<String>> _prepareAll(List<String> ids,
      {int verifyFrom = 0}) async {
    final batch = resolvePaths;
    if (batch == null || ids.length <= 1) {
      return {
        for (final id in ids)
          if (await _prepare(id)) id,
      };
    }
    final tracks = await repo.tracksByIds(ids);
    String? hashOf(String id) {
      final t = tracks[id];
      return t == null || t.deleted ? null : t.contentHash;
    }

    final verify = <String>{
      for (var i = verifyFrom < 0 ? 0 : verifyFrom;
          i < ids.length && i < verifyFrom + verifyAhead;
          i++)
        if (hashOf(ids[i]) case final h?) h,
    };
    final paths = await batch({
      for (final id in ids)
        if (hashOf(id) case final h?) h,
    }, verify: verify);
    final ok = <String>{};
    for (final id in ids) {
      final hash = hashOf(id);
      final path = hash == null ? null : paths[hash];
      if (path == null) continue;
      _paths[id] = path;
      _tracks[id] = tracks[id]!;
      ok.add(id);
    }
    return ok;
  }

  /// Reads [trackId]'s track and file path now. False: no live track or
  /// no usable file (what was known of it stays).
  Future<bool> _prepare(String trackId) async {
    final t = await repo.trackById(trackId);
    if (t == null || t.deleted) return false;
    final path = await resolvePath(t.contentHash);
    if (path == null) return false;
    _paths[trackId] = path;
    _tracks[trackId] = t;
    return true;
  }

  /// Reads the paths of the entries of [q] at [indexes] again. True when
  /// one of them changed. A file gone keeps its old path: the engine skips
  /// a file it cannot open.
  Future<bool> _freshen(PlayQueue q, Iterable<int?> indexes) async {
    var changed = false;
    for (final i in {...indexes}) {
      if (i == null || i < 0 || i >= q.order.length) continue;
      final id = q.order[i];
      final was = _paths[id];
      if (await _prepare(id) && _paths[id] != was) changed = true;
    }
    return changed;
  }

  /// The entry played after [i] in [q], if any.
  static int? _after(PlayQueue q, int i) {
    if (i + 1 < q.order.length) return i + 1;
    if (q.repeat == RepeatMode.all && q.order.isNotEmpty) return 0;
    return null;
  }

  /// The engine playlist for [q]. An id whose path was dropped meanwhile
  /// (another load ran) is read again.
  Future<List<String>> _pathsOf(PlayQueue q) async => [
        for (final id in q.order)
          _paths[id] ?? (await _prepare(id) ? _paths[id]! : ''),
      ];

  /// Keeps only the queue's tracks in the caches.
  void _prune(PlayQueue q) {
    final keep = q.order.toSet();
    _paths.removeWhere((id, _) => !keep.contains(id));
    _tracks.removeWhere((id, _) => !keep.contains(id));
  }

  Future<void> _load(PlayQueue q,
      {Duration from = Duration.zero, bool autoplay = true}) async {
    final cur = q.current;
    _prune(q);
    _emit(_current.copyWith(
        queue: q,
        nowPlaying: cur == null ? null : _tracks[cur],
        clearNowPlaying: cur == null,
        position: from,
        duration: _durationOf(cur)));
    if (cur == null) {
      // The queue was emptied: nothing may keep playing without controls.
      await stats.stop();
      await engine.stop();
      _emit(_current.copyWith(playing: false));
      await _persist();
      return;
    }
    _startStats(cur, from);
    await engine.setRepeat(q.repeat);
    await engine.setAlbumKeys([for (final id in q.order) albumKey(_tracks[id])]);
    await engine.setPlaylist(await _pathsOf(q),
        startIndex: q.index, start: from, autoplay: autoplay);
    await _persist();
  }

  /// Same key, same album: crossfade keeps those transitions gapless.
  static String? albumKey(Track? t) {
    if (t == null || t.album.trim().isEmpty) return null;
    final who = t.albumArtist.isNotEmpty ? t.albumArtist : t.artist;
    return '${who.toLowerCase()}|${t.album.toLowerCase()}';
  }

  /// The library's length for [id], shown until the engine reports its own.
  Duration _durationOf(String? id) =>
      Duration(milliseconds: id == null ? 0 : _tracks[id]?.durationMs ?? 0);

  void _startStats(String id, Duration from) => stats.startTrack(
      id, Duration(milliseconds: _tracks[id]?.durationMs ?? 0),
      from: from);

  Future<void> play() => engine.play();
  Future<void> pause() => engine.pause();
  Future<void> togglePlay() => _current.playing ? pause() : play();
  Future<void> seek(Duration d) => engine.seek(d);

  Future<void> next() async {
    final q = _current.queue.next();
    if (q.index != _current.queue.index) await _jump(q.index);
  }

  /// Jumps to entry [index], its file looked up again first.
  Future<void> _jump(int index) async {
    final q = _current.queue;
    if (await _freshen(q, [index, _after(q, index)]) &&
        identical(_current.queue, q)) {
      await engine.updatePlaylist(await _pathsOf(q), q.index);
    }
    await engine.jump(index);
  }

  /// Restarts the track if more than 3 s in, otherwise goes to the previous one.
  Future<void> previous() async {
    if (_current.position > const Duration(seconds: 3)) return _restart();
    final q = _current.queue.previous();
    if (q.index != _current.queue.index) {
      await _jump(q.index);
    } else {
      await _restart();
    }
  }

  /// Back to the start of the song: a new play for the stats.
  Future<void> _restart() async {
    final id = _current.queue.current;
    _emit(_current.copyWith(position: Duration.zero));
    if (id != null) _replay(id);
    await engine.seek(Duration.zero);
  }

  Future<void> jumpTo(int index) => _jump(index);

  Future<void> setRepeat(RepeatMode mode) async {
    _emit(_current.copyWith(queue: _current.queue.withRepeat(mode)));
    await engine.setRepeat(mode);
    await _persist();
  }

  Future<void> setShuffle(bool on) async {
    final q = on ? _current.queue.shuffle() : _current.queue.unshuffle();
    await _reload(q);
  }

  Future<void> playNext(List<String> ids) => _edit(ids, (q, ok) => q.playNext(ok));
  Future<void> append(List<String> ids) => _edit(ids, (q, ok) => q.append(ok));
  Future<void> removeAt(int i) => _reload(_current.queue.removeAt(i));
  Future<void> move(int from, int to) => _reload(_current.queue.move(from, to));
  Future<void> shuffleUpcoming() => _reload(_current.queue.shuffleUpcoming());

  Future<void> _edit(
      List<String> ids, PlayQueue Function(PlayQueue, List<String>) op) async {
    final ready = await _prepareAll(ids);
    final ok = [
      for (final id in ids)
        if (ready.contains(id)) id,
    ];
    if (ok.isEmpty) return;
    if (_current.queue.isEmpty) return playTracks(ok);
    await _reload(op(_current.queue, ok));
  }

  /// Rebuilds the engine playlist keeping the current track and position.
  Future<void> _reload(PlayQueue q) async {
    final sameTrack = q.current == _current.queue.current;
    if (sameTrack && q.current != null && _current.playing) {
      // The song goes on as it is (no reload, no fade into itself, the
      // same play for the stats): only the playlist around it changes.
      // The song coming next is looked up again.
      await _freshen(q, [_after(q, q.index)]);
      _emit(_current.copyWith(queue: q));
      _prune(q);
      await engine.setAlbumKeys(
          [for (final id in q.order) albumKey(_tracks[id])]);
      await engine.updatePlaylist(await _pathsOf(q), q.index);
      await _persist();
      return;
    }
    await _freshen(q, [q.index, if (q.index >= 0) _after(q, q.index)]);
    await _load(q,
        from: sameTrack ? _current.position : Duration.zero,
        autoplay: _current.playing);
  }

  /// Sets the volume (0 to 1); a level above 0 unmutes. [save] keeps it
  /// for the next start (at the end of a drag, not at each step).
  Future<void> setVolume(double v, {bool save = true}) async {
    volume.value = v.clamp(0.0, 1.0);
    if (volume.value > 0) muted.value = false;
    await engine.setVolume(muted.value ? 0 : volume.value);
    if (save) await saveVolume();
  }

  Future<void> toggleMute() async {
    muted.value = !muted.value;
    // Unmuting a volume dragged to 0 brings back something to hear.
    if (!muted.value && volume.value == 0) volume.value = 0.5;
    await engine.setVolume(muted.value ? 0 : volume.value);
    await saveVolume();
  }

  Future<void> saveVolume() => repo.setPref(volumeKey,
      jsonEncode({'level': volume.value, 'muted': muted.value}));

  Future<void> _restoreVolume() async {
    final raw = await repo.pref(volumeKey);
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      volume.value = ((m['level'] as num?) ?? 1).toDouble().clamp(0.0, 1.0);
      muted.value = m['muted'] == true;
      await engine.setVolume(muted.value ? 0 : volume.value);
    } catch (e) {
      _log.warning('could not restore the volume: $e');
    }
  }

  /// Restores the last session's volume, and its queue, paused.
  Future<void> restore() async {
    await _restoreVolume();
    final raw = await repo.pref(_prefKey);
    if (raw == null) return;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final ids = (m['ids'] as List<dynamic>).cast<String>();
      final index = m['index'] as int;
      final pos = Duration(milliseconds: m['positionMs'] as int);
      final repeat = RepeatMode.values.byName(m['repeat'] as String);
      // Saved since 0.8.2: a shuffled queue keeps its unshuffled order.
      final original = (m['original'] as List<dynamic>?)?.cast<String>();
      _emit(_current.copyWith(queue: _current.queue.withRepeat(repeat)));
      await _playTracks(ids,
          start: index,
          autoplay: false,
          from: pos,
          shuffle: false,
          original: original);
    } catch (e) {
      _log.warning('could not restore queue: $e');
    }
  }

  /// The position last saved with the queue.
  Duration _savedPosition = Duration.zero;

  Future<void> _persist() async {
    final q = _current.queue;
    _savedPosition = _current.position;
    await repo.setPref(
        _prefKey,
        jsonEncode({
          'ids': q.order,
          'index': q.index,
          'positionMs': _current.position.inMilliseconds,
          'repeat': q.repeat.name,
          if (q.original != null) 'original': q.original,
        }));
  }

  // --------------------------------------------------------- engine events

  void _onIndex(int i) {
    final q = _current.queue;
    if (i < 0 || i >= q.order.length || i == q.index) return;
    final nq = q.jumpTo(i);
    final id = nq.current!;
    _emit(_current.copyWith(
        queue: nq,
        nowPlaying: _tracks[id],
        position: Duration.zero,
        duration: _durationOf(id)));
    _startStats(id, Duration.zero);
    unawaited(_persist());
    unawaited(_freshenUpcoming(nq));
  }

  /// The engine went on by itself: the song after this one is looked up
  /// again, and the engine told if its file moved.
  Future<void> _freshenUpcoming(PlayQueue q) async {
    try {
      final next = _after(q, q.index);
      if (next == null || !await _freshen(q, [next])) return;
      if (!identical(_current.queue, q)) return;
      await engine.updatePlaylist(await _pathsOf(q), q.index);
    } on Object catch (e) {
      _log.warning('could not look up the next song: $e');
    }
  }

  void _onPlaying(bool playing) {
    _emit(_current.copyWith(playing: playing));
    unawaited(stats.onPlaying(playing));
    if (!playing) unawaited(_persist());
  }

  void _onPosition(Duration p) {
    final was = _current.position;
    _emit(_current.copyWith(position: p));
    final id = _current.queue.current;
    if (id != null && _looped(was, p)) _replay(id);
    unawaited(stats.onPosition(p));
    // Saved every [saveEvery] while playing, not only on pause or a new
    // song: a crash or a killed app comes back close to where it was.
    if (_current.playing &&
        id != null &&
        (p - _savedPosition).abs() >= saveEvery) {
      unawaited(_persist());
    }
  }

  /// A new play of the song already loaded: the engine will not report
  /// its length again, so the stats keep the one it gave.
  void _replay(String id) {
    _startStats(id, Duration.zero);
    if (_current.duration > Duration.zero) stats.setDuration(_current.duration);
  }

  /// Repeat one, repeat all on a one-song queue, a crossfade of a song into
  /// itself: the same track jumps from its last seconds back to the start,
  /// with no index change. That is a new play.
  bool _looped(Duration was, Duration now) {
    final d = _current.duration;
    return d > Duration.zero &&
        now < const Duration(seconds: 1) &&
        was - now > const Duration(seconds: 2) &&
        was >= d - const Duration(seconds: 15);
  }

  void _onDuration(Duration d) {
    _emit(_current.copyWith(duration: d));
    stats.setDuration(d);
  }

  Future<void> _onCompleted() async {
    await stats.onCompleted();
  }

  Future<void> dispose() async {
    await stats.stop();
    await _persist();
    for (final s in _subs) {
      await s.cancel();
    }
    await _state.close();
    await _missing.close();
    volume.dispose();
    muted.dispose();
    await engine.dispose();
  }
}
