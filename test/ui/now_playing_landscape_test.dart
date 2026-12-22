import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/app/app.dart';
import 'package:snyby/app/router.dart';
import 'package:snyby/core/device_kind.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/ui/widgets/uv_widgets.dart';

import 'test_services.dart';

void main() {
  // The AYN Thor's top screen at two display densities.
  for (final size in const [Size(731, 411), Size(640, 360)]) {
    testWidgets('Now playing sideways, ${size.width.round()} wide: the cover '
        'beside the controls, and the buttons', (tester) async {
      DeviceKind.debugOs = DeviceOs.android;
      addTearDown(() => DeviceKind.debugOs = null);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final (s, engine) = (await tester.runAsync(() async {
        final (s, engine) = await buildTestServices();
        final ids = <String>[];
        for (final (i, title) in [
          'A first song with a title long enough for two lines',
          'Second',
        ].indexed) {
          final t = await s.repo.createTrack(NewTrack(
              contentHash: '$i'.padLeft(64, '0'),
              title: title,
              artist: 'Band',
              album: 'Album',
              fileExt: 'mp3',
              fileSize: 1,
              durationMs: 200000));
          ids.add(t.id);
        }
        await s.player.playTracks(ids);
        engine.play_.add(true);
        engine.dur.add(const Duration(seconds: 200));
        engine.pos.add(const Duration(seconds: 60));
        return (s, engine);
      }))!;

      final router = buildRouter();
      await tester.pumpWidget(scoped(s, SnyByApp(router: router)));
      router.go('/now-playing');
      // Not pumpAndSettle: the figures behind the cover keep moving.
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      await settle();
      expect(tester.takeException(), isNull);
      final cover = tester.getRect(find.byType(Artwork).first);
      final play = tester.getRect(find.byType(PlayPauseButton));
      expect(cover.height, greaterThan(size.height * .6));
      expect(play.left, greaterThan(cover.right));
      expect(play.bottom, lessThanOrEqualTo(size.height));

      // Play has the focus; up is the seek bar, where left and right seek.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      engine.seeks.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(engine.seeks, [const Duration(seconds: 65)]);
      // Up again leaves it.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      engine.seeks.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(engine.seeks, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonRight1);
      await settle();
      expect(s.player.state.nowPlaying?.title, 'Second');

      await disposeTestServices(tester, s);
    });
  }
}
