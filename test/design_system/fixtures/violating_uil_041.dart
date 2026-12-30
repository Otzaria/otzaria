import 'package:flutter/material.dart';

Widget a(ThemeData theme, Widget child) => Theme(
  data: theme.copyWith(
    filledButtonTheme: const FilledButtonThemeData(), // LINT
  ),
  child: child,
);

Widget b(ThemeData theme, Widget child) => Theme(
  data: theme.copyWith(menuTheme: const MenuThemeData()), // LINT
  child: child,
);
