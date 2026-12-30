import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// האם מקליטים עכשיו קיצור. מי שתופס מקשים לפני עץ הפוקוס (תפריט המערכת
/// ב-Mac, כלי הפיתוח, חלוניות המפרשים) משחרר אותם בזמן הזה.
abstract final class ShortcutRecording {
  static final ValueNotifier<bool> _active = ValueNotifier(false);
  static int _open = 0;

  /// מודיע אחרי הפריים: ההקלטה מתחילה ומסתיימת בתוך בנייה, ושם אסור לבנות מחדש
  /// את מי שמאזין מעליו.
  static ValueListenable<bool> get listenable => _active;
  static bool get isActive => _open > 0;

  static void begin() => _update(1);
  static void end() => _update(-1);

  static void _update(int delta) {
    _open += delta;
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      _active.value = isActive;
    } else {
      scheduler.addPostFrameCallback((_) => _active.value = isActive);
    }
  }
}
