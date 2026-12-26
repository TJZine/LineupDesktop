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
  return _HandheldLayers(layout, overlay, badge);
}

class _HandheldBadgeLayout {
  _HandheldBadgeLayout(this.insets);
  final _PlayerInsets insets;
  Rect bounds = Rect.zero;
  double? sharedWidth;
}

class _HandheldLayers extends MultiChildRenderObjectWidget {
  _HandheldLayers(this.layout, Widget overlay, Widget badge)
    : super(children: [overlay, badge]);
  final _HandheldBadgeLayout layout;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHandheldLayers(layout);
  @override
  void updateRenderObject(BuildContext context, _RenderHandheldLayers box) {
    box.badgeLayout = layout;
    box.markNeedsLayout();
  }
}

class _LayerData extends ContainerBoxParentData<RenderBox> {}

abstract class _RenderOsdPair extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LayerData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LayerData> {
  @override
  void setupParentData(RenderBox child) {
    child.parentData = _LayerData();
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class _RenderHandheldLayers extends _RenderOsdPair {
  _RenderHandheldLayers(this.badgeLayout);
  _HandheldBadgeLayout badgeLayout;

  @override
  void performLayout() {
    size = constraints.biggest;
    final badge = lastChild!;
    final insets = badgeLayout.insets;
    Offset origin() =>
        Offset(size.width - insets.right - badge.size.width, insets.top);
    // First offer the heading the space around the ordinary badge. Only
    // a title sharing its band can ask for a narrower badge on this pass.
    badge.layout(BoxConstraints.loose(size), parentUsesSize: true);
    badgeLayout.bounds = origin() & badge.size;
    // Leave the constraint loose so the heading and badge resolve in
    // the same layout pass when the controls or timing change height.
    firstChild!.layout(BoxConstraints.loose(size), parentUsesSize: true);
    final limit = badgeLayout.sharedWidth;
    if (limit != null && limit < badge.size.width) {
      badge.layout(
        BoxConstraints(maxWidth: limit, maxHeight: size.height),
        parentUsesSize: true,
      );
    }
    (badge.parentData! as _LayerData).offset = origin();
  }
}

class _HandheldOsdHeading extends MultiChildRenderObjectWidget {
  _HandheldOsdHeading({
    super.key,
    required Widget heading,
    required Widget rest,
    required this.available,
    required this.padding,
    required this.badgeLayout,
  }) : super(children: [heading, rest]);
  final double available;
  final EdgeInsets padding;
  final _HandheldBadgeLayout badgeLayout;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderOsdHeading(available, padding, badgeLayout);
  @override
  void updateRenderObject(BuildContext context, _RenderOsdHeading box) {
    box.badgeLayout = badgeLayout;
    box.available = available;
    box.padding = padding;
    box.markNeedsLayout();
  }
}

class _RenderOsdHeading extends _RenderOsdPair {
  _RenderOsdHeading(this.available, this.padding, this.badgeLayout);
  double available;
  EdgeInsets padding;
  _HandheldBadgeLayout badgeLayout;
  @override
  void performLayout() {
    final heading = firstChild!;
    final rest = lastChild!;
    rest.layout(constraints, parentUsesSize: true);
    final width = constraints.maxWidth;
    // Measure the actual controls and timing together. The seek lane and
    // labels can wrap independently of the actions above them.
    final free = available - rest.size.height;
    final room = math.max(0.0, free - padding.vertical);
    final below = free - padding.bottom - badgeLayout.bounds.bottom;
    final besideBadge = math.max(
      0.0,
      badgeLayout.bounds.left -
          badgeLayout.insets.left -
          _HeadingConstraints.gap,
    );
    heading.layout(
      _HeadingConstraints(width, room, below, besideBadge),
      parentUsesSize: true,
    );
    badgeLayout.sharedWidth =
        heading.size.height > below && heading.size.width > besideBadge
        ? width / 2
        : null;
    // Let the outer padding give way before scrolling any timing offscreen.
    final spare = (free - heading.size.height).clamp(0.0, padding.vertical);
    final top = padding.top * spare / padding.vertical;
    (heading.parentData! as _LayerData).offset = Offset(0, top);
    (rest.parentData! as _LayerData).offset = Offset(
      0,
      top + heading.size.height,
    );
    size = constraints.constrain(
      Size(width, spare + heading.size.height + rest.size.height),
    );
  }
}

// Heading content receives both unobstructed rectangles. Only the artwork
// scales. Text keeps its natural line height even in a scrollable short panel.
class _HeadingConstraints extends BoxConstraints {
  const _HeadingConstraints(double width, this.room, this.below, this.beside)
    : super(maxWidth: width);
  static const gap = 8.0;
  double get sharedTitleWidth => math.max(beside, maxWidth / 2 - gap);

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
