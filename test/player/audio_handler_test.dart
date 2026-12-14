import 'dart:io';
import 'dart:typed_data';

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
  test('the lock screen gets the cover of the playing song, from a file',
      () async {
    final db = AppDatabase.memory();
    final repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    final a = await repo.createTrack(NewTrack(
        contentHash: 'a' * 64, title: 'A', artist: 'X', fileExt: 'mp3', fileSize: 1));
    final b = await repo.createTrack(NewTrack(
        contentHash: 'b' * 64, title: 'B', artist: 'X', fileExt: 'mp3', fileSize: 1));
    final player = PlayerService(
        repo: repo, engine: FakeEngine(), resolvePath: (_) async => '/x.mp3');
    final dir = await Directory.systemTemp.createTemp('art');
    final handler = SnyByAudioHandler(player,
        artwork: (t) async => t.title == 'A'
            ? Uint8List.fromList([1, 2, 3])
            : Uint8List.fromList([4, 5]),
        artDir: () async => dir);

    Future<Uri> artOf(String title) => handler.mediaItem
        .firstWhere((m) => m?.title == title && m?.artUri != null)
        .then((m) => m!.artUri!)
        .timeout(const Duration(seconds: 5));

    await player.playTracks([a.id, b.id], autoplay: false);
    final first = await artOf('A');
    expect(await File.fromUri(first).readAsBytes(), [1, 2, 3]);

    await player.next();
    final second = await artOf('B');
    expect(second, isNot(first));
    expect(await File.fromUri(second).readAsBytes(), [4, 5]);
    // Only the playing song's cover is kept.
    expect(await File.fromUri(first).exists(), isFalse);

    await dir.delete(recursive: true);
    await db.close();
  });
}
