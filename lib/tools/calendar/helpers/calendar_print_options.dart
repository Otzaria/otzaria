import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';

/// כמה זמני יום אפשר לבחור להדפסה בכל תצוגה. בתא חודשי המקום מצומצם (שבעה
/// תאים ברוחב עמוד), בשבוע כל עמוד הוא גובה העמודה, וביום אין הגבלה (`null`).
int? maxPrintedZmanim(CalendarView view) => switch (view) {
  CalendarView.month => 3,
  CalendarView.week => 14,
  CalendarView.day => null,
};

/// הזמנים שמודפסים כשלא נבחר דבר ידנית, לפי התצוגה: בחודש אין זמנים בתאים,
/// בשבוע זריחה ושקיעה, וביום הזמנים שמופעלים בלוח ([dayZmanim]).
Set<String> defaultPrintedZmanim(
  CalendarView view, {
  Set<String> dayZmanim = const {},
}) => switch (view) {
  CalendarView.month => const {},
  CalendarView.week => const {'sunrise', 'sunset'},
  CalendarView.day => dayZmanim,
};

/// הזמנים שהמשתמש בחר להדפיס, והשמירה שלהם.
///
/// `null` = ברירת המחדל של כל תצוגה: בחודש בלי זמנים בתאים, בשבוע זריחה
/// ושקיעה, וביום הזמנים שמוצגים בלוח. סט ריק הוא בחירה אישית בלי זמנים.
/// הבחירה נשמרת מהדפסה להדפסה ונקראת
/// ישירות מההגדרות, כדי שדיאלוג ההדפסה והיוצר של ה-PDF יישארו בלי תלות
/// במצב המסך שנתפס בעת פתיחת הדיאלוג.
abstract final class CalendarPrintZmanimStore {
  static const String key = 'key-calendar-print-zmanim';

  static Set<String>? load() {
    if (!Settings.isInitialized) return null;
    final raw = Settings.getValue<String>(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final ids = decoded.whereType<String>().toSet();
      return ids;
    } catch (_) {
      return null;
    }
  }

  /// שומר את [ids]; רק `null` מחזיר לברירת המחדל.
  static Future<void> save(Set<String>? ids) async {
    if (!Settings.isInitialized) return;
    await Settings.setValue<String>(
      key,
      ids == null ? '' : jsonEncode(ids.toList()..sort()),
    );
  }
}

/// התצוגה שבה מדפיסים: ברירת המחדל היא התצוגה הנוכחית של הלוח, ואפשר להחליף
/// בדיאלוג ההדפסה. שנה קיימת רק בהדפסה.
enum CalendarPrintView {
  day('יום', 'ימים', 62),
  week('שבוע', 'שבועות', 55),
  month('חודש', 'חודשים', 24),
  year('שנה', 'שנים', 5);

  const CalendarPrintView(this.singular, this.plural, this.maxCount);

  final String singular;
  final String plural;

  /// הכמות המרבית להדפסה. חודשים: שנה עברית מעוברת היא 13 חודשים, וטווח כולל
  /// (אייר–אייר) 14, ולכן שנתיים. שבועות: שנה מעוברת ארוכה = 385 ימים = 55 שבועות. ימים:
  /// שני חודשים מלאים.
  final int maxCount;

  static CalendarPrintView fromCalendarView(CalendarView view) =>
      switch (view) {
        CalendarView.month => CalendarPrintView.month,
        CalendarView.week => CalendarPrintView.week,
        CalendarView.day => CalendarPrintView.day,
      };

  /// התצוגה של הלוח שהזמנים וברירות המחדל שלה חלים כאן; בשנה אין זמנים.
  CalendarView get zmanimView => switch (this) {
    CalendarPrintView.day => CalendarView.day,
    CalendarPrintView.week => CalendarView.week,
    CalendarPrintView.month || CalendarPrintView.year => CalendarView.month,
  };

  /// כמה זמנים אפשר להדפיס; `null` = בלי הגבלה. בדף שנה אין מקום לזמנים.
  int? get maxZmanim =>
      this == CalendarPrintView.year ? 0 : maxPrintedZmanim(zmanimView);

  /// הזמנים שמסומנים כשמדליקים את המתג בלי בחירה שמורה.
  Set<String> defaultZmanim(Set<String> dayZmanim) =>
      this == CalendarPrintView.year
      ? const {}
      : defaultPrintedZmanim(zmanimView, dayZmanim: dayZmanim);
}

/// מה שהמשתמש ביקש בדיאלוג ההדפסה.
class CalendarPrintRequest {
  final CalendarPrintView view;

  /// כמות יחידות ההדפסה, ביחידות של [view].
  final int count;

  /// האם מדפיסים את אירועי לוח השנה של המשתמש.
  final bool includeEvents;

  /// זמני היום להדפסה; ריק = בלי זמני יום.
  final Set<String> zmanim;

  const CalendarPrintRequest({
    required this.view,
    this.count = 1,
    this.includeEvents = true,
    this.zmanim = const {},
  });
}
