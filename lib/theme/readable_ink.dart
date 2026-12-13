import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// צבעי דיו על רקע הדגשה בתוכן, ללא תלות בערכת הנושא.
const Color inkOnLightBackground = Color(0xFF1F1F1F);
const Color inkOnDarkBackground = Color(0xFFFFFFFF);

// הנקודה שבה שני צבעי הדיו נותנים אותו יחס ניגודיות לפי WCAG.
final double _luminanceCrossover =
    math.sqrt(
      (inkOnLightBackground.computeLuminance() + 0.05) *
          (inkOnDarkBackground.computeLuminance() + 0.05),
    ) -
    0.05;

/// צבע הדיו מבין השניים שנותן את הניגודיות הגבוהה יותר על [background] אטום.
Color readableInkOn(Color background) =>
    background.computeLuminance() > _luminanceCrossover
    ? inkOnLightBackground
    : inkOnDarkBackground;
