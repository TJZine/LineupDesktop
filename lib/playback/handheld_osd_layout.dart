part of 'player_view.dart';

Widget _overlayWithBadge(
  _PlayerInsets insets, {
  required bool handheld,
  required Widget overlay,
  required Widget badge,
}) {
  if (!handheld) {
    return Stack(
      fit: StackFit.expand,
      children: [
        overlay,
        Positioned(top: insets.top, right: insets.right, child: badge),
      ],
    );
  }
  return _HandheldLayers(insets, overlay, badge);
}

// AnimatedSwitcher may be sliding several presentations at once. Each
// heading follows the same curved animation as its own SlideTransition.
class _HandheldOsdMotion extends InheritedWidget {
  const _HandheldOsdMotion({
    required this.animation,
    required this.steps,
    required super.child,
  });
  final _ChannelStepPresentation? steps;
  final Animation<Offset> animation;
  static _HandheldOsdMotion of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HandheldOsdMotion>()!;
  @override
  bool updateShouldNotify(_HandheldOsdMotion oldWidget) =>
      animation != oldWidget.animation || steps != oldWidget.steps;
}

class _HandheldLayers extends MultiChildRenderObjectWidget {
  _HandheldLayers(this.insets, Widget overlay, Widget badge)
    : super(children: [overlay, badge]);
  final _PlayerInsets insets;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHandheldLayers(insets);
  @override
  void updateRenderObject(BuildContext context, _RenderHandheldLayers box) {
    box.insets = insets;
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
  _RenderHandheldLayers(this.insets);
  _PlayerInsets insets;
  Rect bounds = Rect.zero;
  final headings = <_RenderOsdHeading>{};

  @override
  void performLayout() {
    size = constraints.biggest;
    final badge = lastChild!;
    Offset origin() =>
        Offset(size.width - insets.right - badge.size.width, insets.top);
    // First offer the heading the space around the ordinary badge. Only
    // a title sharing its band can ask for a narrower badge on this pass.
    badge.layout(BoxConstraints.loose(size), parentUsesSize: true);
    bounds = origin() & badge.size;
    // Leave the constraint loose so the heading and badge resolve in
    // the same layout pass when the controls or timing change height.
    firstChild!.layout(BoxConstraints.loose(size), parentUsesSize: true);
    // A retiring heading still owns space even after the Player rebuilds.
    // Keep the cap until the title clears the badge. Ease back to the
    // natural width as the title travels the rest of the way offscreen.
    var limit = badge.size.width;
    for (final heading in headings) {
      final cap = heading.sharedWidth;
      if (cap == null || cap >= limit) continue;
      // SlideTransition moves the full viewport. Even a scrolled title
      // cannot be higher than the moving top edge of its panel.
      final top = heading._motion.value.dy * size.height;
      final free =
          (top - bounds.bottom) / math.max(1.0, size.height - bounds.bottom);
      limit = math.min(
        limit,
        cap + (badge.size.width - cap) * free.clamp(0.0, 1.0),
      );
    }
    if (limit < badge.size.width) {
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
    required this.motion,
  }) : super(children: [heading, rest]);
  final double available;
  final EdgeInsets padding;
  final Animation<Offset> motion;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderOsdHeading(
    available,
    padding,
    context.findAncestorRenderObjectOfType<_RenderHandheldLayers>()!,
    motion,
  );
  @override
  void updateRenderObject(BuildContext context, _RenderOsdHeading box) {
    box.motion = motion;
    box.available = available;
    box.padding = padding;
    box.markNeedsLayout();
  }
}

class _RenderOsdHeading extends _RenderOsdPair {
  _RenderOsdHeading(this.available, this.padding, this.layers, this._motion);
  double available;
  EdgeInsets padding;
  final _RenderHandheldLayers layers;
  double? sharedWidth;
  Animation<Offset> _motion;
  set motion(Animation<Offset> value) {
    if (_motion == value) return;
    if (attached) _motion.removeListener(layers.markNeedsLayout);
    _motion = value;
    if (attached) _motion.addListener(layers.markNeedsLayout);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    layers.headings.add(this);
    _motion.addListener(layers.markNeedsLayout);
  }

  @override
  void detach() {
    _motion.removeListener(layers.markNeedsLayout);
    layers.headings.remove(this);
    super.detach();
  }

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
    final below = free - padding.bottom - layers.bounds.bottom;
    final besideBadge = math.max(
      0.0,
      layers.bounds.left - layers.insets.left - _HeadingConstraints.gap,
    );
    heading.layout(
      _HeadingConstraints(width, room, below, besideBadge),
      parentUsesSize: true,
    );
    sharedWidth =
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
