import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lays out [child] for its size only. It is never painted, focused, hit or
/// read. Unlike [Offstage], it takes the child's size.
class LineupUnseen extends StatelessWidget {
  const LineupUnseen({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Unseen(
    child: ExcludeFocus(child: TickerMode(enabled: false, child: child)),
  );
}

class _Unseen extends SingleChildRenderObjectWidget {
  const _Unseen({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderUnseen();

  @override
  SingleChildRenderObjectElement createElement() => _UnseenElement(this);
}

class _UnseenElement extends SingleChildRenderObjectElement {
  _UnseenElement(super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {}
}

class _RenderUnseen extends RenderProxyBox {
  @override
  void paint(PaintingContext context, Offset offset) {}

  @override
  bool paintsChild(RenderBox child) => false;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {}
}
