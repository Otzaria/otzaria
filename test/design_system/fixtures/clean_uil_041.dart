import 'package:flutter/material.dart';

Widget a(ThemeData theme, Widget child) => Theme(
  data: theme.copyWith(tooltipTheme: const TooltipThemeData()),
  child: child,
);

Widget b() => FilledButton(onPressed: () {}, child: const Text('x'));
