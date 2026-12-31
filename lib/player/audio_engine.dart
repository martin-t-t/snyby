import 'play_queue.dart';

/// Platform audio backend. Kept thin so all logic lives in PlayerService and is
/// testable with a fake engine.
abstract class AudioEngine {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<bool> get playing;

  /// Fires when playback reached the end of the engine playlist.
  Stream<void> get completed;

  /// Index of the item now playing inside the engine playlist (gapless advance).
  Stream<int> get indexChanged;

  Future<void> setPlaylist(List<String> filePaths,
      {int startIndex = 0, Duration start = Duration.zero, bool autoplay = true});

  /// The queue changed around the track now playing (an edit, shuffle):
  /// [filePaths] is the new playlist and the current track is at [index].
  /// The track goes on as it is: no reload, no restart, no fade.
  Future<void> updatePlaylist(List<String> filePaths, int index);
  Future<void> play();
  Future<void> pause();

  /// Stops and unloads the playlist (the queue was emptied).
  Future<void> stop();
  Future<void> seek(Duration d);
  Future<void> jump(int index);
  Future<void> setRepeat(RepeatMode mode);
  Future<void> setVolume(double v); // 0..1

  /// The album of each playlist entry (null: none), so a crossfade can
  /// keep albums gapless (M4). Engines that never fade ignore it.
  Future<void> setAlbumKeys(List<String?> keys);

  /// What to add to each file when it plays, in dB (even volume), by its
  /// path; nothing for the others. Applies to the playing one at once.
  Future<void> setGains(Map<String, double> gains);

  /// lavfi audio filter chain (equalizer, M4). `null` clears it.
  Future<void> setAudioFilter(String? lavfi);
  Future<void> dispose();
}
