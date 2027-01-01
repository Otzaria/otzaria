import 'dart:math';

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';

enum RecurrenceType {
  none,
  weekly,
  monthlyHebrew,
  monthlyGregorian,
  annualHebrew,
  annualGregorian,
}

const _weekdayCodes = <String>['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

/// Parses RFC 5545 BYDAY weekdays; null means absent or invalid.
List<int>? parseCalendarWeekdays(String? value) {
  if (value == null || value.isEmpty) return null;
  final days = <int>[];
  for (final code in value.toUpperCase().split(',')) {
    final weekday = _weekdayCodes.indexOf(code) + 1;
    if (weekday == 0 || days.contains(weekday)) return null;
    days.add(weekday);
  }
  return days..sort();
}

/// Dart weekday numbers, Monday=1 … Sunday=7, as RFC 5545 BYDAY.
String formatCalendarWeekdays(Iterable<int> days) {
  final weekdays = days.toSet().toList()..sort();
  return weekdays.map((day) => _weekdayCodes[day - 1]).join(',');
}

/// אורך המחזור המזערי בימים לכל סוג חזרה — טווח אירוע חוזר חייב להיות קצר ממנו.
int minRecurrencePeriodDays(RecurrenceType type) {
  return switch (type) {
    RecurrenceType.weekly => 7,
    RecurrenceType.monthlyGregorian => 28,
    RecurrenceType.monthlyHebrew => 29,
    RecurrenceType.annualGregorian => 365,
    RecurrenceType.annualHebrew => 353,
    RecurrenceType.none => 0,
  };
}

/// ממיין אירועים בתוך יום אחד: אירועים ללא שעה תחילה, אחריהם לפי שעה עולה,
/// ולבסוף לפי כותרת כשובר-שוויון.
int compareCalendarEventsByTime(CustomEvent a, CustomEvent b) {
  final timeA = a.eventTime;
  final timeB = b.eventTime;
  if (timeA == null || timeB == null) {
    if (timeA == null && timeB == null) return a.title.compareTo(b.title);
    return timeA == null ? -1 : 1;
  }
  final diff =
      (timeA.hour * 60 + timeA.minute) - (timeB.hour * 60 + timeB.minute);
  return diff != 0 ? diff : a.title.compareTo(b.title);
}

/// ממיין אירועים לפי תאריך הבסיס ואז לפי שעה — לרשימות שחורגות מיום בודד.
int compareCalendarEventsChronologically(CustomEvent a, CustomEvent b) {
  final dateDiff =
      DateTime(
        a.baseGregorianDate.year,
        a.baseGregorianDate.month,
        a.baseGregorianDate.day,
      ).compareTo(
        DateTime(
          b.baseGregorianDate.year,
          b.baseGregorianDate.month,
          b.baseGregorianDate.day,
        ),
      );
  return dateDiff != 0 ? dateDiff : compareCalendarEventsByTime(a, b);
}

class CustomEvent extends Equatable {
  final String id; // מזהה ייחודי

  /// היקף רשומת הפרסום של אירוע תוסף, כחלק ממפתח הרשומה במסד.
  final String? pluginScope;
  final String title;
  final String description;
  final DateTime createdAt;
  final DateTime baseGregorianDate;
  final int baseJewishYear;
  final int baseJewishMonth;
  final int baseJewishDay;
  final RecurrenceType recurrenceType;

  /// Weekdays selected for weekly recurrence; null means the DTSTART weekday.
  final List<int>? weeklyDays;
  final int? recurringYears; // כמה שנים האירוע יחזור
  final String? googleEventId;
  final TimeOfDay? eventTime; // שעת האירוע (אופציונלי)
  /// סוף טווח הימים של האירוע (המופע הראשון באירוע חוזר). null = יום אחד.
  final DateTime? endGregorianDate;

  /// מועד הפסקת החזרה (UNTIL) באירוע חוזר; null = לפי recurringYears או לתמיד.
  final DateTime? recurrenceEndDate;
  final TimeOfDay? endTime;
  final String? googleColorId;
  final int? inheritedColorIndex;
  // אינדקס לפלטת CalendarEventColors; null = ללא צבע מיוחד
  final int? colorIndex;

  int? get displayColorIndex => colorIndex ?? inheritedColorIndex;
  // דקות לפני האירוע להצגת ההתראה. null = השתמש בהגדרה הגלובלית.
  final int? notificationMinutes;

  /// מזהה מנוי ה-ICS שממנו יובא האירוע; null = אירוע רגיל / ייבוא מקובץ.
  final String? icsSourceId;

  /// באירוע שנתי עברי מאדר: החודש בשנה מעוברת — 12 (אדר א׳) או 13 (אדר ב׳).
  /// null = חודש הבסיס, כולל דילוג על אדר ב׳ בשנה פשוטה.
  final int? leapAdarMonth;

  bool get recurring => recurrenceType != RecurrenceType.none;
  bool get recurOnHebrew =>
      recurrenceType == RecurrenceType.annualHebrew ||
      recurrenceType == RecurrenceType.monthlyHebrew;

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static int _dayNumber(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  /// האם האירוע חל בתאריך הנתון — כולל טווח רב-יומי, חזרתיות וסוף חזרה.
  bool occursOn(DateTime date) {
    // סינון זול בלי DateTime מקומי; יום אחד אחרי הסוף נשאר להשוואה המלאה.
    if (recurrenceType == RecurrenceType.none) {
      final day = _dayNumber(date);
      final startDay = _dayNumber(baseGregorianDate);
      final endDay = _dayNumber(endGregorianDate ?? baseGregorianDate);
      if (day < startDay || day > max(startDay, endDay) + 1) return false;
    }
    final current = _dateOnly(date);
    final start = _dateOnly(baseGregorianDate);
    final durationDays = endGregorianDate == null
        ? 0
        : calendarDaysBetween(
            start,
            _dateOnly(endGregorianDate!),
          ).clamp(0, 366);

    if (recurrenceType == RecurrenceType.none) {
      return !current.isBefore(start) &&
          calendarDaysBetween(start, current) <= durationDays;
    }

    if (current.isBefore(start)) return false;
    // מחפשים תחילת מופע שהתאריך הנוכחי בתוך טווח הימים שלו.
    for (var back = 0; back <= durationDays; back++) {
      final day = addCalendarDays(current, -back);
      if (day.isBefore(start)) break;
      if (_isOccurrenceStart(day) && _occurrenceInEffect(day)) return true;
    }
    return false;
  }

  /// האם מופע של האירוע החוזר מתחיל בתאריך הנתון.
  bool startsOccurrenceOn(DateTime date) {
    final day = _dateOnly(date);
    return !day.isBefore(_dateOnly(baseGregorianDate)) &&
        _isOccurrenceStart(day) &&
        _occurrenceInEffect(day);
  }

  /// החודש העברי של האירוע השנתי בשנה [year]: אדר בשנה פשוטה, ובשנה מעוברת
  /// האדר שנבחר.
  int? _annualJewishMonth(int year) {
    if (baseJewishMonth < JewishDate.ADAR) return baseJewishMonth;
    final leap = (JewishDate()..setJewishDate(year, 1, 1)).isJewishLeapYear();
    if (leap) return leapAdarMonth ?? baseJewishMonth;
    if (baseJewishMonth == JewishDate.ADAR_II && leapAdarMonth == null) {
      return null;
    }
    return JewishDate.ADAR;
  }

  /// המועמד ה-[i] למופע מ-[from]: שנה אחר שנה באירוע שנתי, יום אחר יום בשאר.
  /// null כשהתאריך אינו קיים באותה שנה (ל' חשוון).
  DateTime? occurrenceCandidate(DateTime from, int i) {
    if (recurrenceType == RecurrenceType.annualGregorian) {
      return DateTime(
        from.year + i,
        baseGregorianDate.month,
        baseGregorianDate.day,
      );
    }
    if (recurrenceType != RecurrenceType.annualHebrew) {
      return DateTime(from.year, from.month, from.day + i);
    }
    final targetHebrewYear = JewishDate.fromDateTime(from).getJewishYear() + i;
    try {
      final month = _annualJewishMonth(targetHebrewYear);
      if (month == null) return null;
      final jd = JewishDate()
        ..setJewishDate(targetHebrewYear, month, baseJewishDay);
      if (jd.getJewishDayOfMonth() != baseJewishDay) return null;
      return _dateOnly(jd.getGregorianCalendar());
    } catch (_) {
      return null;
    }
  }

  /// היום הקרוב מ-[from] והלאה שבו האירוע מוצג בלוח; תאריך הבסיס כשאין כזה.
  DateTime nextOccurrenceFrom(DateTime from) {
    if (occursOn(from)) return _dateOnly(from);
    final base = _dateOnly(baseGregorianDate);
    if (!recurring) return base;
    if (from.isBefore(base) && _isOccurrenceStart(base)) return base;
    final searchFrom = from.isBefore(base) ? base : from;
    // 120: גם ל' בחודש עברי חוזר בתוכם, ו-29 בפברואר בתוך 9 שנים.
    for (var i = 0; i < 120; i++) {
      final day = occurrenceCandidate(searchFrom, i);
      if (day == null || !day.isAfter(searchFrom) || !_isOccurrenceStart(day)) {
        continue;
      }
      // מופע שכבר אינו בתוקף (סוף חזרה, מספר שנים) — גם כל שאחריו.
      return _occurrenceInEffect(day) ? day : base;
    }
    return base;
  }

  bool _isOccurrenceStart(DateTime day) {
    switch (recurrenceType) {
      case RecurrenceType.weekly:
        final days = weeklyDays;
        return days == null || days.isEmpty
            ? day.weekday == baseGregorianDate.weekday
            : days.contains(day.weekday);
      case RecurrenceType.monthlyGregorian:
        return day.day == baseGregorianDate.day;
      case RecurrenceType.annualGregorian:
        return day.month == baseGregorianDate.month &&
            day.day == baseGregorianDate.day;
      case RecurrenceType.monthlyHebrew:
        return JewishDate.fromDateTime(day).getJewishDayOfMonth() ==
            baseJewishDay;
      case RecurrenceType.annualHebrew:
        final jd = JewishDate.fromDateTime(day);
        return jd.getJewishMonth() == _annualJewishMonth(jd.getJewishYear()) &&
            jd.getJewishDayOfMonth() == baseJewishDay;
      case RecurrenceType.none:
        return false;
    }
  }

  bool _occurrenceInEffect(DateTime occurrenceStart) {
    if (recurrenceEndDate != null &&
        occurrenceStart.isAfter(_dateOnly(recurrenceEndDate!))) {
      return false;
    }
    final end = recurringYearsEnd;
    return end == null || occurrenceStart.isBefore(end);
  }

  /// סוף החזרה לפי [recurringYears], לא כולל: אותו תאריך N שנים אחרי
  /// ההתחלה, ובחזרה עברית N שנים עבריות. יום שאינו קיים בשנת הסוף (29.2,
  /// ל' בחודש) נחשב כיום האחרון של החודש. null = בלי מגבלת שנים.
  DateTime? get recurringYearsEnd {
    final years = recurringYears;
    if (years == null || years <= 0) return null;
    if (!recurOnHebrew) {
      final year = baseGregorianDate.year + years;
      final month = baseGregorianDate.month;
      final lastDay = DateTime(year, month + 1, 0).day;
      return DateTime(year, month, min(baseGregorianDate.day, lastDay));
    }
    final year = baseJewishYear + years;
    final month = _annualJewishMonth(year) ?? JewishDate.ADAR;
    final end = JewishDate()..setJewishDate(year, month, 1);
    end.setJewishDate(
      year,
      month,
      min(baseJewishDay, end.getDaysInJewishMonth()),
    );
    return _dateOnly(end.getGregorianCalendar());
  }

  const CustomEvent({
    required this.id,
    this.pluginScope,
    required this.title,
    required this.description,
    required this.createdAt,
    required this.baseGregorianDate,
    required this.baseJewishYear,
    required this.baseJewishMonth,
    required this.baseJewishDay,
    required this.recurrenceType,
    this.weeklyDays,
    this.recurringYears,
    this.googleEventId,
    this.eventTime,
    this.endGregorianDate,
    this.recurrenceEndDate,
    this.endTime,
    this.googleColorId,
    this.inheritedColorIndex,
    this.colorIndex,
    this.notificationMinutes,
    this.icsSourceId,
    this.leapAdarMonth,
  });

  // פונקציה שמאפשרת ליצור עותק של אירוע עם שינויים
  CustomEvent copyWith({
    String? id,
    String? title,
    String? description,
    DateTime? createdAt,
    DateTime? baseGregorianDate,
    int? baseJewishYear,
    int? baseJewishMonth,
    int? baseJewishDay,
    RecurrenceType? recurrenceType,
    ValueGetter<List<int>?>? weeklyDays,
    ValueGetter<int?>? recurringYears,
    String? googleEventId,
    ValueGetter<TimeOfDay?>? eventTime,
    // עטוף ב-ValueGetter כדי לאפשר איפוס מפורש ל-null (לביטול טווח)
    ValueGetter<DateTime?>? endGregorianDate,
    ValueGetter<DateTime?>? recurrenceEndDate,
    ValueGetter<TimeOfDay?>? endTime,
    ValueGetter<String?>? googleColorId,
    ValueGetter<int?>? inheritedColorIndex,
    // עטוף ב-ValueGetter כדי לאפשר איפוס מפורש ל-null (הסרת צבע)
    ValueGetter<int?>? colorIndex,
    int? notificationMinutes,
    String? icsSourceId,
    ValueGetter<int?>? leapAdarMonth,
  }) {
    return CustomEvent(
      id: id ?? this.id,
      pluginScope: pluginScope,
      title: title ?? this.title,
      description: description ?? this.description,
      createdAt: createdAt ?? this.createdAt,
      baseGregorianDate: baseGregorianDate ?? this.baseGregorianDate,
      baseJewishYear: baseJewishYear ?? this.baseJewishYear,
      baseJewishMonth: baseJewishMonth ?? this.baseJewishMonth,
      baseJewishDay: baseJewishDay ?? this.baseJewishDay,
      recurrenceType: recurrenceType ?? this.recurrenceType,
      weeklyDays: weeklyDays != null ? weeklyDays() : this.weeklyDays,
      recurringYears: recurringYears != null
          ? recurringYears()
          : this.recurringYears,
      googleEventId: googleEventId ?? this.googleEventId,
      eventTime: eventTime != null ? eventTime() : this.eventTime,
      endGregorianDate: endGregorianDate != null
          ? endGregorianDate()
          : this.endGregorianDate,
      recurrenceEndDate: recurrenceEndDate != null
          ? recurrenceEndDate()
          : this.recurrenceEndDate,
      endTime: endTime != null ? endTime() : this.endTime,
      googleColorId: googleColorId != null
          ? googleColorId()
          : this.googleColorId,
      inheritedColorIndex: inheritedColorIndex != null
          ? inheritedColorIndex()
          : this.inheritedColorIndex,
      colorIndex: colorIndex != null ? colorIndex() : this.colorIndex,
      notificationMinutes: notificationMinutes ?? this.notificationMinutes,
      icsSourceId: icsSourceId ?? this.icsSourceId,
      leapAdarMonth: leapAdarMonth != null
          ? leapAdarMonth()
          : this.leapAdarMonth,
    );
  }

  // המרה ל-JSON לשמירה
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'createdAt': createdAt.millisecondsSinceEpoch,
      'baseGregorianDate': baseGregorianDate.millisecondsSinceEpoch,
      'baseJewishYear': baseJewishYear,
      'baseJewishMonth': baseJewishMonth,
      'baseJewishDay': baseJewishDay,
      'recurrenceType': recurrenceType.index,
      if (weeklyDays != null) 'weeklyDays': weeklyDays,
      'recurringYears': recurringYears,
      'googleEventId': googleEventId,
      'eventTime': eventTime != null
          ? {'hour': eventTime!.hour, 'minute': eventTime!.minute}
          : null,
      'endGregorianDate': endGregorianDate?.millisecondsSinceEpoch,
      'recurrenceEndDate': recurrenceEndDate?.millisecondsSinceEpoch,
      'endTime': endTime != null
          ? {'hour': endTime!.hour, 'minute': endTime!.minute}
          : null,
      'googleColorId': googleColorId,
      'inheritedColorIndex': inheritedColorIndex,
      'colorIndex': colorIndex,
      'notificationMinutes': notificationMinutes,
      'icsSourceId': icsSourceId,
      if (leapAdarMonth != null) 'leapAdarMonth': leapAdarMonth,
    };
  }

  // יצירה מ-JSON לטעינה
  factory CustomEvent.fromJson(Map<String, dynamic> json) {
    RecurrenceType type;
    if (json.containsKey('recurrenceType')) {
      type = RecurrenceType.values[json['recurrenceType'] as int];
    } else {
      // Backward compatibility
      final bool recurring = json['recurring'] as bool? ?? false;
      final bool recurOnHebrew = json['recurOnHebrew'] as bool? ?? true;
      if (!recurring) {
        type = RecurrenceType.none;
      } else {
        type = recurOnHebrew
            ? RecurrenceType.annualHebrew
            : RecurrenceType.annualGregorian;
      }
    }

    TimeOfDay? eventTime;
    if (json.containsKey('eventTime') && json['eventTime'] != null) {
      final timeMap = json['eventTime'] as Map<String, dynamic>;
      eventTime = TimeOfDay(
        hour: timeMap['hour'] as int,
        minute: timeMap['minute'] as int,
      );
    }

    final endMillis = json['endGregorianDate'] as int?;
    DateTime? endGregorianDate = endMillis != null
        ? DateTime.fromMillisecondsSinceEpoch(endMillis)
        : null;
    final recurrenceEndMillis = json['recurrenceEndDate'] as int?;
    DateTime? recurrenceEndDate = recurrenceEndMillis != null
        ? DateTime.fromMillisecondsSinceEpoch(recurrenceEndMillis)
        : null;
    // הגירה מפורמט ישן שבו endGregorianDate שימש כסוף החזרה באירוע חוזר.
    // טווח קצר מהמחזור נועד כמשך האירוע ולכן נשאר כטווח.
    if (!json.containsKey('recurrenceEndDate') &&
        type != RecurrenceType.none &&
        endGregorianDate != null) {
      final base = DateTime.fromMillisecondsSinceEpoch(
        json['baseGregorianDate'] as int,
      );
      final periodEnd = addCalendarDays(base, minRecurrencePeriodDays(type));
      if (!_dateOnly(endGregorianDate).isBefore(periodEnd)) {
        recurrenceEndDate = endGregorianDate;
        endGregorianDate = null;
      }
    }
    TimeOfDay? endTime;
    if (json['endTime'] case final Map<String, dynamic> timeMap) {
      endTime = TimeOfDay(
        hour: timeMap['hour'] as int,
        minute: timeMap['minute'] as int,
      );
    }

    final rawDays = json['weeklyDays'];
    final List<int>? weeklyDays =
        rawDays is List &&
            rawDays.isNotEmpty &&
            rawDays.every(
              (day) =>
                  day is int &&
                  day >= DateTime.monday &&
                  day <= DateTime.sunday,
            )
        ? (rawDays.cast<int>().toSet().toList()..sort())
        : null;

    return CustomEvent(
      id: json['id'] as String,
      title: json['title'] as String,
      description: json['description'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
      baseGregorianDate: DateTime.fromMillisecondsSinceEpoch(
        json['baseGregorianDate'] as int,
      ),
      baseJewishYear: json['baseJewishYear'] as int,
      baseJewishMonth: json['baseJewishMonth'] as int,
      baseJewishDay: json['baseJewishDay'] as int,
      recurrenceType: type,
      weeklyDays: type == RecurrenceType.weekly ? weeklyDays : null,
      recurringYears: json['recurringYears'] as int?,
      googleEventId: json['googleEventId'] as String?,
      eventTime: eventTime,
      endGregorianDate: endGregorianDate,
      recurrenceEndDate: recurrenceEndDate,
      endTime: endTime,
      googleColorId: json['googleColorId'] as String?,
      inheritedColorIndex: json['inheritedColorIndex'] as int?,
      colorIndex: json['colorIndex'] as int?,
      notificationMinutes: json['notificationMinutes'] as int?,
      icsSourceId: json['icsSourceId'] as String?,
      leapAdarMonth: switch (json['leapAdarMonth']) {
        final int month when month == 12 || month == 13 => month,
        _ => null,
      },
    );
  }

  @override
  List<Object?> get props => [
    id,
    pluginScope,
    title,
    description,
    createdAt,
    baseGregorianDate,
    baseJewishYear,
    baseJewishMonth,
    baseJewishDay,
    recurrenceType,
    weeklyDays,
    recurringYears,
    googleEventId,
    eventTime,
    endGregorianDate,
    recurrenceEndDate,
    endTime,
    googleColorId,
    inheritedColorIndex,
    colorIndex,
    notificationMinutes,
    icsSourceId,
    leapAdarMonth,
  ];
}

/// A new unique id for a calendar event.
String generateCalendarEventId() {
  final timestamp = DateTime.now().microsecondsSinceEpoch;
  final random = Random().nextInt(0x7FFFFFFF);
  return 'otzaria_${timestamp}_$random';
}
