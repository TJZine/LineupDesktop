import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'handheld_text.dart';
import 'lineup_canvas.dart';

/// The sheet owner supplies any dismissal action and trailing control.
class HandheldSheetHeader extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    final roles = LineupTheme.of(context);
    final heading = Align(
      alignment: Alignment.centerLeft,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: HandheldWordText(
          title,
          style: LineupTypography.title(
            24,
            90,
          ).copyWith(color: roles.primaryText),
          maxLines: 2,
        ),
      ),
    );
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 18, bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: handleHeight,
            child: Center(
              child: SizedBox(
                width: 36,
                height: 4,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: roles.mutedText,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ),
          ),
          if (trailing case final control?)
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
    final dismiss = onDragDown;
    if (dismiss == null) return content;
    var distance = 0.0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      excludeFromSemantics: true,
      onVerticalDragStart: (_) => distance = 0,
      onVerticalDragUpdate: (details) => distance += details.delta.dy,
      onVerticalDragEnd: (details) {
        if (distance > 0 || details.velocity.pixelsPerSecond.dy > 0) dismiss();
      },
      child: content,
    );
  }
}

/// Visuals only. The owner supplies semantics, focus and activation.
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
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: extent),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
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
                        fontSize: 15,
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
