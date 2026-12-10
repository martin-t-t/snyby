import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../widgets/cover_art.dart';
import 'figures.dart';

/// The two colours of the shadow figures behind Now playing (D5): the
/// cover's two main colours, darkened. Music without artwork uses its
/// figure cover's inks. Read from the 16 px thumbnail, cached per album.
final coverShadowColorsProvider = FutureProvider.autoDispose
    .family<(Color, Color), (String?, String?, String)>((ref, key) async {
  final (hash, albumKey, seed) = key;
  final fallback = _fromInks(seed);
  if (hash == null) return fallback;
  final file = await ref.watch(coverThumbProvider((hash, albumKey)).future);
  if (file == null) return fallback;
  try {
    final codec = await ui.instantiateImageCodec(await file.readAsBytes(),
        targetWidth: 16, targetHeight: 16);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData();
    frame.image.dispose();
    if (data == null) return fallback;
    final main = mainColors(data.buffer.asUint8List());
    if (main == null) return fallback;
    return (Inks.dim(main.$1, shadowBrightness),
        Inks.dim(main.$2, shadowBrightness));
  } on Object {
    return fallback;
  }
});

/// How bright the shadow figures are.
const shadowBrightness = 0.30;

(Color, Color) _fromInks(String seed) {
  final (_, a, b) = coverInkSets[seedHash(seed) % coverInkSets.length];
  return (Inks.dim(a, shadowBrightness), Inks.dim(b, shadowBrightness));
}

/// The two most common colours of RGBA [pixels], in coarse buckets,
/// skipping near-greys when there is colour, and the second at least a
/// little different from the first. Null for an empty image.
(Color, Color)? mainColors(Uint8List pixels) {
  final counts = <int, int>{};
  final sums = <int, List<int>>{};
  for (var i = 0; i + 3 < pixels.length; i += 4) {
    if (pixels[i + 3] < 128) continue;
    final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
    final key = (r >> 5) << 6 | (g >> 5) << 3 | (b >> 5);
    counts[key] = (counts[key] ?? 0) + 1;
    final s = sums.putIfAbsent(key, () => [0, 0, 0]);
    s[0] += r;
    s[1] += g;
    s[2] += b;
  }
  if (counts.isEmpty) return null;
  Color avg(int key) {
    final s = sums[key]!, n = counts[key]!;
    return Color.fromARGB(255, s[0] ~/ n, s[1] ~/ n, s[2] ~/ n);
  }

  double chroma(Color c) {
    final m = [c.r, c.g, c.b];
    return m.reduce((a, b) => a > b ? a : b) - m.reduce((a, b) => a < b ? a : b);
  }

  final ranked = counts.keys.toList()
    ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  final colourful = ranked.where((k) => chroma(avg(k)) > 0.15).toList();
  final pool = colourful.isNotEmpty ? colourful : ranked;
  final first = avg(pool.first);
  double dist(Color a, Color b) =>
      (a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs();
  final second = pool.skip(1).map(avg).firstWhere((c) => dist(c, first) > 0.25,
      orElse: () => ranked.length > 1 ? avg(ranked[1]) : first);
  return (first, second);
}
