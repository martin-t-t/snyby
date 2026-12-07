import 'dart:async';

import 'package:smtc_windows/smtc_windows.dart';

import '../player_service.dart';
import 'media_session_bridge.dart';

/// Windows: System Media Transport Controls (media keys, volume flyout).
/// Call `SMTCWindows.initialize()` once in main() before [init].
class SmtcBridge implements MediaSessionBridge {
  SMTCWindows? _smtc;
  final _subs = <StreamSubscription<Object?>>[];
  String? _lastId;
  bool? _lastPlaying;
  int _lastTimelineSec = -1;

  @override
  Future<void> init(PlayerService player) async {
    final smtc = SMTCWindows(
      config: const SMTCConfig(
        playEnabled: true,
        pauseEnabled: true,
        nextEnabled: true,
        prevEnabled: true,
        stopEnabled: false,
        fastForwardEnabled: false,
        rewindEnabled: false,
      ),
    );
    _smtc = smtc;
    _subs.add(smtc.buttonPressStream.listen((b) {
      switch (b) {
        case PressedButton.play:
          unawaited(player.play());
        case PressedButton.pause:
          unawaited(player.pause());
        case PressedButton.next:
          unawaited(player.next());
        case PressedButton.previous:
          unawaited(player.previous());
        default:
          break;
      }
    }));
    _subs.add(player.states.listen((s) async {
      final t = s.nowPlaying;
      if (t != null && t.id != _lastId) {
        _lastId = t.id;
        await smtc.updateMetadata(MusicMetadata(
            title: t.title, artist: t.artist, album: t.album, albumArtist: t.albumArtist));
      }
      if (s.playing != _lastPlaying) {
        _lastPlaying = s.playing;
        await smtc.setPlaybackStatus(
            s.playing ? PlaybackStatus.playing : PlaybackStatus.paused);
      }
      final sec = s.position.inSeconds;
      if (sec != _lastTimelineSec) {
        _lastTimelineSec = sec;
        await smtc.updateTimeline(PlaybackTimeline(
          startTimeMs: 0,
          endTimeMs: s.duration.inMilliseconds,
          positionMs: s.position.inMilliseconds,
          minSeekTimeMs: 0,
          maxSeekTimeMs: s.duration.inMilliseconds,
        ));
      }
    }));
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _smtc?.dispose();
  }
}
