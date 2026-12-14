import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/db/database.dart';
import '../player_service.dart';
import 'media_session_bridge.dart';

/// The cover of a song, as image bytes, or null when it has none.
typedef ArtworkLoader = Future<Uint8List?> Function(Track track);

final _log = Logger('session');

/// iOS: lock screen / Control Center / remote commands via audio_service,
/// audio session for interruptions and headphone unplug.
class AudioServiceBridge implements MediaSessionBridge {
  /// Where the lock screen's covers come from: set by the app once the
  /// cover cache exists (the bridge starts before it).
  static ArtworkLoader? artwork;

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
      builder: () => SnyByAudioHandler(player,
          artwork: (t) async => (await artwork?.call(t))),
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
  SnyByAudioHandler(this.player,
      {this.artwork, Future<Directory> Function()? artDir})
      : _artDir = artDir ?? _defaultArtDir {
    _sub = player.states.listen(_publish);
  }

  final PlayerService player;

  /// The playing song's cover, for the lock screen and Control Center.
  final ArtworkLoader? artwork;
  final Future<Directory> Function() _artDir;
  late final StreamSubscription<PlayerState> _sub;
  String? _lastItemId;

  /// The cover file of the song [_artFor] (iOS reads covers from files).
  Uri? _artUri;
  String? _artFor;

  static Future<Directory> _defaultArtDir() async =>
      Directory(p.join((await getTemporaryDirectory()).path, 'now_playing'));

  void _publish(PlayerState s) {
    final t = s.nowPlaying;
    if (t != null && (t.id != _lastItemId || mediaItem.value?.duration != s.duration)) {
      final newSong = t.id != _lastItemId;
      _lastItemId = t.id;
      mediaItem.add(MediaItem(
        id: t.id,
        title: t.title,
        artist: t.artist,
        album: t.album,
        artUri: _artFor == t.id ? _artUri : null,
        duration: s.duration > Duration.zero
            ? s.duration
            : Duration(milliseconds: t.durationMs),
      ));
      if (newSong) unawaited(_loadArt(t));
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

  /// Writes [t]'s cover to a file of its own (a new name per song, so iOS
  /// doesn't show a cached picture) and shows it, if [t] still plays.
  Future<void> _loadArt(Track t) async {
    final load = artwork;
    if (load == null) return;
    try {
      final bytes = await load(t);
      if (bytes == null || bytes.isEmpty || _lastItemId != t.id) return;
      final dir = await _artDir();
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, 'cover-${t.contentHash}.img'));
      if (!await file.exists()) await file.writeAsBytes(bytes, flush: true);
      if (_lastItemId != t.id) return;
      // Only the playing song's cover is kept.
      await for (final old in dir.list()) {
        if (old is File && old.path != file.path) {
          try {
            await old.delete();
          } on FileSystemException {
            // In use or gone: the next song tries again.
          }
        }
      }
      _artFor = t.id;
      _artUri = Uri.file(file.path);
      final item = mediaItem.value;
      if (item != null && item.id == t.id) {
        mediaItem.add(item.copyWith(artUri: _artUri));
      }
    } on Object catch (e) {
      _log.info('lock screen cover not shown: $e');
    }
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
