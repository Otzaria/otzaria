import 'package:flutter/services.dart';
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
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      for (final key in const [
        ShortcutValidator.findNextKey,
        ShortcutValidator.findPreviousKey,
      ]) {
        if (!ShortcutHelper.matchesShortcut(
          event,
          ShortcutValidator.getShortcutValue(key) ?? '',
          includeRepeats: true,
        )) {
          continue;
        }
        if (ShortcutHelper.shouldIgnoreWhileEditing(
          event,
          preserveModifiedText: true,
        )) {
          return KeyEventResult.skipRemainingHandlers;
        }
        final action = key == ShortcutValidator.findNextKey
            ? onNext
            : onPrevious;
        action();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: child,
  );
}
