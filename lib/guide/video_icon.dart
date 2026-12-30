import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// An icon that can lie over the picture. There it has a dark shadow in its own
/// shape, so that a bright scene can't erase it.
///
/// [Icon.shadows] can't draw this: text shadows have no spread, and their blur
/// counts device pixels, so it would shrink on a sharper screen.
class VideoIcon extends StatelessWidget {
  const VideoIcon(
    this.icon, {
    required this.size,
    required this.overVideo,
    this.semanticLabel,
    super.key,
  });

  final IconData icon;
  final double size;
  final bool overVideo;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(icon, size: size, semanticLabel: semanticLabel);
    if (!overVideo) return glyph;
    return Stack(
      children: [
        // A soft part that fades out, then a tight one along the edge.
        _shadow(opacity: .65, blur: 6),
        _shadow(opacity: .6, blur: 2),
        glyph,
      ],
    );
  }

  Widget _shadow({required double opacity, required double blur}) =>
      ExcludeSemantics(
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.compose(
            outer: ui.ImageFilter.blur(
              sigmaX: blur,
              sigmaY: blur,
              tileMode: TileMode.decal,
            ),
            inner: ui.ImageFilter.dilate(radiusX: 3, radiusY: 3),
          ),
          child: Icon(
            icon,
            size: size,
            color: Colors.black.withValues(alpha: opacity),
          ),
        ),
      );
}
