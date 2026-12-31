import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/ui/widgets/fill_image.dart';

/// A 460 x 656 picture, as AniList's covers, of fine horizontal lines.
Future<Uint8List> _cover() async {
  final r = ui.PictureRecorder();
  final c = Canvas(r)
    ..drawRect(const Rect.fromLTWH(0, 0, 460, 656),
        Paint()..color = const Color(0xFFFFFFFF));
  final ink = Paint()..color = const Color(0xFF000000);
  for (var y = 0.0; y < 656; y += 20) {
    c.drawRect(Rect.fromLTWH(0, y, 460, 10), ink);
  }
  final i = await r.endRecording().toImage(460, 656);
  return (await i.toByteData(format: ui.ImageByteFormat.png))!
      .buffer
      .asUint8List();
}

void main() {
  test('covers the box, in whole pixels on each side', () {
    (int, int) of(int w, int h, int bw, int bh) {
      final s = fillSize(w, h, bw, bh);
      return (s.width!, s.height!);
    }

    expect(of(460, 656, 92, 138), (98, 138));
    expect(of(460, 650, 92, 138), (98, 138));
    expect(of(460, 800, 92, 138), (92, 160));
    // Smaller than its box: as it is.
    expect(of(80, 100, 92, 138), (80, 100));
    expect(of(92, 138, 92, 138), (92, 138));
  });

  testWidgets('a cover keeps its lines, where cacheWidth blurs them',
      (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(92, 138);
    addTearDown(tester.view.reset);
    final bytes = (await tester.runAsync(_cover))!;

    /// How crisp the picture on screen is: the steps between neighbouring
    /// rows, squared, as a blurred edge is several smaller steps.
    Future<double> crispness(ImageProvider<Object> image) async {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
          key: key,
          child: Image(
              image: image, width: 92, height: 138, fit: BoxFit.cover)));
      await tester.runAsync(
          () => precacheImage(image, tester.element(find.byType(Image))));
      await tester.pumpAndSettle();
      final data = (await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final shot = await b.toImage();
        return shot.toByteData();
      }))!;
      var sum = 0;
      for (var y = 10; y < 128; y++) {
        final step = data.getUint8((y * 92 + 46) * 4) -
            data.getUint8(((y - 1) * 92 + 46) * 4);
        sum += step * step;
      }
      return sum / 118;
    }

    final before =
        await crispness(ResizeImage(MemoryImage(bytes), width: 92));
    final after = await crispness(
        FillImage(MemoryImage(bytes), width: 92, height: 138));
    printOnFailure('cacheWidth $before, FillImage $after');
    expect(after, greaterThan(before * 1.1));
  });
}
