import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Device pref: how subtitles look, for every show.
const subtitleLookKey = 'anime_sub_look';

/// How subtitle text is drawn.
enum SubtitleStyle {
  /// White, with a thick black edge (like VLC).
  outline('Outline'),

  /// White, with a soft shadow.
  shadow('Shadow'),

  /// White on a dark band (like streaming sites).
  box('Box'),

  /// Yellow, with a black edge (DVD style).
  yellow('Yellow');

  const SubtitleStyle(this.label);
  final String label;
}

/// How subtitles look: style, font, size and height, chosen in the
/// player's settings and kept on this device.
class SubtitleLook {
  const SubtitleLook({
    this.style = SubtitleStyle.outline,
    this.font = defaultFont,
    this.size = 1.0,
    this.lift = 0,
  });

  final SubtitleStyle style;
  final String font;

  /// A factor of the normal size (see [sizes]).
  final double size;

  /// How far above the bottom, 0 (lowest) to 1.
  final double lift;

  static const defaultFont = 'Segoe UI';

  /// Fonts every Windows PC has.
  static const fonts = [
    'Segoe UI',
    'Arial',
    'Verdana',
    'Tahoma',
    'Trebuchet MS',
    'Calibri',
    'Georgia',
    'Comic Sans MS',
  ];

  static const sizes = <(double, String)>[
    (0.8, 'Small'),
    (1.0, 'Medium'),
    (1.25, 'Large'),
    (1.5, 'Larger'),
  ];

  static const lifts = <(double, String)>[
    (0, 'Bottom'),
    (0.5, 'Higher'),
    (1, 'Highest'),
  ];

  /// The name of [value] in [names] (sizes or lifts), if it's one of them.
  static String? nameOf(List<(double, String)> names, double value) =>
      names.where((e) => e.$1 == value).firstOrNull?.$2;

  SubtitleLook copyWith(
          {SubtitleStyle? style, String? font, double? size, double? lift}) =>
      SubtitleLook(
        style: style ?? this.style,
        font: font ?? this.font,
        size: size ?? this.size,
        lift: lift ?? this.lift,
      );

  String encode() => jsonEncode(
      {'style': style.name, 'font': font, 'size': size, 'lift': lift});

  /// The saved look, or the default one when there is none (or it's odd).
  static SubtitleLook decode(String? raw) {
    if (raw == null) return const SubtitleLook();
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final style = SubtitleStyle.values
              .where((s) => s.name == m['style'])
              .firstOrNull ??
          SubtitleStyle.outline;
      final font = m['font'] is String && (m['font'] as String).isNotEmpty
          ? m['font'] as String
          : defaultFont;
      final size = ((m['size'] as num?) ?? 1).toDouble().clamp(0.5, 2.0);
      final lift = ((m['lift'] as num?) ?? 0).toDouble().clamp(0.0, 1.0);
      return SubtitleLook(style: style, font: font, size: size, lift: lift);
    } on Object {
      return const SubtitleLook();
    }
  }

  /// A black edge around the letters: shadows all around, no blur.
  static List<Shadow> _edge(double width, Color color) => [
        for (var i = 0; i < 16; i++)
          Shadow(
              color: color,
              offset: Offset(width * math.cos(i * math.pi / 8),
                  width * math.sin(i * math.pi / 8))),
        Shadow(
            color: color.withValues(alpha: .6),
            offset: const Offset(0, 2),
            blurRadius: 4),
      ];

  TextStyle textStyle() {
    const black = Color(0xFF000000);
    final base = TextStyle(
      fontFamily: font,
      fontSize: 34 * size,
      height: 1.3,
      letterSpacing: 0.2,
      color: const Color(0xFFFFFFFF),
      fontWeight: FontWeight.w600,
    );
    return switch (style) {
      SubtitleStyle.outline => base.copyWith(shadows: _edge(2.4, black)),
      SubtitleStyle.shadow => base.copyWith(shadows: const [
          Shadow(color: Color(0xE6000000), offset: Offset(1.5, 2), blurRadius: 4),
          Shadow(color: Color(0x99000000), offset: Offset(0, 0), blurRadius: 10),
        ]),
      SubtitleStyle.box => base.copyWith(
          fontWeight: FontWeight.w500,
          backgroundColor: const Color(0xB8000000)),
      SubtitleStyle.yellow => base.copyWith(
          color: const Color(0xFFFFD84A), shadows: _edge(2.4, black)),
    };
  }

  SubtitleViewConfiguration configuration() => SubtitleViewConfiguration(
        style: textStyle(),
        padding: EdgeInsets.fromLTRB(48, 0, 48, 28 + lift * 160),
      );
}
