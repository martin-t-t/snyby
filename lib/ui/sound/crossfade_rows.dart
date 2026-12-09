import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../player/crossfade.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// Crossfade and "Keep albums gapless" (D1), in Settings › Sound.
class CrossfadeRows extends ConsumerStatefulWidget {
  const CrossfadeRows({super.key});

  @override
  ConsumerState<CrossfadeRows> createState() => _CrossfadeRowsState();
}

class _CrossfadeRowsState extends ConsumerState<CrossfadeRows> {
  /// The slider while dragged.
  double? _drag;

  /// The length to restore when crossfade is turned back on.
  int _last = 6;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(servicesProvider).crossfade;
    if (s == null) return const SizedBox();
    ref.watch(crossfadeProvider);
    if (s.on) _last = s.seconds;
    final secs = (_drag ?? (s.on ? s.seconds : _last).toDouble()).round();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      CardRow(
        label: 'Crossfade',
        sub: s.on
            ? 'Songs fade into each other over $secs s. Skipping fades '
                'quickly.'
            : 'Off: songs follow each other without a gap.',
        trailing: Switch(
          value: s.on,
          onChanged: (on) => s.setSeconds(on ? _last : 0),
        ),
      ),
      if (s.on)
        Row(children: [
          const SizedBox(width: 4),
          const MutedText('1 s', size: 12),
          Expanded(
            child: Slider(
              min: 1,
              max: CrossfadeSettings.maxSeconds.toDouble(),
              divisions: CrossfadeSettings.maxSeconds - 1,
              value: secs.toDouble(),
              label: '$secs s',
              onChanged: (v) => setState(() => _drag = v),
              onChangeEnd: (v) async {
                await s.setSeconds(v.round());
                if (mounted) setState(() => _drag = null);
              },
            ),
          ),
          const MutedText('12 s', size: 12),
        ]),
      CardRow(
        label: 'Keep albums gapless',
        sub: 'No crossfade between songs of the same album, for live albums, '
            'DJ mixes and classical.',
        trailing: Switch(
          value: s.keepAlbumsGapless,
          onChanged: s.on ? s.setKeepAlbumsGapless : null,
        ),
      ),
    ]);
  }
}
