import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// מצייר את [child] כך שהקצה העליון שלו נופל תמיד על פיקסל פיזי שלם.
///
/// מנוע הציור מעגל את הגובה של טקסט ואייקונים לפיקסל שלם, אבל לא של מסגרות
/// ורקעים. בגלילה איטית ההיסט שברי, כל שורה קופצת לפיקסל הבא ברגע אחר,
/// והתוכן "מרקד" (issue #4278). על פיקסל שלם הכול זז יחד.
class PixelSnapped extends SingleChildRenderObjectWidget {
  const PixelSnapped({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPixelSnapped(MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) => (renderObject as _RenderPixelSnapped).devicePixelRatio =
      MediaQuery.devicePixelRatioOf(context);
}

class _RenderPixelSnapped extends RenderProxyBox {
  _RenderPixelSnapped(this._devicePixelRatio);

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  double _shift = 0;

  @override
  void paint(PaintingContext context, Offset offset) {
    final top = localToGlobal(Offset.zero).dy * _devicePixelRatio;
    // לדף שנשמר ב-PageView אין מיקום (NaN) בפריים שבו עזבו אותו, והציור שלו
    // נשאר עד החזרה אליו: ההזזה האחרונה עדיין נכונה.
    if (top.isFinite) _shift = (top.roundToDouble() - top) / _devicePixelRatio;
    super.paint(context, offset.translate(0, _shift));
  }
}
