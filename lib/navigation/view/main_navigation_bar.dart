import 'package:flutter/material.dart';

/// [NavigationBar] שיכול להציג מצב שבו אף יעד לא נבחר (בלי
/// `selectedIndex`): בזמן קריאת ספר אין לו יעד בסרגל.
class MainNavigationBar extends NavigationBar {
  MainNavigationBar({
    super.key,
    required int? selectedIndex,
    required super.destinations,
    super.onDestinationSelected,
    super.backgroundColor,
    super.surfaceTintColor,
    super.labelBehavior,
  }) : _selected = selectedIndex,
       super(selectedIndex: selectedIndex ?? 0);

  final int? _selected;

  // הבנאי של NavigationBar דוחה אינדקס שלילי, אבל הציור רק משווה אליו.
  @override
  int get selectedIndex => _selected ?? -1;
}
