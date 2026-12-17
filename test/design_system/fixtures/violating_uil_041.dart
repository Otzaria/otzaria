import 'package:flutter/material.dart';

Widget a(ThemeData theme, Widget child) => Theme(
  data: theme.copyWith(
    filledButtonTheme: FilledButtonThemeData( // LINT
      style: FilledButton.styleFrom(backgroundColor: Colors.white),
    ),
  ),
  child: child,
);

Widget b(ThemeData theme, Widget child) => Theme(
  data: theme.copyWith(menuTheme: const MenuThemeData()), // LINT
  child: child,
);
