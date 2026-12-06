import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// משאיר את התוצאה שנבחרה באותו מקום בחלון כשרוחב רשימת התוצאות משתנה.
/// גלילה של המשתמש מבטלת את העיגון.
class SelectedResultAnchor {
  SelectedResultAnchor(this._controller) {
    _controller.addListener(_dropOnScroll);
  }

  final ScrollController _controller;

  ({RenderObject card, double top, bool Function() isCurrent})? _anchor;
  double? _lastWidth;
  bool _restoring = false;
  bool _restoreScheduled = false;

  /// שומר את ראש הכרטיס הנראה, כל עוד [isCurrent] מאשר את זהות הבחירה.
  void keep(RenderObject? card, {required bool Function() isCurrent}) {
    clear();
    if (card == null) return;
    final top = _topInViewport(card, visibleOnly: true);
    if (top == null) return;
    _anchor = (card: card, top: top, isCurrent: isCurrent);
  }

  void clear() => _anchor = null;

  /// נקרא בבניית הרשימה עם הרוחב שלה; אחרי הפריסה מחזיר את התוצאה למקומה.
  void onWidth(double width) {
    if (_lastWidth == width) return;
    _lastWidth = width;
    if (_anchor != null) _scheduleRestore();
  }

  void dispose() {
    clear();
    _controller.removeListener(_dropOnScroll);
  }

  double? _topInViewport(RenderObject card, {bool visibleOnly = false}) {
    if (!_controller.hasClients || !card.attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(card);
    if (viewport == null) return null;
    final transform = card.getTransformTo(viewport);
    final top = MatrixUtils.transformPoint(transform, Offset.zero).dy;
    if (!top.isFinite) return null;
    if (visibleOnly &&
        !MatrixUtils.transformRect(
          transform,
          card.paintBounds,
        ).overlaps(viewport.paintBounds)) {
      return null;
    }
    return top;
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
    if (!anchor.isCurrent()) {
      clear();
      return;
    }
    final top = _topInViewport(anchor.card);
    if (top == null) {
      clear();
      return;
    }
    final position = _controller.position;
    if (position.isScrollingNotifier.value) {
      clear();
      return;
    }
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
    if (!_restoring) clear();
  }
}
