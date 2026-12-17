import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/rendering.dart';

/// ‏Flutter (SelectionUtils.adjustDragOffset) מתייחס לנקודה שבגובה שורה אך
/// מחוץ לטקסט כאילו הייתה לפני כל הפסקה (משמאל) או אחריה (מימין), ולא בקצה
/// אותה שורה: בפסקה עברית גרירה שעוברת מעט שמאלה מהשורה קופצת לתחילת הפסקה
/// והבחירה מתכווצת (#7666). לכן נקודה כזו מוצמדת לקצה השורה שבגובהה, בפסקה
/// הקרובה ביותר.
///
/// TODO: להסיר כש-flutter#139890 יתוקן (ולוודא שהתיקון מטפל גם בפסקה RTL:
/// משמאל לשורה עברית = סוף השורה, לא תחילת הפסקה).
SelectionEvent clampEdgeToTextRow(SelectionEvent event, RenderObject? root) {
  if (event is! SelectionEdgeUpdateEvent || root == null) return event;
  final global = event.globalPosition;
  Offset? nearest;
  void visit(RenderObject child) {
    if (child is! RenderParagraph) return child.visitChildren(visit);
    if (!child.hasSize) return;
    final local = child.globalToLocal(global);
    if (local.dy < 0 || local.dy >= child.size.height) return;
    final row = child
        .getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: child.text.toPlainText().length,
          ),
          boxHeightStyle: BoxHeightStyle.max,
        )
        .where((box) => box.top <= local.dy && local.dy < box.bottom);
    if (row.isEmpty) return;
    final left = row.map((box) => box.left).reduce(math.min);
    final right = row.map((box) => box.right).reduce(math.max);
    final x = local.dx.clamp(left, math.max(left, right - 0.5)).toDouble();
    final point = child.localToGlobal(Offset(x, local.dy));
    if (nearest == null ||
        (point.dx - global.dx).abs() < (nearest!.dx - global.dx).abs()) {
      nearest = point;
    }
  }

  root.visitChildren(visit);
  final point = nearest;
  if (point == null || point == global) return event;
  return event.type == SelectionEventType.startEdgeUpdate
      ? SelectionEdgeUpdateEvent.forStart(
          globalPosition: point,
          granularity: event.granularity,
        )
      : SelectionEdgeUpdateEvent.forEnd(
          globalPosition: point,
          granularity: event.granularity,
        );
}
