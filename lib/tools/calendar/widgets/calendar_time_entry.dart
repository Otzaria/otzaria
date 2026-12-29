import 'package:otzaria/tools/calendar/models/zman_definition.dart';

class CalendarTimeEntry {
  final String id;
  final String name;

  /// תת-כותרת (פירוט השיטה) — מוצגת בשורה שנייה קטנה בכרטיס בודד.
  final String subtitle;
  final String time;
  final bool isHolidaySpecial;
  final bool displayAfterDayTimes;
  final bool isComposite;
  final String? trailingLabel;
  final String? leadingLabel;
  final List<CalendarTimeAlertOption> alertOptions;

  /// האם ניתן להפעיל התראה לזמן זה. זמנים המוצגים כתאריך עברי (קידוש
  /// לבנה) אינם זמני שעון נקודתיים ולכן לא ניתנים לתזמון — עבורם כפתור
  /// ההתראה אינו מוצג כלל.
  final bool canAlert;

  /// כרטיס מאוחד: כל הזמנים עם אותה כותרת (למשל כל שיטות "עלות השחר")
  /// מוצגים בכרטיס אחד, וכל אחד מהם הוא חלק בו. ריק בכרטיס רגיל.
  final List<CalendarTimeEntry> members;

  const CalendarTimeEntry({
    required this.id,
    required this.name,
    required this.time,
    required this.isHolidaySpecial,
    this.displayAfterDayTimes = false,
    this.subtitle = '',
    this.isComposite = false,
    this.trailingLabel,
    this.leadingLabel,
    this.alertOptions = const [],
    this.canAlert = true,
    this.members = const [],
  });
}

class CalendarTimeAlertOption {
  final String id;
  final String name;
  final String time;

  const CalendarTimeAlertOption({
    required this.id,
    required this.name,
    required this.time,
  });
}

/// בונה כרטיס בודד מתוך הגדרת זמן, על בסיס הזמן שחושב ל-dailyTimes.
/// מחזיר null אם הזמן אינו זמין.
CalendarTimeEntry? entryFromZmanDefinition(
  ZmanDefinition def,
  Map<String, String> dailyTimes,
) {
  final time = dailyTimes[def.id];
  if (time == null || time.isEmpty) return null;
  // זמני תאריך עברי (קידוש לבנה) אינם ניתנים לתזמון התראה.
  final canAlert = !def.showHebrewDate;
  return CalendarTimeEntry(
    id: def.id,
    name: def.title,
    subtitle: def.subtitle,
    time: time,
    isHolidaySpecial: def.isHolidaySpecial,
    displayAfterDayTimes: def.displayAfterDayTimes,
    canAlert: canAlert,
    alertOptions: canAlert
        ? [CalendarTimeAlertOption(id: def.id, name: def.fullName, time: time)]
        : const [],
  );
}

/// בונה כרטיס composite מזיווג שתי הגדרות — תצוגת הלוח הראשי בלבד.
/// בטבלת "זמנים נוספים" כל הגדרה מופיעה בנפרד.
CalendarTimeEntry? pairedCalendarTimeEntry(
  ZmanDefinition a,
  ZmanDefinition b,
  Map<String, String> dailyTimes,
) {
  final rawA = dailyTimes[a.id];
  final rawB = dailyTimes[b.id];
  final ta = (rawA != null && rawA.isNotEmpty) ? rawA : null;
  final tb = (rawB != null && rawB.isNotEmpty) ? rawB : null;
  if (ta == null && tb == null) return null;

  final String sortTime;
  if (ta != null && tb != null) {
    sortTime = ta.compareTo(tb) < 0 ? ta : tb;
  } else {
    sortTime = ta ?? tb ?? '';
  }

  return CalendarTimeEntry(
    id: a.pairId ?? a.id,
    name: a.title,
    time: sortTime,
    isHolidaySpecial: a.isHolidaySpecial,
    displayAfterDayTimes: a.displayAfterDayTimes || b.displayAfterDayTimes,
    isComposite: true,
    trailingLabel: ta != null ? '${a.pairLabel} $ta' : null,
    leadingLabel: tb != null ? '${b.pairLabel} $tb' : null,
    alertOptions: [
      if (ta != null)
        CalendarTimeAlertOption(id: a.id, name: a.fullName, time: ta),
      if (tb != null)
        CalendarTimeAlertOption(id: b.id, name: b.fullName, time: tb),
    ],
  );
}
