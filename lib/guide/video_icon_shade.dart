import 'package:material_ui/material_ui.dart';

/// A soft dark shade behind a bare icon button that lies over the picture, so
/// that a bright scene can't erase the icon. It is only paint: the button keeps
/// its size, touches and semantics.
class VideoIconShade extends StatelessWidget {
  const VideoIconShade({required this.room, required this.child, super.key});

  static const radius = 48.0;

  /// The [room] on a side where the picture goes on past the shade.
  static const open = radius;

  /// The room between the button and the near edges of the picture, where the
  /// shade is clipped. Null where the button isn't over the picture: the same
  /// button can leave it, stays mounted and keeps its focus.
  final EdgeInsets? room;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: switch (room) {
      final room? => _VideoIconShadePainter(room),
      null => null,
    },
    child: child,
  );
}

class _VideoIconShadePainter extends CustomPainter {
  const _VideoIconShadePainter(this.room);

  final EdgeInsets room;

  // Even behind the icon's corners, then fading out without a visible edge.
  static const _shade = RadialGradient(
    colors: [
      Color(0xB3000000),
      Color(0xAD000000),
      Color(0x85000000),
      Color(0x47000000),
      Color(0x1A000000),
      Color(0x00000000),
    ],
    stops: [0, .34, .48, .66, .83, 1],
  );

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: VideoIconShade.radius,
    );
    canvas.drawRect(
      circle.intersect(room.inflateRect(Offset.zero & size)),
      Paint()..shader = _shade.createShader(circle),
    );
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_VideoIconShadePainter oldDelegate) =>
      room != oldDelegate.room;
}
