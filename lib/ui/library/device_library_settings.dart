import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/device_kind.dart';
import '../../library/device_library.dart';
import '../../library/device_music_library.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// Settings › Library (phones): "Use songs already on this iPhone", or
/// "this device" ([DeviceLibrary]). Turning it on asks for access the first
/// time; without access, songs are downloaded as before and a hint says
/// where to allow it.
class DeviceLibrarySettings extends ConsumerWidget {
  const DeviceLibrarySettings({super.key, required this.library});

  final DeviceLibrary library;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(useDeviceLibraryProvider).value ?? true;
    final access = ref.watch(deviceLibraryAccessProvider).value;
    return CardRow(
      label: 'Use songs already on ${DeviceKind.here}',
      sub: DeviceKind.isAndroid
          ? on && access == MusicAccess.denied
              ? 'SnyBy may not read the music on this device, so these '
                  'songs are downloaded. Allow it in the Settings app › '
                  'Apps › SnyBy › Permissions.'
              : 'Songs of your library that are already in this device\'s '
                  'music folders play from there instead of being '
                  'downloaded again. SnyBy never changes them.'
          : on && access == MusicAccess.denied
          ? 'SnyBy may not read your Music library, so these songs are '
              'downloaded. Allow it in the Settings app › Privacy & '
              'Security › Media & Apple Music.'
          : 'Songs synced to this iPhone from your computer (Finder, '
              'iTunes) play from your Music library instead of being '
              'downloaded again. Apple Music songs are never used.',
      trailing: Switch(
        value: on,
        onChanged: (v) async {
          await library.setEnabled(v);
          ref
            ..invalidate(useDeviceLibraryProvider)
            ..invalidate(deviceLibraryAccessProvider);
        },
      ),
    );
  }
}
