import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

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
    final metrics = switch (notification) {
      ScrollNotification(depth: 0, :final metrics) => metrics,
      ScrollMetricsNotification(depth: 0, :final metrics) => metrics,
      _ => null,
    };
    if (metrics != null && metrics.axisDirection == AxisDirection.down) {
      final hasMoreBelow = metrics.extentAfter > 0;
      if (hasMoreBelow != _hasMoreBelow) {
        setState(() => _hasMoreBelow = hasMoreBelow);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.highContrastOf(context) ? 0.0 : widget.height;
    final showFade = height > 0 && _hasMoreBelow;
    final content = _ScrollEdgeClearance(height: height, child: widget.child);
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
