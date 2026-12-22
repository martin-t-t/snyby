import 'dart:async';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../providers.dart';

/// The music's volume: a mute button and a slider. The mouse wheel over it
/// moves it by 5 %. [width] is the slider's; null fills the row.
class VolumeControl extends ConsumerStatefulWidget {
  const VolumeControl({super.key, this.width = 110});

  final double? width;

  @override
  ConsumerState<VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends ConsumerState<VolumeControl> {
  /// The level while dragging: it is heard at once, saved on release.
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final player = ref.read(playerProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([player.volume, player.muted]),
      builder: (context, _) {
        final muted = player.muted.value;
        final level = _drag ?? (muted ? 0.0 : player.volume.value);
        final icon = muted || level == 0
            ? Icons.volume_off_rounded
            : level < .34
                ? Icons.volume_mute_rounded
                : level < .67
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded;
        final slider = SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          ),
          child: Slider(
            value: level,
            semanticFormatterCallback: (v) => '${(v * 100).round()} %',
            onChanged: (v) {
              setState(() => _drag = v);
              unawaited(player.setVolume(v, save: false));
            },
            onChangeEnd: (v) {
              setState(() => _drag = null);
              unawaited(player.setVolume(v));
            },
          ),
        );
        return Listener(
          onPointerSignal: (e) {
            if (e is! PointerScrollEvent) return;
            final step = e.scrollDelta.dy < 0 ? .05 : -.05;
            unawaited(player.setVolume(
                ((muted ? 0.0 : player.volume.value) + step).clamp(0.0, 1.0)));
          },
          child: Row(
              mainAxisSize: widget.width == null
                  ? MainAxisSize.max
                  : MainAxisSize.min,
              children: [
            IconButton(
              tooltip: muted ? 'Unmute' : 'Mute',
              color: muted ? Inks.pink : Uv.muted,
              icon: Icon(icon),
              onPressed: () => unawaited(player.toggleMute()),
            ),
            if (widget.width == null)
              Expanded(child: slider)
            else
              // Shorter where the bar is narrow, rather than overflowing.
              Flexible(child: SizedBox(width: widget.width, child: slider)),
          ]),
        );
      },
    );
  }
}
