/// חלוקת שורות התיקון לדפים במצב רצף של הייצוא ל-PDF.
library;

import 'package:flutter/foundation.dart';

/// טווח שורות רציף שנכנס לדף אחד.
@immutable
class TikkunLineRange {
  final int start;
  final int end; // כולל

  const TikkunLineRange(this.start, this.end);

  @override
  bool operator ==(Object other) =>
      other is TikkunLineRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'TikkunLineRange($start..$end)';
}

/// חלוקת שורות לדפים במצב רצף — שורה לעולם אינה נחתכת באמצע.
///
/// [heights] גובה כל שורה, [maxHeight] הגובה השמיש בדף. שורה גבוהה מדף שלם
/// מקבלת דף לעצמה (בהמשך היא מוקטנת כדי להיכנס).
List<TikkunLineRange> paginateTikkunLines(
  List<double> heights,
  double maxHeight,
) {
  final ranges = <TikkunLineRange>[];
  if (heights.isEmpty || maxHeight <= 0) return ranges;
  var start = 0;
  var used = 0.0;
  for (var i = 0; i < heights.length; i++) {
    final height = heights[i];
    if (used > 0 && used + height > maxHeight) {
      ranges.add(TikkunLineRange(start, i - 1));
      start = i;
      used = 0;
    }
    used += height;
  }
  ranges.add(TikkunLineRange(start, heights.length - 1));
  return ranges;
}
