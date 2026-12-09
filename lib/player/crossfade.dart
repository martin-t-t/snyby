import 'dart:async';
import 'dart:math' as math;

import '../data/repo/library_repository.dart';
import 'audio_engine.dart';
import 'play_queue.dart';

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
          }
        }),
        v.completed.listen((_) => unawaited(_onCompleted(v))),
      ]);
    }
    _timer = (periodic ?? Timer.periodic)(tickEvery, (_) => tick());
  }

  final Voice _a;
  final Voice _b;
  final CrossfadeSettings settings;
  final DateTime Function() _now;
  late final Timer _timer;
  final _subs = <StreamSubscription<Object?>>[];

  static const skipFade = Duration(milliseconds: 300);
  static const tickEvery = Duration(milliseconds: 50);

  final _positionC = StreamController<Duration>.broadcast();
  final _durationC = StreamController<Duration>.broadcast();
  final _playingC = StreamController<bool>.broadcast();
  final _completedC = StreamController<void>.broadcast();
  final _indexC = StreamController<int>.broadcast();

  Voice _cur;
  List<String> _paths = const [];
  List<String?> _albums = const [];
  int _index = -1;
  RepeatMode _repeat = RepeatMode.off;
  double _volume = 1;
  bool _playing = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  _Fade? _fade;
  DateTime? _lastTick;

  /// The voice now heard as the current track (tests).
  Voice get current => _cur;
  int get index => _index;
  bool get fading => _fade != null;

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
    _playingC.add(p);
  }

  int? _nextIndex() {
    if (_index + 1 < _paths.length) return _index + 1;
    if (_repeat == RepeatMode.all && _paths.isNotEmpty) return 0;
    return null;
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
    if (len > Duration.zero && _dur - _pos <= len) {
      unawaited(_startFade(next, len));
    }
  }

  Future<void> _applyFade(_Fade f) async {
    final t = (f.elapsed.inMicroseconds / f.length.inMicroseconds).clamp(0.0, 1.0);
    await f.from.setVolume(_volume * math.cos(t * math.pi / 2));
    await f.to.setVolume(_volume * math.sin(t * math.pi / 2));
  }

  /// The incoming track takes over at once: it is the current track for
  /// the player, the stats and the media session.
  Future<void> _startFade(int next, Duration length,
      {Duration start = Duration.zero}) async {
    if (_fade != null) await _finishFade();
    final from = _cur;
    final to = _other(from);
    final f = _fade = _Fade(from, to, length);
    _cur = to;
    _index = next;
    _pos = start;
    _dur = Duration.zero;
    _indexC.add(next);
    await to.setVolume(0);
    await to.open(_paths[next], start: start, play: _playing);
    if (identical(_fade, f)) await _applyFade(f);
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
    _index = next;
    _pos = Duration.zero;
    _dur = Duration.zero;
    _indexC.add(next);
    await v.open(_paths[next], play: true);
    await v.setVolume(_volume);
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
    await _finishFade();
    await _other(_cur).stop();
    _index = startIndex;
    _pos = start;
    _dur = Duration.zero;
    _indexC.add(startIndex);
    await _cur.setVolume(_volume);
    await _cur.open(_paths[startIndex], start: start, play: autoplay);
    _setPlaying(autoplay);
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
    await _finishFade();
    _index = index;
    _pos = Duration.zero;
    _dur = Duration.zero;
    _indexC.add(index);
    await _cur.open(_paths[index]);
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
  Future<void> setAudioFilter(String? lavfi) async {
    await _a.setAudioFilter(lavfi);
    await _b.setAudioFilter(lavfi);
  }

  @override
  Future<void> dispose() async {
    _timer.cancel();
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
        e.playing.listen((p) => _from(e, () => _playingC.add(p))),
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
    // The setting changed: the new track starts on the other engine.
    unawaited(() async {
      _active = want;
      await want.setRepeat(_repeat);
      await want.setAlbumKeys(_albums);
      await want.setPlaylist(_paths, startIndex: i);
      await e.stop();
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
