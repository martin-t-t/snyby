import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/device_kind.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// "Even volume", in Settings › Sound.
class EvenVolumeRow extends ConsumerWidget {
  const EvenVolumeRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(servicesProvider);
    final even = s.evenVolume;
    if (even == null) return const SizedBox();
    final left = s.loudness?.left;
    return ListenableBuilder(
      listenable: Listenable.merge([even, ?left]),
      builder: (context, _) => CardRow(
        label: 'Even volume',
        sub: [
          'Quiet and loud songs play at about the same level.',
          if (even.value && DeviceKind.isPhone)
            'Your PC measures the songs; sync brings the result here.',
          if (even.value && (left?.value ?? 0) > 0)
            'Measuring your songs: ${left!.value} left.',
        ].join(' '),
        trailing: Switch(value: even.value, onChanged: even.set),
      ),
    );
  }
}
