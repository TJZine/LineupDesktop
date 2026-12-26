part of 'player_view.dart';

Widget _overlayWithBadge(
  _PlayerInsets insets,
  _HandheldBadgeLayout? layout, {
  required Widget overlay,
  required Widget badge,
}) {
  if (layout == null) {
    return Stack(
      fit: StackFit.expand,
      children: [
        overlay,
        Positioned(top: insets.top, right: insets.right, child: badge),
      ],
    );
  }
  return CustomMultiChildLayout(
    delegate: layout,
    children: [
      LayoutId(id: _OsdLayer.controls, child: overlay),
      LayoutId(id: _OsdLayer.badge, child: badge),
    ],
  );
}

enum _OsdLayer { controls, badge }

/// Measure the actual badge before laying out the controls underneath.
class _HandheldBadgeLayout extends MultiChildLayoutDelegate {
  _HandheldBadgeLayout(this.insets);
  final _PlayerInsets insets;
  Rect bounds = Rect.zero;
  @override
  void performLayout(Size size) {
    final badge = layoutChild(_OsdLayer.badge, BoxConstraints.loose(size));
    final origin = Offset(size.width - insets.right - badge.width, insets.top);
    bounds = origin & badge;
    positionChild(_OsdLayer.badge, origin);
    layoutChild(_OsdLayer.controls, BoxConstraints.tight(size));
    positionChild(_OsdLayer.controls, Offset.zero);
  }

  @override
  bool shouldRelayout(_HandheldBadgeLayout oldDelegate) => true;
}

class _HandheldOsdHeading extends MultiChildRenderObjectWidget {
  _HandheldOsdHeading({
    super.key,
    required Widget heading,
    required Widget rest,
    required this.available,
    required this.belowBadge,
    required this.besideBadge,
  }) : super(children: [heading, rest]);
  final double available;
  final double belowBadge;
  final double besideBadge;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderOsdHeading(available, belowBadge, besideBadge);
  @override
  void updateRenderObject(BuildContext context, _RenderOsdHeading box) {
    box.available = available;
    box.belowBadge = belowBadge;
    box.besideBadge = besideBadge;
    box.markNeedsLayout();
  }
}

class _HeadingData extends ContainerBoxParentData<RenderBox> {}

class _RenderOsdHeading extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeadingData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeadingData> {
  _RenderOsdHeading(this.available, this.belowBadge, this.besideBadge);
  double available;
  double belowBadge;
  double besideBadge;
  @override
  void setupParentData(RenderBox child) {
    child.parentData = _HeadingData();
  }

  @override
  void performLayout() {
    final heading = firstChild!;
    final rest = lastChild!;
    rest.layout(constraints, parentUsesSize: true);
    final width = constraints.maxWidth;
    // The wrapped controls decide the height available to the heading.
    // A logo must also leave the whole timing lane visible.
    final room = math.max(0.0, available - rest.size.height);
    final below = belowBadge - rest.size.height;
    heading.layout(
      _HeadingConstraints(width, room, below, besideBadge),
      parentUsesSize: true,
    );
    (rest.parentData! as _HeadingData).offset = Offset(0, heading.size.height);
    size = constraints.constrain(
      Size(width, heading.size.height + rest.size.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

// Heading content receives both unobstructed rectangles. Only the artwork
// scales. Text keeps its natural line height even in a scrollable short panel.
class _HeadingConstraints extends BoxConstraints {
  const _HeadingConstraints(double width, this.room, this.below, this.beside)
    : super(maxWidth: width);
  final double room;
  final double below;
  final double beside;
  @override
  bool operator ==(Object other) =>
      other is _HeadingConstraints &&
      other.maxWidth == maxWidth &&
      other.room == room &&
      other.below == below &&
      other.beside == beside;
  @override
  int get hashCode => Object.hash(maxWidth, room, below, beside);
}
