import 'package:flutter/widgets.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// "תוצאת החיפוש הבאה/הקודמת" (F3 / Shift+F3 כברירת מחדל, לפי ההגדרות) בתוך
/// חיפוש מקומי, כמו במפרשים. המקש נתפס כאן לפני שהוא עולה לקורא שמסביב,
/// שמנווט בחיפוש של הספר עצמו (#7440).
class FindResultShortcuts extends StatelessWidget {
  const FindResultShortcuts({
    super.key,
    required this.onNext,
    required this.onPrevious,
    required this.child,
  });

  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    // הקיצור נקרא בלחיצה, כך ששינוי בהגדרות חל מיד.
    onKeyEvent: (_, event) {
      for (final (key, action) in [
        (ShortcutValidator.findNextKey, onNext),
        (ShortcutValidator.findPreviousKey, onPrevious),
      ]) {
        if (ShortcutHelper.matchesShortcut(
          event,
          ShortcutValidator.getShortcutValue(key) ?? '',
          includeRepeats: true,
        )) {
          action();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    },
    child: child,
  );
}
