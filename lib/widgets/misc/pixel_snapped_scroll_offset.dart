import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// מצייר את תוכן הרשימה שבתוך [child] כאילו היסט הגלילה עוגל לפיקסל פיזי
/// שלם. המיקום עצמו נשאר מדויק, כך שגלילה איטית במשטח מגע לא נעצרת.
///
/// מנוע הציור מעגל כל שורת טקסט לפיקסל שלם. בהיסט שברי כל שורה מגיעה לפיקסל
/// הבא ברגע אחר, והרווח בין השורות "נושם" (issue #4278). הזזה אחת משותפת
/// לכל הרשימה שומרת לכל שורה את אותו עיגול, וכך כל השורות זזות יחד.
class PixelSnappedScrollOffset extends SingleChildRenderObjectWidget {
  const PixelSnappedScrollOffset({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPixelSnappedScrollOffset(MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) => (renderObject as _RenderPixelSnappedScrollOffset).devicePixelRatio =
      MediaQuery.devicePixelRatioOf(context);
}

class _RenderPixelSnappedScrollOffset extends RenderProxyBox {
  _RenderPixelSnappedScrollOffset(this._devicePixelRatio);

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  /// ה-viewport הראשון מתחת; הגלילה מסמנת ציור רק בו, ולכן מאזינים להיסט.
  RenderViewportBase? _viewport;
  ViewportOffset? _offset;

  void _listenTo(RenderViewportBase? viewport) {
    final offset = viewport?.offset;
    _viewport = viewport;
    if (identical(offset, _offset)) return;
    _offset?.removeListener(markNeedsPaint);
    _offset = offset?..addListener(markNeedsPaint);
  }

  static RenderViewportBase? _findViewport(RenderObject root) {
    RenderViewportBase? found;
    void visit(RenderObject child) {
      if (found != null) return;
      if (child is RenderViewportBase) {
        found = child;
      } else {
        child.visitChildren(visit);
      }
    }

    root.visitChildren(visit);
    return found;
  }

  double get _shift {
    final viewport = _viewport;
    final offset = _offset;
    if (viewport == null || offset == null || !offset.hasPixels) return 0;
    final sign = switch (viewport.axisDirection) {
      AxisDirection.down => 1.0,
      AxisDirection.up => -1.0,
      _ => 0.0,
    };
    final physical = offset.pixels * _devicePixelRatio;
    return sign * (physical - physical.roundToDouble()) / _devicePixelRatio;
  }

  @override
  void detach() {
    _listenTo(null);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final viewport = _viewport;
    if (viewport == null || !viewport.attached || viewport.offset != _offset) {
      _listenTo(_findViewport(this));
    }
    super.paint(context, offset.translate(0, _shift));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: Offset(0, _shift),
        position: position,
        hitTest: (result, transformed) =>
            super.hitTestChildren(result, position: transformed),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(0, _shift, 0, 1);
  }
}
