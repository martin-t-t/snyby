/// Platform audio backend. Kept thin so all logic lives in PlayerService and is
/// testable with a fake engine.
abstract class AudioEngine {
  Stream<Duration> get position;
  Stream<Duration?> get duration;
  Stream<bool> get playing;

  /// Fires when the last item of the engine playlist finished naturally.
  Stream<void> get completed;

  /// Index of the item now playing inside the engine playlist (gapless advance).
  Stream<int> get indexChanged;

  Future<void> setPlaylist(List<String> filePaths,
      {int startIndex = 0, Duration start = Duration.zero});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration d);
  Future<void> jump(int index);
  Future<void> setVolume(double v); // 0..1

  /// lavfi audio filter chain (equalizer, M4). `null` clears it.
  Future<void> setAudioFilter(String? lavfi);
  Future<void> dispose();
}
