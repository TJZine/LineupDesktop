import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'handheld_text.dart';
import 'lineup_canvas.dart';
import 'lineup_controls.dart' show LineupRowSurface;

/// Edge of the title, labels and checks.
const handheldSheetInset = 22.0;

/// The mark at the top of a sheet that a drag can close.
class HandheldSheetHandle extends StatelessWidget {
  const HandheldSheetHandle({super.key});

  static Color colorOf(BuildContext context) =>
      LineupTheme.of(context).mutedText;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: HandheldSheetHeader.handleHeight,
    child: Center(
      child: SizedBox(
        width: 36,
        height: 4,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: colorOf(context),
            shape: const StadiumBorder(),
          ),
        ),
      ),
    ),
  );
}

/// The sheet owner supplies any dismissal action and trailing control.
class HandheldSheetHeader extends StatefulWidget {
  const HandheldSheetHeader({
    required this.title,
    this.trailing,
    this.onDragDown,
    super.key,
  });

  final String title;
  final Widget? trailing;
  final VoidCallback? onDragDown;

  static const handleHeight = 43.0;
  static const bottomPadding = 8.0;

  /// Horizontal padding for a trailing text button. Its label then ends where
  /// the checks of the rows end.
  static const trailingInset = 14.0;

  @override
  State<HandheldSheetHeader> createState() => _HandheldSheetHeaderState();
}

class _HandheldSheetHeaderState extends State<HandheldSheetHeader> {
  // A rebuild during a drag replaces its callbacks but not the gesture.
  double _distance = 0;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final heading = Align(
      alignment: Alignment.centerLeft,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: HandheldWordText(
          widget.title,
          style: LineupTypography.title(
            24,
            90,
          ).copyWith(color: roles.primaryText),
          maxLines: 2,
        ),
      ),
    );
    final content = Padding(
      padding: EdgeInsets.fromLTRB(
        handheldSheetInset,
        0,
        widget.trailing == null
            ? 18
            : handheldSheetInset - HandheldSheetHeader.trailingInset,
        HandheldSheetHeader.bottomPadding,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const HandheldSheetHandle(),
          if (widget.trailing case final control?)
            Row(
              children: [
                Expanded(child: Semantics(header: true, child: heading)),
                control,
              ],
            )
          else
            Semantics(header: true, child: heading),
        ],
      ),
    );
    if (widget.onDragDown == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      excludeFromSemantics: true,
      onVerticalDragStart: (_) => _distance = 0,
      onVerticalDragUpdate: (details) => _distance += details.delta.dy,
      onVerticalDragCancel: () => _distance = 0,
      onVerticalDragEnd: (details) {
        final down = _distance > 0 || details.velocity.pixelsPerSecond.dy > 0;
        _distance = 0;
        if (down) widget.onDragDown?.call();
      },
      child: content,
    );
  }
}

/// Visuals only. The owner supplies semantics, focus and activation, and wraps
/// the row in a [LineupRowSurface], whose leading stripe is part of the inset.
class HandheldSheetRow extends StatelessWidget {
  const HandheldSheetRow({
    required this.label,
    this.detail,
    required this.selected,
    this.enabled = true,
    this.destructive = false,
    this.labelWidget,
    super.key,
  });

  final String label;
  final String? detail;
  final bool selected;
  final bool enabled;
  final bool destructive;
  final Widget? labelWidget;
  static const minimumHeight = 64.0;
  static const _detailSize = 15.0;

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final color = !enabled
        ? roles.mutedText
        : destructive
        ? Theme.of(context).colorScheme.error
        : roles.primaryText;
    final style = LineupTypography.control.copyWith(color: color);
    final extent = math.max(
      minimumHeight,
      LineupCanvas.minimumTouchExtentOf(context) + .001,
    );
    // Larger text fills the row, and the detail would touch the next label.
    final detailGap =
        detail != null &&
            MediaQuery.textScalerOf(context).scale(_detailSize) > _detailSize
        ? 8.0
        : 0.0;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: extent),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          handheldSheetInset - LineupRowSurface.selectionBorderWidth,
          detailGap,
          handheldSheetInset,
          detailGap,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (labelWidget case final custom?)
                    DefaultTextStyle.merge(style: style, child: custom)
                  else
                    HandheldWordText(label, style: style),
                  if (detail case final text?)
                    HandheldWordText(
                      text,
                      style: LineupTypography.small.copyWith(
                        color: enabled ? roles.secondaryText : roles.mutedText,
                        fontSize: _detailSize,
                      ),
                    ),
                ],
              ),
            ),
            if (selected) Icon(Icons.check, color: roles.progressFill),
          ],
        ),
      ),
    );
  }
}
