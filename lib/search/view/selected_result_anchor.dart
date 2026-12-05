import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// משאיר את התוצאה שנבחרה באותו מקום בחלון כשרוחב רשימת התוצאות משתנה —
/// פתיחת התצוגה המקדימה לצד הרשימה מצמצמת אותה, הכרטיסים נשברים לשורות
/// נוספות ומתארכים, והיסט הגלילה (בפיקסלים) היה דוחף את התוצאה מהחלון
/// (issue #6716). גלילה של המשתמש מבטלת את העיגון.
class SelectedResultAnchor {
  SelectedResultAnchor(this._controller, this._cardRenderObject) {
    _controller.addListener(_dropOnScroll);
  }

  final ScrollController _controller;

  /// הכרטיס של התוצאה [index], או null כשאינו בנוי.
  final RenderObject? Function(int index) _cardRenderObject;

  ({int index, double top})? _anchor;
  double? _lastWidth;
  bool _restoring = false;
  bool _restoreScheduled = false;

  /// שומר את מרחק ראש הכרטיס [index] מראש החלון, לפני שינוי הרוחב.
  void keep(int index) {
    _anchor = null;
    final top = _topInViewport(index);
    if (top == null) return;
    _anchor = (index: index, top: top);
  }

  /// נקרא בבניית הרשימה עם הרוחב שלה; אחרי הפריסה מחזיר את התוצאה למקומה.
  void onWidth(double width) {
    if (_lastWidth == width) return;
    _lastWidth = width;
    if (_anchor != null) _scheduleRestore();
  }

  void dispose() => _controller.removeListener(_dropOnScroll);

  /// מרחק ראש הכרטיס מראש החלון, כפי שהוא מצויר.
  double? _topInViewport(int index) {
    if (!_controller.hasClients) return null;
    final renderObject = _cardRenderObject(index);
    if (renderObject == null || !renderObject.attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) return null;
    return MatrixUtils.transformPoint(
      renderObject.getTransformTo(viewport),
      Offset.zero,
    ).dy;
  }

  /// הכרטיסים נפרסים ברוחב החדש רק בהמשך הפריים, ולכן המדידה אחריו. בקשה
  /// אחת לפריים: מדידה שנייה לפני הפריסה הבאה הייתה רואה מיקום ישן.
  void _scheduleRestore([int checksLeft = 3]) {
    if (_restoreScheduled) return;
    _restoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreScheduled = false;
      _restore(checksLeft);
    });
  }

  void _restore(int checksLeft) {
    final anchor = _anchor;
    if (anchor == null) return;
    final top = _topInViewport(anchor.index);
    if (top == null) return;
    final position = _controller.position;
    final target = (position.pixels + top - anchor.top).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;
    _restoring = true;
    position.jumpTo(target);
    _restoring = false;
    // רשימה עצלה מחשבת מחדש את מיקומי הכרטיסים שמעל רק בפריסה שאחרי הקפיצה.
    if (checksLeft > 0) _scheduleRestore(checksLeft - 1);
  }

  void _dropOnScroll() {
    if (!_restoring) _anchor = null;
  }
}
