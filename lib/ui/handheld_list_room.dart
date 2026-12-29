import 'dart:math' as math;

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
