import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'lineup_focus.dart';
import 'lineup_scroll_edge_fade.dart';

/// The lazy rows of a list or reorderable list, through its own viewport.
RenderSliverMultiBoxAdaptor? listRows(ScrollController controller) {
  if (controller.positions.length != 1) return null;
  RenderSliverMultiBoxAdaptor? rows;
  void visit(RenderObject node) {
    if (rows != null) return;
    if (node is RenderSliverMultiBoxAdaptor) {
      rows = node;
    } else {
      node.visitChildren(visit);
    }
  }

  final root = controller.position.context.notificationContext
      ?.findRenderObject();
  if (root != null) visit(root);
  return rows;
}

/// Follows a keyboard move in a vertical, variable-height reorderable list.
/// [index] is the moved row's index in the visible projection. [active] must
/// remain true only while this move still owns the list and focus.
Future<void> revealListRow({
  required ScrollController controller,
  required int index,
  required int itemCount,
  required bool Function() active,
  required FocusNode focusNode,
}) async {
  // A distant move can put the destination outside the lazy list's cache.
  // Seek by a viewport at a time, then use the actual row bounds. An arrow
  // normally stays within the cache and needs just this frame's layout.
  final owner = FocusManager.instance.primaryFocus;
  for (var attempt = 0; attempt <= itemCount; attempt++) {
    await WidgetsBinding.instance.endOfFrame;
    if (!active()) return;
    // A disappearing button or a closing dialog can leave focus on the route
    // scope. A new control reached while seeking owns it from then on.
    final current = FocusManager.instance.primaryFocus;
    if (current != null &&
        current is! FocusScopeNode &&
        current != owner &&
        !focusNode.hasFocus) {
      return;
    }
    final rows = listRows(controller);
    if (rows == null || rows.firstChild == null) return;
    final position = controller.position;
    final first = rows.firstChild!;
    for (var row = rows.firstChild; row != null; row = rows.childAfter(row)) {
      if (rows.indexOf(row) != index) continue;
      final context = focusNode.context;
      if (context == null || !context.mounted || !focusNode.canRequestFocus) {
        return;
      }
      final viewport = RenderAbstractViewport.of(row);
      final frame = LineupTheme.of(context).largeFocusIndicators
          ? LineupFocusFrame.contentClearance
          : 0.0;
      final fade = LineupScrollEdgeFade.clearanceOf(context);
      final room = position.viewportDimension - row.size.height;
      final top = viewport.getOffsetToReveal(row, 0).offset;
      final target = room < frame * 2 + fade
          ? top
          : position.pixels.clamp(top - room + frame + fade, top - frame);
      final offset = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (offset != position.pixels) position.jumpTo(offset);
      focusNode.requestFocus();
      return;
    }

    final direction = index < rows.indexOf(first) ? -1 : 1;
    final next = (position.pixels + direction * position.viewportDimension)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (next == position.pixels) return;
    position.jumpTo(next);
  }
}
