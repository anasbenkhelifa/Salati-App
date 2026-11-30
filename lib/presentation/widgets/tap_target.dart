import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Grows the *touch* and *accessibility* target of a small control to at
/// least [minSize] (48dp by default, the Material/Android minimum) without
/// changing its layout size or look.
///
/// Taps landing in the invisible margin around [child] are delivered to it
/// (clamped onto its edge), and the semantics node reported to TalkBack /
/// Accessibility Scanner covers the enlarged area. The margin only works
/// where the parent has room to receive the pointer (hit tests never reach
/// outside an ancestor's bounds), so keep ~8dp of breathing space around
/// small controls.
///
/// Put the [Semantics] describing the control *inside* this widget: this
/// widget becomes the semantics boundary that carries it.
class TapTarget extends SingleChildRenderObjectWidget {
  final double minSize;

  const TapTarget({
    super.key,
    this.minSize = kMinInteractiveDimension,
    required Widget super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderTapTarget(minSize);

  @override
  void updateRenderObject(BuildContext context, RenderTapTarget renderObject) {
    renderObject.minSize = minSize;
  }
}

class RenderTapTarget extends RenderProxyBox {
  RenderTapTarget(this._minSize);

  double _minSize;
  set minSize(double value) {
    if (value == _minSize) return;
    _minSize = value;
    markNeedsSemanticsUpdate();
  }

  Rect get _targetRect {
    final dx = math.max(0.0, (_minSize - size.width) / 2);
    final dy = math.max(0.0, (_minSize - size.height) / 2);
    return Rect.fromLTRB(-dx, -dy, size.width + dx, size.height + dy);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_targetRect.contains(position)) return false;
    // Clamp onto the child so its own bounds check passes.
    final inside = Offset(
      position.dx.clamp(0.0, math.max(0.0, size.width - 0.01)),
      position.dy.clamp(0.0, math.max(0.0, size.height - 0.01)),
    );
    final child = this.child;
    if (child != null) {
      final hit = child.hitTest(result, position: inside);
      // In the margin, the clamped edge point may miss a round/transparent
      // visual; aim at its center instead.
      if (!hit && !(Offset.zero & size).contains(position)) {
        child.hitTest(result, position: size.center(Offset.zero));
      }
    }
    result.add(BoxHitTestEntry(this, inside));
    return true;
  }

  @override
  Rect get semanticBounds => _targetRect;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isSemanticBoundary = true;
  }
}
