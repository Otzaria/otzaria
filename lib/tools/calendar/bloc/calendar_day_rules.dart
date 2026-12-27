part of 'calendar_cubit.dart';

/// Computes the next Jewish month preserving correct leap year Adar I/II logic
/// Year changes ONLY when moving from Elul (6) -> Tishrei (7)
JewishDate _computeNextJewishMonth(JewishDate current) {
  final y = current.getJewishYear();
  final m = current.getJewishMonth();
  final leap = current.isJewishLeapYear();
  final JewishDate next = JewishDate();

  if (m == 6) {
    // Elul -> Tishrei, year increments
    next.setJewishDate(y + 1, 7, 1);
  } else if (leap && m == 12) {
    // Adar I -> Adar II (same year)
    next.setJewishDate(y, 13, 1);
  } else if ((!leap && m == 12) || m == 13) {
    // Adar (non-leap) or Adar II (leap) -> Nissan (same year)
    next.setJewishDate(y, 1, 1);
  } else {
    next.setJewishDate(y, m + 1, 1);
  }
  return next;
}

/// Computes the previous Jewish month with proper year boundary handling
/// Year changes ONLY when moving from Tishrei (7) -> Elul (6)
JewishDate _computePreviousJewishMonth(JewishDate current) {
  final y = current.getJewishYear();
  final m = current.getJewishMonth();
  final leap = current.isJewishLeapYear();
  final JewishDate prev = JewishDate();

  if (m == 7) {
    // Tishrei -> Elul, year decrements
    prev.setJewishDate(y - 1, 6, 1);
  } else if (leap && m == 13) {
    // Adar II -> Adar I (same year)
    prev.setJewishDate(y, 12, 1);
  } else if (m == 1) {
    // Nissan -> Adar (same year, depending on leap)
    final lastMonthThisYear = leap ? 13 : 12;
    prev.setJewishDate(y, lastMonthThisYear, 1);
  } else {
    prev.setJewishDate(y, m - 1, 1);
  }
  return prev;
}

bool _isCityInIsrael(String cityName) {
  return calendar_location.isCityInIsrael(cityName);
}

Map<String, dynamic>? _getCityData(String cityName) {
  return calendar_location.getCityData(cityName);
}

// Calculate daily times function
Map<String, String> _calculateDailyTimes(DateTime date, String city) {
  return zmanim_helpers.calculateDailyTimes(date, city);
}

// Helper functions for CalendarType conversion
CalendarType _stringToCalendarType(String value) {
  switch (value) {
    case 'hebrew':
      return CalendarType.hebrew;
    case 'gregorian':
      return CalendarType.gregorian;
    case 'combined':
    default:
      return CalendarType.combined;
  }
}

String _calendarTypeToString(CalendarType type) {
  switch (type) {
    case CalendarType.hebrew:
      return 'hebrew';
    case CalendarType.gregorian:
      return 'gregorian';
    case CalendarType.combined:
      return 'combined';
  }
}

/// חישוב זמני היום ומועד הרענון ברקע, כדי שקריאות אזור הזמן של Windows
/// לא יחסמו את ה-UI לאחר יציאה משינה.
Future<
  ({DateTime today, Map<String, String>? dailyTimes, DateTime nextRefresh})
>
computeCalendarTodayRefresh({
  required String city,
  required CalendarDayTransition transition,
  required DateTime previousToday,
}) => Isolate.run(() {
  NotificationService.initializeTimeZones();
  final today = resolveCalendarDayForTransition(
    now: DateTime.now(),
    city: city,
    transition: transition,
  );
  return (
    today: today,
    dailyTimes: _isSameDateOnly(today, previousToday)
        ? null
        : _calculateDailyTimes(today, city),
    nextRefresh: nextCalendarTodayRefreshTime(
      now: DateTime.now(),
      city: city,
      transition: transition,
    ),
  );
});

/// מחזירה את היום הלוחי לפי זמן מעבר היום שנבחר והעיר הנוכחית.
DateTime resolveCalendarDayForTransition({
  required DateTime now,
  required String city,
  required CalendarDayTransition transition,
}) {
  final cityData = _getCityData(city);
  final timeZoneId = cityData?['timezone'] as String? ?? 'Asia/Jerusalem';
  final tzLocation = tz.getLocation(timeZoneId);
  final nowInCity = tz.TZDateTime.from(now, tzLocation);
  final civilToday = DateTime(
    nowInCity.year,
    nowInCity.month,
    nowInCity.day,
  );

  if (transition == CalendarDayTransition.midnight) {
    return civilToday;
  }

  final transitionTime = _calculateDayTransitionTime(
    civilToday,
    city,
    transition,
  );
  if (transitionTime == null) {
    return civilToday;
  }

  final transitionInCity = tz.TZDateTime.from(transitionTime, tzLocation);
  if (nowInCity.isBefore(transitionInCity)) {
    return civilToday;
  }

  return addCalendarDays(civilToday, 1);
}

/// ממירה מחרוזת שמורה להגדרת מעבר היום, עם ברירת מחדל לשקיעה.
CalendarDayTransition calendarDayTransitionFromString(String value) {
  switch (value) {
    case 'tzais':
      return CalendarDayTransition.tzais;
    case 'rabbeinuTam':
      return CalendarDayTransition.rabbeinuTam;
    case 'midnight':
      return CalendarDayTransition.midnight;
    case 'sunset':
    default:
      return CalendarDayTransition.sunset;
  }
}

/// ממירה את הגדרת מעבר היום למחרוזת לשמירה בהגדרות.
String calendarDayTransitionToString(CalendarDayTransition transition) {
  switch (transition) {
    case CalendarDayTransition.sunset:
      return 'sunset';
    case CalendarDayTransition.tzais:
      return 'tzais';
    case CalendarDayTransition.rabbeinuTam:
      return 'rabbeinuTam';
    case CalendarDayTransition.midnight:
      return 'midnight';
  }
}

/// בודקת אם יש להציג את התאריך העברי העליון בנוסח "אור ל...".
bool shouldShowOhrPrefixForCalendarHeader({
  required CalendarState state,
  DateTime? now,
}) {
  if (!_isSameDateOnly(state.selectedGregorianDate, state.todayGregorianDate)) {
    return false;
  }

  final cityData = _getCityData(state.selectedCity);
  if (cityData == null) return false;

  final timeZoneId = cityData['timezone'] as String? ?? 'Asia/Jerusalem';
  final tzLocation = tz.getLocation(timeZoneId);
  final nowInCity = now == null
      ? tz.TZDateTime.now(tzLocation)
      : tz.TZDateTime.from(now, tzLocation);
  final alos90 = _calculateAlos90(
    state.todayGregorianDate,
    state.selectedCity,
  );
  if (alos90 == null) return false;

  return nowInCity.isBefore(tz.TZDateTime.from(alos90, tzLocation));
}

/// מחזירה את זמן הרענון הבא לסימון "היום" ולתצוגת "אור ל...".
DateTime nextCalendarTodayRefreshTime({
  required DateTime now,
  required String city,
  required CalendarDayTransition transition,
}) {
  final cityData = _getCityData(city);
  final timeZoneId = cityData?['timezone'] as String? ?? 'Asia/Jerusalem';
  final tzLocation = tz.getLocation(timeZoneId);
  final nowInCity = tz.TZDateTime.from(now, tzLocation);
  final civilToday = DateTime(
    nowInCity.year,
    nowInCity.month,
    nowInCity.day,
  );
  final candidates = <DateTime>[];

  for (int dayOffset = 0; dayOffset <= 1; dayOffset++) {
    final date = addCalendarDays(civilToday, dayOffset);
    final alos90 = _calculateAlos90(date, city);
    if (alos90 != null) {
      candidates.add(tz.TZDateTime.from(alos90, tzLocation));
    }

    if (transition == CalendarDayTransition.midnight) {
      final nextDate = addCalendarDays(date, 1);
      candidates.add(
        tz.TZDateTime(
          tzLocation,
          nextDate.year,
          nextDate.month,
          nextDate.day,
        ),
      );
    } else {
      final transitionTime = _calculateDayTransitionTime(
        date,
        city,
        transition,
      );
      if (transitionTime != null) {
        candidates.add(tz.TZDateTime.from(transitionTime, tzLocation));
      }
    }
  }

  candidates.sort();
  for (final candidate in candidates) {
    if (candidate.isAfter(nowInCity)) {
      return candidate.add(const Duration(seconds: 2));
    }
  }

  return now.add(const Duration(hours: 1));
}

DateTime? _calculateDayTransitionTime(
  DateTime date,
  String city,
  CalendarDayTransition transition,
) {
  final context = zmanim_helpers.buildZmanimCalendarContext(date, city);
  if (context == null) return null;
  final zmanimCalendar = context.zmanimCalendar;
  switch (transition) {
    case CalendarDayTransition.sunset:
      return zmanimCalendar.getSunset();
    case CalendarDayTransition.tzais:
      return zmanimCalendar.getTzais();
    case CalendarDayTransition.rabbeinuTam:
      final sunset = zmanimCalendar.getSunset();
      return sunset?.add(const Duration(minutes: 72));
    case CalendarDayTransition.midnight:
      return null;
  }
}

DateTime? _calculateAlos90(DateTime date, String city) {
  final context = zmanim_helpers.buildZmanimCalendarContext(date, city);
  final sunrise = context?.zmanimCalendar.getSunrise();
  return sunrise?.subtract(const Duration(minutes: 90));
}

bool _isSameDateOnly(DateTime first, DateTime second) {
  return first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;
}
