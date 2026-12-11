import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/ui/anime/subtitle_look.dart';

void main() {
  test('the default look is a white outline, medium, at the bottom', () {
    const l = SubtitleLook();
    expect(l.style, SubtitleStyle.outline);
    expect(l.font, SubtitleLook.defaultFont);
    expect(l.size, 1.0);
    expect(l.lift, 0);
    expect(l.textStyle().color, const Color(0xFFFFFFFF));
    expect(l.textStyle().shadows, isNotEmpty);
  });

  test('a look is kept and read back', () {
    const l = SubtitleLook(
        style: SubtitleStyle.yellow, font: 'Georgia', size: 1.25, lift: 0.5);
    final back = SubtitleLook.decode(l.encode());
    expect(back.style, SubtitleStyle.yellow);
    expect(back.font, 'Georgia');
    expect(back.size, 1.25);
    expect(back.lift, 0.5);
  });

  test('nothing saved, or something odd, gives the default look', () {
    for (final raw in [null, '', 'not json', '[]', '{"style":"neon"}']) {
      final l = SubtitleLook.decode(raw);
      expect(l.style, SubtitleStyle.outline, reason: '$raw');
      expect(l.font, SubtitleLook.defaultFont, reason: '$raw');
    }
  });

  test('sizes are kept within bounds', () {
    final l = SubtitleLook.decode('{"size": 9, "lift": -3}');
    expect(l.size, 2.0);
    expect(l.lift, 0.0);
  });

  test('the box style draws a band, the others an edge', () {
    expect(const SubtitleLook(style: SubtitleStyle.box).textStyle().backgroundColor,
        isNotNull);
    expect(const SubtitleLook(style: SubtitleStyle.outline).textStyle().backgroundColor,
        isNull);
    expect(const SubtitleLook(style: SubtitleStyle.yellow).textStyle().color,
        const Color(0xFFFFD84A));
  });

  test('a larger size and a higher position change the configuration', () {
    const small = SubtitleLook(size: 0.8);
    const big = SubtitleLook(size: 1.5, lift: 1);
    expect(big.textStyle().fontSize! > small.textStyle().fontSize!, isTrue);
    expect(big.configuration().padding.bottom >
        small.configuration().padding.bottom, isTrue);
  });
}
