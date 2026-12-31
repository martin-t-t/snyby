import 'dart:async';
import 'dart:math' as math;

import 'package:logging/logging.dart';

import '../data/repo/library_repository.dart';
import 'audio_engine.dart';
import 'play_queue.dart';

final _log = Logger('crossfade');

/// One player of one file, two of which make a crossfade (M4 Task 8).
abstract class Voice {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<void> get completed;

  Future<void> open(String path,
      {Duration start = Duration.zero, bool play = false});
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration d);

  /// 0..1.
  Future<void> setVolume(double v);

  /// The file's own gain (dB, even volume), on top of the volume.
  Future<void> setGain(double db);
  Future<void> setAudioFilter(String? lavfi);
  Future<void> dispose();
}

/// Crossfade settings (D1): off by default, 1–12 s, "Keep albums gapless"
/// on. Per device, in `device_prefs`, never synced.
class CrossfadeSettings {
  CrossfadeSettings({this.seconds = 0, this.keepAlbumsGapless = true});

  static const secondsKey = 'crossfade_seconds';
  static const gaplessKey = 'crossfade_keep_albums_gapless';
  static const maxSeconds = 12;

  /// 0 is off.
  int seconds;
  bool keepAlbumsGapless;
  LibraryRepository? _repo;
  final _changes = StreamController<CrossfadeSettings>.broadcast();

  bool get on => seconds > 0;
  Duration get length => Duration(seconds: seconds);
  Stream<CrossfadeSettings> get changes => _changes.stream;

  Future<void> load(LibraryRepository repo) async {
    _repo = repo;
    seconds = (int.tryParse(await repo.pref(secondsKey) ?? '') ?? 0)
        .clamp(0, maxSeconds);
    keepAlbumsGapless = await repo.pref(gaplessKey) != '0';
    _changes.add(this);
  }

  Future<void> setSeconds(int s) async {
    seconds = s.clamp(0, maxSeconds);
    _changes.add(this);
    await _repo?.setPref(secondsKey, '$seconds');
  }

  Future<void> setKeepAlbumsGapless(bool on) async {
    keepAlbumsGapless = on;
    _changes.add(this);
    await _repo?.setPref(gaplessKey, on ? '1' : '0');
  }
}

class _Fade {
  _Fade(this.from, this.to, this.length);
  final Voice from;
  final Voice to;
  final Duration length;
  Duration elapsed = Duration.zero;

  /// The incoming file is open: the fade's clock runs from here, so a slow
  /// load does not eat the fade.
  bool started = false;
}

/// The next file, opened paused on the free voice before a transition
/// without a fade, so that it starts at once when the current one ends.
class _Preload {
  _Preload(this.index, this.path, this.voice);
  final int index;
  final String path;
  final Voice voice;
  /// False: the file would not open.
  late final Future<bool> ready;
  Duration duration = Duration.zero;
}

/// Plays a playlist on two [Voice]s, fading from one track into the next
/// (D1): equal-power ramps, [CrossfadeSettings.length] before the end
/// (half a short track at most), none between consecutive tracks of an
/// album when "Keep albums gapless" is on, none with repeat-one, and a
/// short [skipFade] when the user skips or picks a song.
class CrossfadeEngine implements AudioEngine {
  CrossfadeEngine(this._a, this._b,
      {required this.settings,
      DateTime Function()? now,
      Timer Function(Duration, void Function(Timer))? periodic})
      : _now = now ?? DateTime.now,
        _periodic = periodic ?? Timer.periodic,
        _cur = _a {
    for (final v in [_a, _b]) {
      _subs.addAll([
        v.position.listen((p) {
          if (identical(v, _cur)) {
            _pos = p;
            _positionC.add(p);
          }
        }),
        v.duration.listen((d) {
          if (identical(v, _cur)) {
            _dur = d;
            _durationC.add(d);
          } else if (identical(v, _preload?.voice)) {
            _preload!.duration = d;
          }
        }),
        v.completed.listen((_) => unawaited(_onCompleted(v))),
      ]);
    }
  }

  final Voice _a;
  final Voice _b;
  final CrossfadeSettings settings;
  final DateTime Function() _now;
  final Timer Function(Duration, void Function(Timer)) _periodic;

  /// Runs only while playing.
  Timer? _timer;
  final _subs = <StreamSubscription<Object?>>[];

  static const skipFade = Duration(milliseconds: 300);
  static const tickEvery = Duration(milliseconds: 50);

  /// How long before the end the next file is opened when no fade comes.
  static const preloadBefore = Duration(seconds: 2);

  final _positionC = StreamController<Duration>.broadcast();
  final _durationC = StreamController<Duration>.broadcast();
  final _playingC = StreamController<bool>.broadcast();
  final _completedC = StreamController<void>.broadcast();
  final _indexC = StreamController<int>.broadcast();

  Voice _cur;
  List<String> _paths = const [];
  List<String?> _albums = const [];
  Map<String, double> _gains = const {};

  /// The file each voice holds.
  final _files = <Voice, String>{};
  int _index = -1;
  RepeatMode _repeat = RepeatMode.off;
  double _volume = 1;
  bool _playing = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  _Fade? _fade;
  _Preload? _preload;
  DateTime? _lastTick;

  /// Bumped by every change of track: an older one, still waiting for a
  /// file to open, gives up when it wakes (the latest request wins).
  int _gen = 0;

  /// The voice now heard as the current track (tests).
  Voice get current => _cur;
  int get index => _index;
  bool get fading => _fade != null;
  bool get ticking => _timer != null;

  @override
  Stream<Duration> get position => _positionC.stream;
  @override
  Stream<Duration> get duration => _durationC.stream;
  @override
  Stream<bool> get playing => _playingC.stream;
  @override
  Stream<void> get completed => _completedC.stream;
  @override
  Stream<int> get indexChanged => _indexC.stream;

  Voice _other(Voice v) => identical(v, _a) ? _b : _a;

  void _setPlaying(bool p) {
    if (p == _playing) return;
    _playing = p;
    _lastTick = p ? _now() : null;
    _timer?.cancel();
    _timer = p ? _periodic(tickEvery, (_) => tick()) : null;
    _playingC.add(p);
  }

  int? _nextIndex() => _after(_index);

  /// The entry played after [i], if any.
  int? _after(int i) {
    if (i + 1 < _paths.length) return i + 1;
    if (_repeat == RepeatMode.all && _paths.isNotEmpty) return 0;
    return null;
  }

  /// Opens [path] on [v]. False when it would not open (a file gone or
  /// unreadable): the caller skips it.
  Future<bool> _open(Voice v, String path,
      {Duration start = Duration.zero}) async {
    try {
      _files[v] = path;
      unawaited(v.setGain(_gains[path] ?? 0));
      await v.open(path, start: start);
      return true;
    } on Object catch (e) {
      _log.warning('cannot play $path: $e');
      return false;
    }
  }

  /// Opens entry [index] on [v] as the current track, without a fade. A
  /// file that will not open is skipped, as the gapless engine's playlist
  /// does: the next entries are tried, each at most once. False when none
  /// opens (the engine then stops, its playlist over) or a newer request
  /// took over (generation [g]).
  Future<bool> _openCurrent(Voice v, int index, int g,
      {Duration start = Duration.zero}) async {
    int? i = index;
    for (var tries = 0;
        i != null && i < _paths.length && tries < _paths.length;
        tries++) {
      _index = i;
      _pos = start;
      _dur = Duration.zero;
      _indexC.add(i);
      if (await _open(v, _paths[i], start: start)) return g == _gen;
      if (g != _gen) return false;
      i = _after(i);
      start = Duration.zero;
    }
    await _endUnplayable();
    return false;
  }

  /// Nothing left that will play: stops as at the end of the playlist.
  Future<void> _endUnplayable() async {
    await stop();
    _completedC.add(null);
  }

  /// How long the fade into [next] lasts at the end of the current track.
  Duration _endFadeFor(int next) {
    if (_repeat == RepeatMode.one || !settings.on) return Duration.zero;
    if (settings.keepAlbumsGapless &&
        next == _index + 1 &&
        next < _albums.length &&
        _index < _albums.length &&
        _albums[_index] != null &&
        _albums[_index] == _albums[next]) {
      return Duration.zero;
    }
    final half = _dur ~/ 2;
    return settings.length < half ? settings.length : half;
  }

  /// Advances fades and starts the end-of-track one. Runs every
  /// [tickEvery].
  void tick() {
    final now = _now();
    final last = _lastTick;
    _lastTick = now;
    if (!_playing || last == null) return;
    final delta = now.difference(last);
    final f = _fade;
    if (f != null) {
      if (!f.started) return;
      f.elapsed += delta;
      if (f.elapsed >= f.length) {
        unawaited(_finishFade());
      } else {
        unawaited(_applyFade(f));
      }
      return;
    }
    if (_dur <= Duration.zero || _index < 0) return;
    final next = _nextIndex();
    if (next == null) return;
    final len = _endFadeFor(next);
    final left = _dur - _pos;
    if (len > Duration.zero) {
      if (left <= len) unawaited(_startFade(next, len));
    } else if (_repeat != RepeatMode.one && left <= preloadBefore) {
      _preloadNext(next);
    }
  }

  /// No fade comes (gapless album, off, too short): the next file opens,
  /// paused, on the free voice, and starts the moment this one ends.
  void _preloadNext(int next) {
    final path = _paths[next];
    final p = _preload;
    if (p != null && p.index == next && p.path == path) return;
    final v = _other(_cur);
    final n = _preload = _Preload(next, path, v);
    n.ready = _open(v, path);
  }

  Future<void> _applyFade(_Fade f) async {
    final t = (f.elapsed.inMicroseconds / f.length.inMicroseconds).clamp(0.0, 1.0);
    // mpv cubes its volume: the cube root makes the two songs add up to an
    // even level, with no dip in the middle.
    double ramp(double x) => math.pow(math.max(x, 0), 1 / 3).toDouble();
    await f.from.setVolume(_volume * ramp(math.cos(t * math.pi / 2)));
    await f.to.setVolume(_volume * ramp(math.sin(t * math.pi / 2)));
  }

  /// The incoming track takes over at once: it is the current track for
  /// the player, the stats and the media session.
  Future<void> _startFade(int next, Duration length,
      {Duration start = Duration.zero}) async {
    final g = ++_gen;
    _preload = null;
    final path = _paths[next];
    final old = _fade;
    // An incoming song not heard yet (its file still opening) is dropped:
    // the fade starts from the song still heard.
    final from = old != null && !old.started ? old.from : _cur;
    final to = _other(from);
    final f = _fade = _Fade(from, to, length);
    _cur = to;
    _index = next;
    _pos = start;
    _dur = Duration.zero;
    _indexC.add(next);
    if (old != null && old.started) {
      // The previous fade ends at once.
      await old.from.stop();
      await from.setVolume(_volume);
    }
    if (g != _gen) return;
    await to.setVolume(0);
    if (g != _gen) return;
    // Opened paused: a pause during the load must hold. A file that will
    // not open is skipped: the fade goes to the next one that does.
    // (The old song may end meanwhile: its fade is over, the skip goes on.)
    var i = next;
    var file = path;
    var tries = 1;
    while (!await _open(to, file, start: start)) {
      if (g != _gen) return;
      final after = _after(i);
      if (after == null || after >= _paths.length || tries++ >= _paths.length) {
        // Nothing after it plays: the music stops here, not in silence.
        if (identical(_fade, f)) _fade = null;
        return _endUnplayable();
      }
      file = _paths[after];
      i = after;
      start = Duration.zero;
      _index = i;
      _pos = Duration.zero;
      _dur = Duration.zero;
      _indexC.add(i);
    }
    if (g != _gen) return;
    if (_playing) await to.play();
    if (!identical(_fade, f)) return;
    f.started = true;
    await _applyFade(f);
  }

  Future<void> _finishFade() async {
    final f = _fade;
    if (f == null) return;
    _fade = null;
    await f.from.stop();
    await f.to.setVolume(_volume);
  }

  Future<void> _onCompleted(Voice v) async {
    final f = _fade;
    if (f != null && identical(v, f.from)) return _finishFade();
    if (!identical(v, _cur) || _index < 0) return;
    if (_repeat == RepeatMode.one) {
      await v.seek(Duration.zero);
      await v.play();
      return;
    }
    final next = _nextIndex();
    if (next == null) {
      _setPlaying(false);
      _completedC.add(null);
      return;
    }
    // No fade (off, gapless album, too short): straight on.
    final g = ++_gen;
    final p = _preload;
    _preload = null;
    final path = _paths[next];
    _index = next;
    _pos = Duration.zero;
    _dur = Duration.zero;
    if (p != null && p.index == next && p.path == path) {
      // Opened ahead on the other voice: it starts now, no load gap.
      _cur = p.voice;
      _dur = p.duration;
      _indexC.add(next);
      if (_dur > Duration.zero) _durationC.add(_dur);
      final ok = await p.ready;
      if (g != _gen) return;
      if (!ok) {
        // It would not open: the ones after it are tried.
        final after = _after(next);
        if (after == null) return _endUnplayable();
        if (!await _openCurrent(p.voice, after, g)) return;
      }
      await p.voice.setVolume(_volume);
      if (_playing) await p.voice.play();
      return;
    }
    if (!await _openCurrent(v, next, g)) return;
    await v.setVolume(_volume);
    if (_playing) await v.play();
  }

  @override
  Future<void> setPlaylist(List<String> filePaths,
      {int startIndex = 0,
      Duration start = Duration.zero,
      bool autoplay = true}) async {
    final wasPlaying = _playing && _index >= 0;
    _paths = List.of(filePaths);
    if (startIndex < 0 || startIndex >= _paths.length) return;
    if (autoplay && wasPlaying) {
      // Picking a song while one plays: a short fade.
      await _startFade(startIndex, skipFade, start: start);
      return;
    }
    final g = ++_gen;
    _preload = null;
    await _finishFade();
    await _other(_cur).stop();
    if (g != _gen) return;
    await _cur.setVolume(_volume);
    if (!await _openCurrent(_cur, startIndex, g, start: start)) return;
    _setPlaying(autoplay);
    if (autoplay) await _cur.play();
  }

  /// The song goes on untouched (its voice, a fade in progress); only
  /// what comes next changes.
  @override
  Future<void> updatePlaylist(List<String> filePaths, int index) async {
    _paths = List.of(filePaths);
    _index = index;
  }

  /// Album of each playlist entry, for "Keep albums gapless".
  @override
  Future<void> setAlbumKeys(List<String?> keys) async => _albums = List.of(keys);

  @override
  Future<void> play() async {
    if (_index < 0) return;
    _setPlaying(true);
    await _cur.play();
    await _fade?.from.play();
  }

  @override
  Future<void> pause() async {
    _setPlaying(false);
    await _cur.pause();
    await _fade?.from.pause();
  }

  @override
  Future<void> stop() async {
    _gen++;
    _preload = null;
    await _finishFade();
    _index = -1;
    _setPlaying(false);
    await _a.stop();
    await _b.stop();
  }

  @override
  Future<void> seek(Duration d) async {
    await _finishFade();
    await _cur.seek(d);
  }

  /// Skip, previous and a pick in the queue: a short fade when playing.
  @override
  Future<void> jump(int index) async {
    if (index < 0 || index >= _paths.length) return;
    if (_playing) return _startFade(index, skipFade);
    final g = ++_gen;
    _preload = null;
    await _finishFade();
    if (g != _gen) return;
    await _openCurrent(_cur, index, g);
  }

  @override
  Future<void> setRepeat(RepeatMode mode) async => _repeat = mode;

  @override
  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    final f = _fade;
    if (f != null) return _applyFade(f);
    await _cur.setVolume(_volume);
  }

  @override
  Future<void> setGains(Map<String, double> gains) async {
    _gains = gains;
    for (final MapEntry(key: v, value: file) in _files.entries.toList()) {
      await v.setGain(gains[file] ?? 0);
    }
  }

  @override
  Future<void> setAudioFilter(String? lavfi) async {
    await _a.setAudioFilter(lavfi);
    await _b.setAudioFilter(lavfi);
  }

  @override
  Future<void> dispose() async {
    _timer?.cancel();
    _timer = null;
    for (final s in _subs) {
      await s.cancel();
    }
    await _a.dispose();
    await _b.dispose();
    for (final c in [_positionC, _durationC, _playingC, _completedC, _indexC]) {
      await c.close();
    }
  }
}

/// The gapless engine when crossfade is off, the crossfade engine when on
/// (D1). A change of setting takes effect at the next track, without
/// stopping the music.
class SwitchingEngine implements AudioEngine {
  SwitchingEngine(
      {required this.gapless, required this.crossfade, required this.settings})
      : _active = settings.on ? crossfade : gapless {
    for (final e in [gapless, crossfade]) {
      _subs.addAll([
        e.position.listen((p) => _from(e, () => _positionC.add(p))),
        e.duration.listen((d) => _from(e, () => _durationC.add(d))),
        e.playing.listen((p) => _from(e, () {
              _playing = p;
              _playingC.add(p);
            })),
        e.completed.listen((_) => _from(e, () => _completedC.add(null))),
        e.indexChanged.listen((i) => _from(e, () => _onIndex(e, i))),
      ]);
    }
  }

  final AudioEngine gapless;
  final AudioEngine crossfade;
  final CrossfadeSettings settings;
  AudioEngine _active;
  final _subs = <StreamSubscription<Object?>>[];

  final _positionC = StreamController<Duration>.broadcast();
  final _durationC = StreamController<Duration>.broadcast();
  final _playingC = StreamController<bool>.broadcast();
  final _completedC = StreamController<void>.broadcast();
  final _indexC = StreamController<int>.broadcast();

  List<String> _paths = const [];
  List<String?> _albums = const [];
  RepeatMode _repeat = RepeatMode.off;
  int? _lastIndex;
  bool _playing = false;

  AudioEngine get active => _active;
  AudioEngine get _wanted => settings.on ? crossfade : gapless;

  void _from(AudioEngine e, void Function() f) {
    if (identical(e, _active)) f();
  }

  void _onIndex(AudioEngine e, int i) {
    // A hand-over reports the same song again from the other engine.
    if (i != _lastIndex) _indexC.add(i);
    _lastIndex = i;
    final want = _wanted;
    if (identical(want, e)) return;
    // The setting changed: the new track starts on the other engine, once
    // this one is silent, playing or paused as it was. Its events are
    // ignored from now on, so the media session sees no stop.
    final playing = _playing;
    _active = want;
    unawaited(() async {
      await e.stop();
      await want.setRepeat(_repeat);
      await want.setAlbumKeys(_albums);
      await want.setPlaylist(_paths, startIndex: i, autoplay: playing);
    }());
  }

  @override
  Stream<Duration> get position => _positionC.stream;
  @override
  Stream<Duration> get duration => _durationC.stream;
  @override
  Stream<bool> get playing => _playingC.stream;
  @override
  Stream<void> get completed => _completedC.stream;
  @override
  Stream<int> get indexChanged => _indexC.stream;

  @override
  Future<void> setPlaylist(List<String> filePaths,
      {int startIndex = 0,
      Duration start = Duration.zero,
      bool autoplay = true}) async {
    _paths = List.of(filePaths);
    _lastIndex = null;
    final want = _wanted;
    if (!identical(want, _active)) {
      final old = _active;
      _active = want;
      await old.stop();
      await want.setRepeat(_repeat);
      await want.setAlbumKeys(_albums);
    }
    await _active.setPlaylist(filePaths,
        startIndex: startIndex, start: start, autoplay: autoplay);
  }

  @override
  Future<void> updatePlaylist(List<String> filePaths, int index) async {
    _paths = List.of(filePaths);
    _lastIndex = index;
    await _active.updatePlaylist(filePaths, index);
  }

  @override
  Future<void> setAlbumKeys(List<String?> keys) async {
    _albums = List.of(keys);
    await _active.setAlbumKeys(keys);
  }

  @override
  Future<void> play() => _active.play();
  @override
  Future<void> pause() => _active.pause();
  @override
  Future<void> stop() => _active.stop();
  @override
  Future<void> seek(Duration d) => _active.seek(d);
  @override
  Future<void> jump(int index) => _active.jump(index);

  @override
  Future<void> setRepeat(RepeatMode mode) async {
    _repeat = mode;
    await _active.setRepeat(mode);
  }

  @override
  Future<void> setVolume(double v) async {
    await gapless.setVolume(v);
    await crossfade.setVolume(v);
  }

  @override
  Future<void> setGains(Map<String, double> gains) async {
    await gapless.setGains(gains);
    await crossfade.setGains(gains);
  }

  @override
  Future<void> setAudioFilter(String? lavfi) async {
    await gapless.setAudioFilter(lavfi);
    await crossfade.setAudioFilter(lavfi);
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await gapless.dispose();
    await crossfade.dispose();
    for (final c in [_positionC, _durationC, _playingC, _completedC, _indexC]) {
      await c.close();
    }
  }
}
