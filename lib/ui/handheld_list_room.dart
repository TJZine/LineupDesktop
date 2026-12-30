import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'lineup_canvas.dart';
import 'text_measure.dart';

/// Allocates the space left after safe areas, shell chrome and fixed actions.
/// Heights include any gaps that travel with the corresponding control.
class HandheldListRoom {
  const HandheldListRoom._({
    required this.searchHeight,
    required this.searchOnly,
    required this.pinPageBar,
    required this.pinChips,
    required this.pinOverview,
  });

  final double searchHeight;
  final bool searchOnly;
  final bool pinPageBar;
  final bool pinChips;
  final bool pinOverview;

  static double searchFieldHeight(BuildContext context) {
    final line = TextMeasure.preferredLineHeight(
      text: '',
      style: LineupTypography.body,
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    );
    final padding = Theme.of(context).inputDecorationTheme.contentPadding;
    return math.max(56, line + (padding?.vertical ?? 32));
  }

  factory HandheldListRoom.resolve(
    BuildContext context, {
    required double availableHeight,
    double searchHeight = 0,
    double pageBarHeight = 0,
    double chipsHeight = 0,
    double overviewHeight = 0,
  }) {
    final minimum = LineupCanvas.minimumTouchExtentOf(context);
    final search = searchHeight > 0 ? math.max(minimum, searchHeight) : 0.0;
    final budget = availableHeight - minimum;
    final searchOnly = search > 0 && budget < search;
    final bar = search + pageBarHeight;
    final chips = bar + chipsHeight;
    return HandheldListRoom._(
      searchHeight: searchOnly
          ? math.min(availableHeight, math.max(minimum, budget))
          : search,
      searchOnly: searchOnly,
      pinPageBar: bar <= budget,
      pinChips: chips <= budget,
      pinOverview: chips + overviewHeight <= budget,
    );
  }
}

/// Marks where a list's rows begin below controls that come and go. A change
/// above the rows corrects the scroll offset in the same layout. Rows already
/// under the pinned header stay where they are. Otherwise the first row stays in
/// sight, and controls that come back are in sight again.
class HandheldRowsOrigin extends LeafRenderObjectWidget {
  const HandheldRowsOrigin({
    required this.pinnedExtent,
    this.keepAligned = false,
    super.key,
  });

  /// Height of the header pinned over the rows, or zero.
  final double pinnedExtent;

  /// Whether rows that begin right at the top also stay there, as after a jump
  /// to them. The controls above then come back out of sight.
  final bool keepAligned;

  /// Brings the first row back under the pinned controls. Controls that scroll
  /// with the rows and are already in sight stay there.
  static void reveal(GlobalKey origin, ScrollController scroll) {
    final sliver = origin.currentContext?.findRenderObject();
    if (sliver is! _RenderRowsOrigin || !scroll.hasClients) return;
    final first = sliver._origin;
    if (first != null && scroll.offset > first) scroll.jumpTo(first);
  }

  @override
  RenderSliver createRenderObject(BuildContext context) =>
      _RenderRowsOrigin(pinnedExtent, keepAligned);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderSliver renderObject,
  ) => (renderObject as _RenderRowsOrigin)
    ..pinnedExtent = pinnedExtent
    ..keepAligned = keepAligned;
}

class _RenderRowsOrigin extends RenderSliver {
  _RenderRowsOrigin(this._pinnedExtent, this.keepAligned);

  // Read only when the origin moves, which already lays this out again.
  bool keepAligned;

  double _pinnedExtent;
  set pinnedExtent(double value) {
    if (_pinnedExtent == value) return;
    _pinnedExtent = value;
    markNeedsLayout();
  }

  // Where the first row stood below the pinned header at offset zero.
  double? _origin;

  @override
  void performLayout() {
    final previous = _origin;
    final origin = constraints.precedingScrollExtent - _pinnedExtent;
    _origin = origin;
    geometry = SliverGeometry.zero;
    if (previous == null || (origin - previous).abs() < .01) return;
    final pixels = (parent! as RenderViewport).offset.pixels;
    final target = pixels > previous + (keepAligned ? -.5 : .5)
        ? pixels + origin - previous
        : math.min(pixels, origin);
    if ((target - pixels).abs() < .01) return;
    geometry = SliverGeometry(scrollOffsetCorrection: target - pixels);
  }
}
