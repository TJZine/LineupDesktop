import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'lineup_focus.dart';

/// Marks the bottom of a vertical viewport while more content is available.
class LineupScrollEdgeFade extends StatefulWidget {
  const LineupScrollEdgeFade.overlay({
    required this.height,
    required Color color,
    required this.child,
    super.key,
  }) : _overlayColor = color;

  const LineupScrollEdgeFade.mask({
    required this.height,
    required this.child,
    super.key,
  }) : _overlayColor = null;

  final double height;
  final Widget child;
  final Color? _overlayColor;

  /// Space for the enclosing viewport's fade, including high-contrast bypass.
  static double clearanceOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_ScrollEdgeClearance>()
          ?.height ??
      0;

  @override
  State<LineupScrollEdgeFade> createState() => _LineupScrollEdgeFadeState();
}

class _LineupScrollEdgeFadeState extends State<LineupScrollEdgeFade> {
  bool _hasMoreBelow = false;

  bool _updateExtent(Notification notification) {
    if (notification is SizeChangedLayoutNotification) {
      final focus = FocusManager.instance.primaryFocus;
      if (focus != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && focus.hasPrimaryFocus) _clearResizedEdge(focus);
        });
      }
    }
    final metrics = switch (notification) {
      ScrollNotification(depth: 0, :final metrics) => metrics,
      ScrollMetricsNotification(depth: 0, :final metrics) => metrics,
      _ => null,
    };
    if (metrics != null && metrics.axisDirection == AxisDirection.down) {
      final hasMoreBelow = metrics.extentAfter > 0;
      // IME resize can start a ballistic scroll during viewport layout.
      // The subsequent metrics notification carries the final dimensions.
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        return false;
      }
      if (hasMoreBelow != _hasMoreBelow) {
        setState(() => _hasMoreBelow = hasMoreBelow);
      }
    }
    return false;
  }

  // Only a viewport resize can request this correction. Scroll notifications
  // update the paint alone, so a deliberate scroll never snaps back to focus.
  void _clearResizedEdge(FocusNode focus) {
    final target = focus.context;
    if (target == null ||
        !target.mounted ||
        target.findAncestorStateOfType<_LineupScrollEdgeFadeState>() != this ||
        // Pointer use hides focus paint on every profile; don't scroll to it.
        !LineupFocusScope.visible(context)) {
      return;
    }
    final height = LineupScrollEdgeFade.clearanceOf(target);
    final scrollable = Scrollable.maybeOf(target, axis: Axis.vertical);
    if (height <= 0 ||
        scrollable == null ||
        scrollable.position.extentAfter <= 0 ||
        // Never redirect a scroll that is already moving.
        scrollable.position.isScrollingNotifier.value) {
      return;
    }
    // A TV switch can be fully visible while the filled row around it is not.
    BuildContext paintedTarget = target;
    target.visitAncestorElements((ancestor) {
      if (ancestor.widget is LineupScrollEdgeFade) return false;
      if (ancestor.widget case LineupFocusFrame(focused: true)) {
        paintedTarget = ancestor;
      }
      return true;
    });
    final box = paintedTarget.findRenderObject();
    final viewport = context.findRenderObject();
    if (box is! RenderBox ||
        viewport is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        !viewport.hasSize) {
      return;
    }
    final frame = LineupTheme.of(context).largeFocusIndicators
        ? LineupFocusFrame.contentClearance
        : 0.0;
    final bounds = (Offset.zero & box.size).inflate(frame);
    final edge = Rect.fromLTWH(
      0,
      viewport.size.height - height,
      viewport.size.width,
      height,
    );
    if (MatrixUtils.transformRect(
      box.getTransformTo(viewport),
      bounds,
    ).overlaps(edge)) {
      box.showOnScreen(
        rect: bounds.expandToInclude(bounds.translate(0, height)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.highContrastOf(context) ? 0.0 : widget.height;
    final showFade = height > 0 && _hasMoreBelow;
    final content = SizeChangedLayoutNotifier(
      child: _ScrollEdgeClearance(height: height, child: widget.child),
    );
    final color = widget._overlayColor;
    return NotificationListener<Notification>(
      onNotification: _updateExtent,
      child: color == null
          ? _ScrollEdgeMask(
              enabled: showFade,
              shaderCallback: (bounds) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [Colors.white, Colors.transparent],
                stops: [(1 - height / bounds.height).clamp(0, 1), 1],
              ).createShader(bounds),
              child: content,
            )
          : Stack(
              fit: StackFit.passthrough,
              children: [
                content,
                if (showFade)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: height,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [color.withValues(alpha: 0), color],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ScrollEdgeClearance extends InheritedWidget {
  const _ScrollEdgeClearance({required this.height, required super.child});

  final double height;

  @override
  bool updateShouldNotify(_ScrollEdgeClearance oldWidget) =>
      height != oldWidget.height;
}

/// Keep the viewport mounted when bypassing the mask so scroll and focus
/// survive crossing the end of the list or changing contrast preferences.
class _ScrollEdgeMask extends ShaderMask {
  const _ScrollEdgeMask({
    required this.enabled,
    required super.shaderCallback,
    required super.child,
  }) : super(blendMode: BlendMode.dstIn);

  final bool enabled;

  @override
  _RenderScrollEdgeMask createRenderObject(BuildContext context) =>
      _RenderScrollEdgeMask(shaderCallback)..enabled = enabled;

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderScrollEdgeMask renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject.enabled = enabled;
  }
}

class _RenderScrollEdgeMask extends RenderShaderMask {
  _RenderScrollEdgeMask(ShaderCallback shaderCallback)
    : super(shaderCallback: shaderCallback, blendMode: BlendMode.dstIn);

  bool _enabled = false;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _enabled && super.alwaysNeedsCompositing;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_enabled) {
      super.paint(context, offset);
    } else {
      layer = null;
      if (child case final viewport?) context.paintChild(viewport, offset);
    }
  }
}
