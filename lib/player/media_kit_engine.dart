import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart' as mk;

import 'audio_engine.dart';
import 'crossfade.dart';
import 'equalizer.dart';
import 'loudness.dart';
import 'play_queue.dart';
import 'playlist_edit.dart';

/// libmpv-backed engine (Windows + iOS). Thin adapter: no automated tests
/// (libmpv is not on CI); covered by the iOS spike and manual acceptance.
class MediaKitEngine implements AudioEngine {
  MediaKitEngine() : _player = mk.Player() {
    unawaited(_native?.setProperty('gapless-audio', 'yes'));
    _sub = _player.stream.playlist.listen((p) => _onIndex(p.index));
  }

  final mk.Player _player;
  late final StreamSubscription<mk.Playlist> _sub;
  double _volume = 1;
  double _preamp = 1;
  Map<String, double> _gains = const {};

  /// The gain of the file now playing (dB).
  double _gain = 0;
  final _indexC = StreamController<int>.broadcast();
  int? _lastIndex;

  /// While [updatePlaylist] rebuilds the playlist around the current
  /// track, mpv reports it at other places: those are not track changes.
  /// The edit ends when the track reaches its new place.
  int? _editTo;
  Timer? _editTimeout;

  /// The files in mpv's playlist, as this engine gave them: an edit that
  /// only appends songs or takes one out is done in place, not by
  /// loading the whole playlist again (one command per song).
  List<String> _list = const [];

  void _onIndex(int i) {
    final to = _editTo;
    if (to != null) {
      if (i == to) _endEdit();
      return;
    }
    if (i == _lastIndex) return;
    _lastIndex = i;
    _useGainOf(i);
    _indexC.add(i);
  }

  /// Entry [i] is the playing one: its own gain applies.
  void _useGainOf(int? i) {
    if (i == null || i < 0 || i >= _list.length) return;
    final gain = _gains[_list[i]] ?? 0;
    if (gain == _gain) return;
    _gain = gain;
    unawaited(setVolume(_volume));
  }

  void _endEdit() {
    _editTo = null;
    _editTimeout?.cancel();
    _editTimeout = null;
  }

  mk.NativePlayer? get _native =>
      _player.platform is mk.NativePlayer ? _player.platform as mk.NativePlayer : null;

  @override
  Stream<Duration> get position => _player.stream.position;
  @override
  Stream<Duration> get duration => _player.stream.duration;
  @override
  Stream<bool> get playing => _player.stream.playing;
  @override
  Stream<void> get completed => _player.stream.completed.where((c) => c);
  @override
  Stream<int> get indexChanged => _indexC.stream;

  @override
  Future<void> setPlaylist(List<String> filePaths,
      {int startIndex = 0, Duration start = Duration.zero, bool autoplay = true}) async {
    _endEdit();
    _list = List.of(filePaths);
    await _player.open(
      mk.Playlist(filePaths.map(mk.Media.new).toList(), index: startIndex),
      play: false,
    );
    // Its index may be the last song's: no change is reported then.
    _useGainOf(startIndex);
    if (start > Duration.zero) {
      // Wait until the file is loaded before seeking.
      await _player.stream.duration.firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 5), onTimeout: () => Duration.zero);
      await _player.seek(start);
    }
    if (autoplay) await _player.play();
  }

  /// Rebuilds mpv's playlist with the current file kept loaded and
  /// playing: `playlist-clear` keeps only it (index 0), the others are
  /// appended in order, then it moves to its place. Its index goes
  /// from -> 0 -> [index] meanwhile; [_onIndex] ignores that.
  @override
  Future<void> updatePlaylist(List<String> filePaths, int index) async {
    final native = _native;
    if (native == null || index < 0 || index >= filePaths.length) {
      if (filePaths.isEmpty) return;
      return setPlaylist(filePaths,
          startIndex: index.clamp(0, filePaths.length - 1),
          start: _player.state.position,
          autoplay: _player.state.playing);
    }
    final from = _player.state.playlist.index;
    final edit = playlistEdit(_list, from, filePaths, index);
    if (edit != null) {
      _endEdit();
      _lastIndex = index;
      _list = List.of(filePaths);
      switch (edit) {
        case PlaylistAppend(from: final first):
          for (final p in filePaths.skip(first)) {
            await native.command(['loadfile', p, 'append']);
          }
        case PlaylistRemove(:final at):
          await native.command(['playlist-remove', '$at']);
        case PlaylistSame():
          break;
      }
      return;
    }
    _endEdit();
    _lastIndex = index;
    _list = List.of(filePaths);
    if (from != 0 || index != 0) _editTo = index;
    await native.command(['playlist-clear']);
    for (final (i, p) in filePaths.indexed) {
      if (i != index) await native.command(['loadfile', p, 'append']);
    }
    if (index > 0) {
      // Takes the place of entry index + 1, so it ends up at [index].
      await native.command(['playlist-move', '0', '${index + 1}']);
    }
    // mpv may fold the moves into no change at all: do not wait forever.
    if (_editTo != null) {
      _editTimeout = Timer(const Duration(seconds: 2), _endEdit);
    }
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> stop() {
    _list = const [];
    return _player.stop();
  }

  @override
  Future<void> seek(Duration d) => _player.seek(d);
  @override
  Future<void> jump(int index) => _player.jump(index);

  @override
  Future<void> setRepeat(RepeatMode mode) => _player.setPlaylistMode(switch (mode) {
        RepeatMode.off => mk.PlaylistMode.none,
        RepeatMode.one => mk.PlaylistMode.single,
        RepeatMode.all => mk.PlaylistMode.loop,
      });

  @override
  Future<void> setVolume(double v) {
    _volume = v;
    return _player
        .setVolume(mpvVolume(_volume, preamp: _preamp, gainDb: _gain));
  }

  @override
  Future<void> setGains(Map<String, double> gains) async {
    _gains = gains;
    _useGainOf(_lastIndex);
  }

  /// Gapless already: albums need nothing more.
  @override
  Future<void> setAlbumKeys(List<String?> keys) async {}

  @override
  Future<void> setAudioFilter(String? lavfi) async {
    // The EQ's preamp goes through the volume: libmpv has no volume filter.
    final (preamp, chain) = splitPreamp(lavfi);
    _preamp = preamp;
    await setVolume(_volume);
    await _native?.setProperty('af', chain == null ? '' : 'lavfi=[$chain]');
  }

  @override
  Future<void> dispose() async {
    _endEdit();
    await _sub.cancel();
    await _player.dispose();
    await _indexC.close();
  }
}

/// One media_kit player of one file: a crossfade voice (M4). Thin adapter,
/// no automated tests, like [MediaKitEngine].
class MediaKitVoice implements Voice {
  MediaKitVoice() : _player = mk.Player();

  final mk.Player _player;
  double _volume = 1;
  double _preamp = 1;
  double _gain = 0;

  mk.NativePlayer? get _native =>
      _player.platform is mk.NativePlayer ? _player.platform as mk.NativePlayer : null;

  @override
  Stream<Duration> get position => _player.stream.position;
  @override
  Stream<Duration> get duration => _player.stream.duration;
  @override
  Stream<void> get completed => _player.stream.completed.where((c) => c);

  @override
  Future<void> open(String path,
      {Duration start = Duration.zero, bool play = false}) async {
    // mpv opens a missing file without a word and stays silent: the
    // crossfade engine must know, to skip it as the gapless one does.
    if (!path.contains('://') && !await File(path).exists()) {
      throw FileSystemException('file not found', path);
    }
    await _player.open(mk.Media(path), play: false);
    if (start > Duration.zero) {
      await _player.stream.duration.firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 5), onTimeout: () => Duration.zero);
      await _player.seek(start);
    }
    if (play) await _player.play();
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> seek(Duration d) => _player.seek(d);
  @override
  Future<void> setVolume(double v) {
    _volume = v;
    return _player
        .setVolume(mpvVolume(_volume, preamp: _preamp, gainDb: _gain));
  }

  @override
  Future<void> setGain(double db) async {
    if (db == _gain) return;
    _gain = db;
    await setVolume(_volume);
  }

  @override
  Future<void> setAudioFilter(String? lavfi) async {
    // The EQ's preamp goes through the volume: libmpv has no volume filter.
    final (preamp, chain) = splitPreamp(lavfi);
    _preamp = preamp;
    await setVolume(_volume);
    await _native?.setProperty('af', chain == null ? '' : 'lavfi=[$chain]');
  }
  @override
  Future<void> dispose() => _player.dispose();
}
