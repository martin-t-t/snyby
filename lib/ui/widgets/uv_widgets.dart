import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// Icon toggle style: muted when off, accent text colour when selected.
final ButtonStyle uvToggleStyle = ButtonStyle(
  foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.selected) ? Uv.accentText : Uv.muted),
);

/// Round accent play/pause button (Ultraviolet `play_btn`).
class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton(
      {super.key, required this.playing, required this.onPressed, this.size = 40});

  final bool playing;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: IconButton(
        tooltip: playing ? 'Pause' : 'Play',
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          backgroundColor: Uv.accent,
          foregroundColor: Colors.white,
          minimumSize: Size.square(size),
        ),
        iconSize: size * 0.5,
        icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
        onPressed: onPressed,
      ),
    );
  }
}

/// Square cover placeholder used until embedded art is loaded.
class CoverPlaceholder extends StatelessWidget {
  const CoverPlaceholder({super.key, required this.size, this.radius = 10});

  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Uv.tint,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(Icons.music_note_rounded,
          color: Uv.accentText, size: size * 0.45),
    );
  }
}

/// Brand mark: violet dot + "SnyBy" in the title font.
class SnyByBrand extends StatelessWidget {
  const SnyByBrand({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Container(
        width: 22,
        height: 22,
        decoration:
            const BoxDecoration(color: Uv.accent, shape: BoxShape.circle),
      ),
      const SizedBox(width: 10),
      const Text('SnyBy',
          style: TextStyle(
              fontFamily: Uv.titleFont,
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: Uv.text)),
    ]);
  }
}
