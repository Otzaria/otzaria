import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// מעגל את תנועת תוכן הגלילה לפיקסלים פיזיים.
///
/// מנוע הציור מעגל כל שורת טקסט לפיקסל פיזי שלם בנפרד. כשהגלילה נעצרת על
/// חלקי פיקסל, ובהגדלת מסך (125%, 150%) קווי הבסיס של השורות נופלים על
/// שברים שונים, כל שורה קופצת לפיקסל הבא ברגע אחר והתוכן "מרקד" — בהגדרות
/// (issue #4278) ובחלונית המפרש הקופצת (issue #8357). עוטף את התוכן בתוך
/// אזור הגלילה, כך שכל צעד גלילה מזיז את כולו במספר שלם של פיקסלים.
///
/// אותו מימוש כמו `_SettingsScrollPixelSnap` בלשונית ההגדרות (20b428f24).
class ScrollPixelSnap extends SingleChildRenderObjectWidget {
  const ScrollPixelSnap({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderScrollPixelSnap(
        Scrollable.of(context).position,
        MediaQuery.devicePixelRatioOf(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) => (renderObject as _RenderScrollPixelSnap).updateScroll(
    Scrollable.of(context).position,
    MediaQuery.devicePixelRatioOf(context),
  );
}

class _RenderScrollPixelSnap extends RenderProxyBox {
  _RenderScrollPixelSnap(this._position, this._devicePixelRatio);

  ScrollPosition _position;
  double _devicePixelRatio;
  Offset _translation = Offset.zero;

  void updateScroll(ScrollPosition position, double devicePixelRatio) {
    if (identical(position, _position) &&
        devicePixelRatio == _devicePixelRatio) {
      return;
    }
    _position = position;
    _devicePixelRatio = devicePixelRatio;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // הורה כמו PageView יכול להזיז שכבה שמורה בלי לצייר את התוכן מחדש.
    // עיגול תנועת הגלילה המקומית שומר על אותה הזזה גם כשההורה זז.
    final physicalScroll = _position.pixels * _devicePixelRatio;
    final shift =
        (physicalScroll - physicalScroll.roundToDouble()) / _devicePixelRatio;
    if (shift != _translation.dy) {
      _translation = Offset(0, shift);
      markNeedsSemanticsUpdate();
    }
    super.paint(context, offset + _translation);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: _translation,
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(0, _translation.dy, 0, 1);
  }
}
