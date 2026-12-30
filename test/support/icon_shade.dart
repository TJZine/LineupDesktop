import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/guide/video_icon_shade.dart';
import 'package:material_ui/material_ui.dart';

Finder _shadeOf(Finder button) {
  final shade = find.byType(VideoIconShade);
  final around = find.ancestor(of: button, matching: shade);
  return around.evaluate().isEmpty
      ? find.descendant(of: button, matching: shade)
      : around;
}

/// The painter behind the icon button at [button], or null where it has none.
CustomPainter? iconShade(WidgetTester tester, Finder button) => tester
    .widget<CustomPaint>(
      find
          .descendant(of: _shadeOf(button), matching: find.byType(CustomPaint))
          .first,
    )
    .painter;

/// The lowest contrast between the drawn icon color and its shade over a pure
/// white picture, anywhere the icon can have ink.
Future<double> iconContrastOverWhite(WidgetTester tester, Finder button) async {
  final glyph = tester.widget<RichText>(
    find.descendant(
      of: find.descendant(of: button, matching: find.byType(Icon)),
      matching: find.byType(RichText),
    ),
  );
  final icon = glyph.text.style!.color!;
  final painter = iconShade(tester, button);
  const extent = 80;
  const inkRadius = 16;
  final pixels = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
    painter?.paint(canvas, const Size.square(80));
    final image = await recorder.endRecording().toImage(extent, extent);
    final data = await image.toByteData();
    image.dispose();
    return data!;
  });
  var lowest = double.infinity;
  for (var y = 0; y < extent; y++) {
    for (var x = 0; x < extent; x++) {
      final dx = x - extent / 2, dy = y - extent / 2;
      if (dx * dx + dy * dy > inkRadius * inkRadius) continue;
      final at = 4 * (y * extent + x);
      final ground = Color.fromARGB(
        255,
        pixels!.getUint8(at),
        pixels.getUint8(at + 1),
        pixels.getUint8(at + 2),
      );
      final a = icon.computeLuminance() + .05;
      final b = ground.computeLuminance() + .05;
      final contrast = a > b ? a / b : b / a;
      if (contrast < lowest) lowest = contrast;
    }
  }
  return lowest;
}

/// Where the shade of the icon button at [button] is drawn, in the view.
Future<Rect> iconShadeBounds(WidgetTester tester, Finder button) async {
  const margin = 80;
  final box = tester.renderObject<RenderBox>(_shadeOf(button));
  final size = box.size;
  final width = size.width.ceil() + 2 * margin;
  final height = size.height.ceil() + 2 * margin;
  final painter = iconShade(tester, button)!;
  final data = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(
      Canvas(recorder)..translate(margin.toDouble(), margin.toDouble()),
      size,
    );
    final image = await recorder.endRecording().toImage(width, height);
    final bytes = await image.toByteData();
    image.dispose();
    return bytes!;
  });
  var ink = Rect.zero;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (data!.getUint8(4 * (y * width + x) + 3) == 0) continue;
      final pixel = Rect.fromLTWH(
        x.toDouble() - margin,
        y.toDouble() - margin,
        1,
        1,
      );
      ink = ink.isEmpty ? pixel : ink.expandToInclude(pixel);
    }
  }
  return MatrixUtils.transformRect(box.getTransformTo(null), ink);
}
