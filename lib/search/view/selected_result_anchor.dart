import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show ListController;

/// זהות הכרטיס ומיקומו ברשימה העצלנית.
typedef SelectedResultCard = ({
  ListController list,
  int index,
  RenderObject? Function() findRenderObject,
  bool Function() isCurrent,
});

/// מוצא כרטיס שכבר נבנה, בלי לגרום לרשימה לבנות פריטים נוספים.
RenderObject? findMountedResultCard(BuildContext? root, Key key) {
  RenderObject? found;
  void visit(Element element) {
    if (found != null) return;
    if (element.widget.key == key) {
      found = element.findRenderObject();
      return;
    }
    element.visitChildren(visit);
  }

  root?.visitChildElements(visit);
  return found;
}

/// משאיר את התוצאה שנבחרה באותו מקום בחלון כשרוחב רשימת התוצאות משתנה.
/// גלילה של המשתמש מבטלת את העיגון.
class SelectedResultAnchor {
  SelectedResultAnchor(this._controller) {
    _controller.addListener(_dropOnScroll);
  }

  final ScrollController _controller;

  ({SelectedResultCard card, double top, bool Function() isCurrent})? _anchor;
  double? _lastWidth;
  bool _restoring = false;
  bool _restoreScheduled = false;

  /// שומר את ראש הכרטיס הנראה, כל עוד [isCurrent] מאשר את זהות הבחירה.
  void keep(SelectedResultCard card, {required bool Function() isCurrent}) {
    clear();
    if (!_controller.hasClients || !card.isCurrent()) return;
    final top = _topInViewport(card.findRenderObject(), visibleOnly: true);
    if (top == null) return;
    _anchor = (card: card, top: top, isCurrent: isCurrent);
  }

  void clear() {
    _anchor?.card.list.cancelPositioning();
    _anchor = null;
  }

  /// נקרא בפריסת הרשימה עם הרוחב שלה; אחרי הפריסה מחזיר את התוצאה למקומה.
  void onWidth(double width) {
    if (_lastWidth == width) return;
    _lastWidth = width;
    if (_anchor != null) _scheduleRestore();
  }

  void dispose() {
    clear();
    _controller.removeListener(_dropOnScroll);
  }

  double? _topInViewport(RenderObject? card, {bool visibleOnly = false}) {
    if (card == null || !card.attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(card);
    if (viewport == null) return null;
    for (
      RenderObject? node = card;
      node != null && node != viewport;
      node = node.parent
    ) {
      final data = node.parentData;
      if (data is SliverMultiBoxAdaptorParentData && data.keptAlive) {
        return null;
      }
    }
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

  // מודדים פעם אחת לפריים, אחרי שהכרטיסים נפרסו ברוחב החדש.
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
    final card = anchor.card;
    if (!_controller.hasClients || !anchor.isCurrent() || !card.isCurrent()) {
      clear();
      return;
    }
    final position = _controller.position;
    if (position.isScrollingNotifier.value) {
      clear();
      return;
    }
    final top = _topInViewport(card.findRenderObject());
    if (top == null) {
      if (card.list.isAttached) {
        unawaited(card.list.jumpToIndex(card.index, offset: anchor.top));
      }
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

/// מוסר ל-[anchor] את רוחב הרשימה בזמן הפריסה. רוחב חדש (אנימציית התצוגה
/// המקדימה, גרירת הגבול שלה) דורש פריסה מחדש של הכרטיסים ולא בנייה שלהם,
/// ו-LayoutBuilder היה בונה את כולם מחדש בכל פריים.
class SelectedResultAnchorWidth extends SingleChildRenderObjectWidget {
  const SelectedResultAnchorWidth({
    super.key,
    required this.anchor,
    required super.child,
  });

  final SelectedResultAnchor anchor;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSelectedResultAnchorWidth(anchor);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderSelectedResultAnchorWidth).anchor = anchor;
}

class _RenderSelectedResultAnchorWidth extends RenderProxyBox {
  _RenderSelectedResultAnchorWidth(this.anchor);

  SelectedResultAnchor anchor;

  @override
  void performLayout() {
    anchor.onWidth(constraints.maxWidth);
    super.performLayout();
  }
}
