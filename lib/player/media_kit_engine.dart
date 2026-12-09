import 'dart:async';

import 'package:media_kit/media_kit.dart' as mk;

import 'audio_engine.dart';
import 'crossfade.dart';
import 'play_queue.dart';

/// libmpv-backed engine (Windows + iOS). Thin adapter: no automated tests
/// (libmpv is not on CI); covered by the iOS spike and manual acceptance.
class MediaKitEngine implements AudioEngine {
  MediaKitEngine() : _player = mk.Player() {
    unawaited(_native?.setProperty('gapless-audio', 'yes'));
  }

  final mk.Player _player;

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
  Stream<int> get indexChanged =>
      _player.stream.playlist.map((p) => p.index).distinct();

  @override
  Future<void> setPlaylist(List<String> filePaths,
      {int startIndex = 0, Duration start = Duration.zero, bool autoplay = true}) async {
    await _player.open(
      mk.Playlist(filePaths.map(mk.Media.new).toList(), index: startIndex),
      play: false,
    );
    if (start > Duration.zero) {
      // Wait until the file is loaded before seeking.
      await _player.stream.duration.firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 5), onTimeout: () => Duration.zero);
      await _player.seek(start);
    }
    if (autoplay) await _player.play();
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
  Future<void> jump(int index) => _player.jump(index);

  @override
  Future<void> setRepeat(RepeatMode mode) => _player.setPlaylistMode(switch (mode) {
        RepeatMode.off => mk.PlaylistMode.none,
        RepeatMode.one => mk.PlaylistMode.single,
        RepeatMode.all => mk.PlaylistMode.loop,
      });

  @override
  Future<void> setVolume(double v) => _player.setVolume((v * 100).clamp(0, 100));

  /// Gapless already: albums need nothing more.
  @override
  Future<void> setAlbumKeys(List<String?> keys) async {}

  @override
  Future<void> setAudioFilter(String? lavfi) async =>
      _native?.setProperty('af', lavfi == null ? '' : 'lavfi=[$lavfi]');

  @override
  Future<void> dispose() => _player.dispose();
}

/// One media_kit player of one file: a crossfade voice (M4). Thin adapter,
/// no automated tests, like [MediaKitEngine].
class MediaKitVoice implements Voice {
  MediaKitVoice() : _player = mk.Player();

  final mk.Player _player;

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
  Future<void> setVolume(double v) => _player.setVolume((v * 100).clamp(0, 100));
  @override
  Future<void> setAudioFilter(String? lavfi) async =>
      _native?.setProperty('af', lavfi == null ? '' : 'lavfi=[$lavfi]');
  @override
  Future<void> dispose() => _player.dispose();
}
