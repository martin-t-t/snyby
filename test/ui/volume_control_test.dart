import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/player_service.dart';
import 'package:snyby/providers.dart';
import 'package:snyby/ui/widgets/volume_control.dart';

import '../player/fake_system_volume.dart';
import '../player/player_service_test.dart' show FakeEngine;

void main() {
  testWidgets('iPhone: the slider follows the media volume and sets it',
      (tester) async {
    final db = AppDatabase.memory();
    final engine = FakeEngine();
    final system = FakeSystemVolume(0.3);
    final player = PlayerService(
        repo: LibraryRepository(db, HlcClock('d'), deviceId: 'd'),
        engine: engine,
        resolvePath: (h) async => null,
        systemVolume: system);
    system.press(0.3);
    await tester.pumpWidget(ProviderScope(
      overrides: [playerProvider.overrideWithValue(player)],
      child: const MaterialApp(
        home: Scaffold(body: Center(child: VolumeControl(width: 200))),
      ),
    ));
    double slider() => tester.widget<Slider>(find.byType(Slider)).value;
    expect(slider(), closeTo(0.3, 1e-9));

    // The volume buttons.
    system.press(0.8);
    await tester.pump();
    expect(slider(), closeTo(0.8, 1e-9));

    // Mute: the media volume to 0; unmute brings it back.
    await tester.tap(find.byTooltip('Mute'));
    await tester.pump();
    expect(system.level, 0);
    expect(slider(), 0);
    await tester.tap(find.byTooltip('Unmute'));
    await tester.pump();
    expect(system.level, closeTo(0.8, 1e-9));
    expect(slider(), closeTo(0.8, 1e-9));

    // A tap on the slider sets the media volume, not the player's.
    final bar = tester.getRect(find.byType(Slider));
    await tester.tapAt(Offset(bar.left + bar.width * 0.25, bar.center.dy));
    await tester.pump();
    expect(system.level, lessThan(0.5));
    expect(slider(), closeTo(system.level, 1e-9));
    expect(engine.volumes, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await player.dispose();
      await db.close();
    });
  });
}
