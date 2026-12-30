import 'package:flutter/material.dart';

Widget a(ThemeData theme, Widget child) => Theme(
  data: theme.copyWith(
    // ui-lint: allow UIL-041 — כפתור הכותרת בנוי בצבעי סרגל הכותרת
    textButtonTheme: const TextButtonThemeData(),
    tooltipTheme: const TooltipThemeData(),
  ),
  child: child,
);
