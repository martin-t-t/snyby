import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// [image] decoded once at the size that just covers a box of [width] by
/// [height] pixels of the screen. A `cacheWidth` alone gives the box's
/// width: a picture a little flatter than the box is then too short, and
/// stretching it back blurs it.
class FillImage extends ImageProvider<FillImageKey> {
  const FillImage(this.image, {required this.width, required this.height});

  final ImageProvider<Object> image;
  final int width;
  final int height;

  @override
  Future<FillImageKey> obtainKey(ImageConfiguration configuration) =>
      // At once when the picture's own key is, as from the memory cache.
      image
          .obtainKey(configuration)
          .then((k) => FillImageKey(k, width, height));

  @override
  ImageStreamCompleter loadImage(
      FillImageKey key, ImageDecoderCallback decode) {
    final completer = image.loadImage(
      key.image,
      (buffer, {ui.TargetImageSizeCallback? getTargetSize}) => decode(buffer,
          getTargetSize: (w, h) => fillSize(w, h, key.width, key.height)),
    );
    // A picture that failed is asked for again next time.
    completer.addEphemeralErrorListener((_, _) => scheduleMicrotask(
        () => PaintingBinding.instance.imageCache.evict(key)));
    return completer;
  }
}

/// The size to decode a [w] by [h] picture at to cover [boxW] by [boxH]:
/// one side is the box's, the other a whole number of pixels past it on
/// each side, so it is drawn pixel for pixel. Never larger than it is.
ui.TargetImageSize fillSize(int w, int h, int boxW, int boxH) {
  final scale = math.max(boxW / w, boxH / h);
  if (scale >= 1) return ui.TargetImageSize(width: w, height: h);
  int side(int full, int box) {
    final n = math.max(box, (full * scale).round());
    return (n - box).isOdd ? n + 1 : n;
  }

  return ui.TargetImageSize(width: side(w, boxW), height: side(h, boxH));
}

/// The picture and the box it is decoded for.
class FillImageKey {
  const FillImageKey(this.image, this.width, this.height);
  final Object image;
  final int width;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is FillImageKey &&
      other.image == image &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(image, width, height);
}
