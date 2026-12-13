import 'dart:math' show min;

import 'package:flutter/widgets.dart';

/// רוחב העמודה קובע מתי יש לרענן את מדידות הגובה של פריטי המפרשים.
double Function(double) contentWidthLayoutKey(double? maxWidth) =>
    (width) => maxWidth == null || maxWidth <= 0 ? width : min(width, maxWidth);

/// מציב פריט ברוחב עמודת הטקסט ומשאיר את השוליים זמינים לגלילה.
Widget constrainToContentWidth(Widget item, double? maxWidth) {
  if (maxWidth == null || maxWidth <= 0) return item;
  return Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints.tightForFinite(width: maxWidth),
      child: item,
    ),
  );
}
