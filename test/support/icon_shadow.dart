import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:lineup_desktop/guide/video_icon.dart';
import 'package:material_ui/material_ui.dart';

const _scale = 3;
const _margin = 40;

/// The icon of [button] and the color its button gives it.
({VideoIcon icon, Color color}) videoIconOf(
  WidgetTester tester,
  Finder button,
) {
  final icon = find.descendant(of: button, matching: find.byType(VideoIcon));
  final glyph = tester.widget<RichText>(
    find.descendant(of: icon, matching: find.byType(RichText)).last,
  );
  return (
    icon: tester.widget<VideoIcon>(icon),
    color: glyph.text.style!.color!,
  );
}

/// Draws an icon over pure white and measures the pixels: the lowest contrast
/// between the icon and what is right beside its edge, and how far the shadow
/// reaches past the icon's box. This replaces the widget tree.
Future<({double contrast, double reach})> measureOverWhite(
  WidgetTester tester,
  ({VideoIcon icon, Color color}) drawnIcon,
) async {
  final side = drawnIcon.icon.size.round();
  final extent = (side + 2 * _margin) * _scale;
  Future<Uint8List> draw(Widget icon, Color color) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(_margin + 0.0),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: IconTheme(
                  data: IconThemeData(color: color),
                  child: icon,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final bytes = await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: _scale + 0.0);
      final data = await image.toByteData();
      expect(image.width, extent);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }

  final drawn = await draw(drawnIcon.icon, drawnIcon.color);
  final mask = await draw(
    Icon(drawnIcon.icon.icon, size: drawnIcon.icon.size),
    Colors.black,
  );
  double luminance(int at) => Color.fromARGB(
    255,
    drawn[at],
    drawn[at + 1],
    drawn[at + 2],
  ).computeLuminance();
  bool besideIcon(int x, int y) {
    // One unit around the icon's edge.
    for (var dy = -_scale; dy <= _scale; dy++) {
      for (var dx = -_scale; dx <= _scale; dx++) {
        if (dx * dx + dy * dy <= _scale * _scale &&
            mask[4 * ((y + dy) * extent + x + dx)] == 0) {
          return true;
        }
      }
    }
    return false;
  }

  var ink = double.infinity;
  var ground = 0.0;
  var reach = 0;
  const start = _margin * _scale;
  final end = start + side * _scale;
  for (var y = _scale; y < extent - _scale; y++) {
    for (var x = _scale; x < extent - _scale; x++) {
      final at = 4 * (y * extent + x);
      if (drawn[at] < 254) {
        for (final past in [start - x, start - y, x + 1 - end, y + 1 - end]) {
          reach = math.max(reach, past);
        }
      }
      if (mask[at] == 0) {
        ink = math.min(ink, luminance(at));
      } else if (mask[at] == 255 && besideIcon(x, y)) {
        ground = math.max(ground, luminance(at));
      }
    }
  }
  return (contrast: (ink + .05) / (ground + .05), reach: reach / _scale);
}
