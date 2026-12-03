import 'dart:math' as math;

const double readingFontSizeStep = 3;

double stepReadingFontSize(
  double current,
  double delta, {
  required double min,
  required double max,
}) =>
    delta > 0 ? math.min(max, current + delta) : math.max(min, current + delta);
