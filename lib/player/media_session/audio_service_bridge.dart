import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';

import '../player_service.dart';
import 'media_session_bridge.dart';

/// iOS: lock screen / Control Center / remote commands via audio_service,
/// audio session for interruptions and headphone unplug.
class AudioServiceBridge implements MediaSessionBridge {
  final _subs = <StreamSubscription<Object?>>[];

  @override
  Future<void> init(PlayerService player) async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    var resumeAfterInterruption = false;
    _subs.add(session.interruptionEventStream.listen((e) {
      if (e.begin) {
        resumeAfterInterruption = player.state.playing;
        unawaited(player.pause());
      } else if (e.type != AudioInterruptionType.unknown && resumeAfterInterruption) {
        resumeAfterInterruption = false;
        unawaited(player.play());
      }
    }));
    _subs.add(session.becomingNoisyEventStream.listen((_) => player.pause()));

    await AudioService.init(
      builder: () => SnyByAudioHandler(player),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'io.github.snyby.audio',
        androidNotificationChannelName: 'SnyBy playback',
      ),
    );
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
  }
}

/// Routes OS remote commands to [PlayerService] and mirrors its state.
@visibleForTesting
class SnyByAudioHandler extends BaseAudioHandler with SeekHandler {
  SnyByAudioHandler(this.player) {
    _sub = player.states.listen(_publish);
  }

  final PlayerService player;
  late final StreamSubscription<PlayerState> _sub;
  String? _lastItemId;

  void _publish(PlayerState s) {
    final t = s.nowPlaying;
    if (t != null && (t.id != _lastItemId || mediaItem.value?.duration != s.duration)) {
      _lastItemId = t.id;
      mediaItem.add(MediaItem(
        id: t.id,
        title: t.title,
        artist: t.artist,
        album: t.album,
        duration: s.duration > Duration.zero
            ? s.duration
            : Duration(milliseconds: t.durationMs),
      ));
    }
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        s.playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState:
          t == null ? AudioProcessingState.idle : AudioProcessingState.ready,
      playing: s.playing,
      updatePosition: s.position,
    ));
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> skipToNext() => player.next();
  @override
  Future<void> skipToPrevious() => player.previous();
  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> stop() async {
    await player.pause();
    await _sub.cancel();
    await super.stop();
  }
}
