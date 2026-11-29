import 'package:otzaria/shortcuts/shortcut_invocation_source.dart';

/// מונים מקומיים לחלון, לפי מזהה הפעולה והקיצור שהיה מוגדר בזמן ההפעלה.
/// החלפת קיצור או שימוש בו מתחילים רצף חדש; מקור אחר אינו נספר.
class ShortcutUsageTracker {
  final _usage = <String, ({String shortcut, int mouseCount})>{};

  bool record({
    required String actionId,
    required ShortcutInvocationSource source,
    required String shortcut,
  }) {
    if (source == ShortcutInvocationSource.shortcut || shortcut.isEmpty) {
      reset(actionId);
      return false;
    }
    if (source != ShortcutInvocationSource.mouse) return false;
    final previous = _usage[actionId];
    final count = previous?.shortcut == shortcut ? previous!.mouseCount : 0;
    final nextCount = count < 3 ? count + 1 : 3;
    _usage[actionId] = (shortcut: shortcut, mouseCount: nextCount);
    return nextCount == 3;
  }

  void reset(String actionId) => _usage.remove(actionId);

  void clear() => _usage.clear();
}
