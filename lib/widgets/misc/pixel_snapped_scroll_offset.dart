import 'dart:ui' as ui;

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

/// גבול ציור משלו: צעד גלילה מצייר מחדש רק את ה-viewport, כמו בלי העטיפה.
/// ההזזה מחושבת בשכבה בזמן ההרכבה, אחרי הפריסה של אותה תמונה, ולכן היא נכונה
/// גם אחרי תיקון היסט שאינו מודיע למאזינים (correctBy בזמן פריסה).
class _RenderPixelSnappedScrollOffset extends RenderProxyBox {
  _RenderPixelSnappedScrollOffset(this._devicePixelRatio);

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => true;

  /// ההזזה שצוירה בפועל בתמונה האחרונה; בדיקת פגיעה וטרנספורמציה משתמשות
  /// בה, כך שהן תמיד תואמות את מה שעל המסך.
  double get _shift => (layer as _PixelSnapLayer?)?.shift ?? 0;

  @override
  OffsetLayer updateCompositedLayer({
    required covariant _PixelSnapLayer? oldLayer,
  }) => (oldLayer ?? _PixelSnapLayer())
    ..devicePixelRatio = _devicePixelRatio
    ..viewport = _findViewport(this);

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

class _PixelSnapLayer extends OffsetLayer {
  RenderViewportBase? viewport;
  double devicePixelRatio = 1;
  double shift = 0;

  double _computeShift() {
    final viewport = this.viewport;
    if (viewport == null || !viewport.attached) return 0;
    final offset = viewport.offset;
    if (!offset.hasPixels) return 0;
    final sign = switch (viewport.axisDirection) {
      AxisDirection.down => 1.0,
      AxisDirection.up => -1.0,
      _ => 0.0,
    };
    final physical = offset.pixels * devicePixelRatio;
    return sign * (physical - physical.roundToDouble()) / devicePixelRatio;
  }

  @override
  void addToScene(ui.SceneBuilder builder) {
    // כל שינוי היסט מצייר מחדש את ה-viewport, ולכן שכבה זו נבנית מחדש.
    shift = _computeShift();
    engineLayer = builder.pushOffset(
      offset.dx,
      offset.dy + shift,
      oldLayer: engineLayer as ui.OffsetEngineLayer?,
    );
    addChildrenToScene(builder);
    builder.pop();
  }

  @override
  bool findAnnotations<S extends Object>(
    AnnotationResult<S> result,
    Offset localPosition, {
    required bool onlyFirst,
  }) => super.findAnnotations<S>(
    result,
    localPosition.translate(0, -shift),
    onlyFirst: onlyFirst,
  );

  @override
  void applyTransform(Layer? child, Matrix4 transform) {
    super.applyTransform(child, transform);
    transform.translateByDouble(0, shift, 0, 1);
  }
}
