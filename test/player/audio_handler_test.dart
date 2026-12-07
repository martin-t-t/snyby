import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/media_session/audio_service_bridge.dart';
import 'package:snyby/player/player_service.dart';

import 'player_service_test.dart' show FakeEngine;

void main() {
  test('remote commands route to the player; state is mirrored', () async {
    final db = AppDatabase.memory();
    final repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    final t = await repo.createTrack(NewTrack(
        contentHash: 'a' * 64, title: 'Song', artist: 'Art', fileExt: 'mp3', fileSize: 1));
    final engine = FakeEngine();
    final player = PlayerService(
        repo: repo, engine: engine, resolvePath: (_) async => '/x.mp3');
    final handler = SnyByAudioHandler(player);

    await player.playTracks([t.id], autoplay: false);
    await handler.play();
    await Future<void>.delayed(Duration.zero);
    expect(player.state.playing, isTrue);
    expect(handler.mediaItem.value!.title, 'Song');
    expect(handler.playbackState.value.playing, isTrue);
    expect(handler.playbackState.value.controls, contains(MediaControl.pause));

    await handler.pause();
    await Future<void>.delayed(Duration.zero);
    expect(player.state.playing, isFalse);

    await handler.seek(const Duration(seconds: 5));
    expect(engine.seeks.last, const Duration(seconds: 5));
    await db.close();
  });
}
