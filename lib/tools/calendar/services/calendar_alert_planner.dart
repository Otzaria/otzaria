import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart'
    as zmanim_helpers;
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/models/calendar_location.dart'
    as calendar_location;
import 'package:otzaria/tools/calendar/models/zman_alert_preference.dart';
import 'package:otzaria/tools/calendar/models/zman_definition.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

/// התראת מערכת אחת שהתוכנית דורשת שתהיה מתוזמנת.
@immutable
class PlannedAlert {
  const PlannedAlert({
    required this.id,
    required this.title,
    required this.body,
    required this.eventDate,
    required this.reminderMinutes,
    required this.soundEnabled,
  });

  final int id;
  final String title;
  final String body;
  final DateTime eventDate;
  final int reminderMinutes;
  final bool soundEnabled;

  @override
  bool operator ==(Object other) =>
      other is PlannedAlert &&
      other.id == id &&
      other.title == title &&
      other.body == body &&
      other.eventDate == eventDate &&
      other.reminderMinutes == reminderMinutes &&
      other.soundEnabled == soundEnabled;

  @override
  int get hashCode =>
      Object.hash(id, title, body, eventDate, reminderMinutes, soundEnabled);
}

/// מחשב אילו התראות לוח שנה צריכות להיות מתוזמנות, בלי לגעת במערכת.
///
/// ⚠️ המזהים מחושבים מ-[String.hashCode], כמו בגרסאות קודמות: שינוי בנוסחה
/// היה משאיר התראות ישנות שאי אפשר לבטל.
abstract final class CalendarAlertPlanner {
  static const int zmanScheduleDaysAhead = 45;
  // גם לאחר חודש בלי היום המבוקש, המרווח הבא בין מופעים יכול להגיע ל־61 יום.
  static const int eventScheduleDaysAhead = 62;

  /// תזכורות לאירועים מ-[now] והלאה. [events] הם אירועי משתמש ותוספים יחד.
  static List<PlannedAlert> planEventReminders({
    required List<CustomEvent> events,
    required bool enabled,
    required int defaultMinutes,
    required bool soundEnabled,
    required DateTime now,
  }) {
    if (!enabled) return const [];
    final plan = <PlannedAlert>[];

    void add(CustomEvent event, int id, DateTime eventDateTime) {
      if (!eventDateTime.isAfter(now)) return;
      final reminderMinutes = event.notificationMinutes ?? defaultMinutes;
      if (NotificationService.resolveScheduleTime(
            eventDate: eventDateTime,
            reminderMinutes: reminderMinutes,
            now: now,
          ) ==
          null) {
        return;
      }
      plan.add(
        PlannedAlert(
          id: id,
          title: event.title,
          body: event.description,
          eventDate: eventDateTime,
          reminderMinutes: reminderMinutes,
          soundEnabled: soundEnabled,
        ),
      );
    }

    for (final event in events) {
      if (!event.recurring) {
        final base = event.baseGregorianDate;
        final time = event.eventTime;
        // בלי שעה: צהריים, כדי שתזכורת "יום לפני" לא תיפול בלילה.
        add(
          event,
          event.id.hashCode,
          DateTime(
            base.year,
            base.month,
            base.day,
            time?.hour ?? 12,
            time?.minute ?? 0,
          ),
        );
        continue;
      }
      // שנתי: השנה והבאה; שבועי/חודשי: כל יום בחלון הקרוב שבו מתחיל מופע.
      final annual =
          event.recurrenceType == RecurrenceType.annualGregorian ||
          event.recurrenceType == RecurrenceType.annualHebrew;
      final candidates = annual ? 2 : eventScheduleDaysAhead + 1;
      for (int i = 0; i < candidates; i++) {
        final occurrenceDate = event.occurrenceCandidate(now, i);
        if (occurrenceDate == null) continue;
        if (!event.startsOccurrenceOn(occurrenceDate)) continue;
        final time = event.eventTime;
        add(
          event,
          '${event.id}${occurrenceDate.year}${occurrenceDate.month}${occurrenceDate.day}'
              .hashCode,
          DateTime(
            occurrenceDate.year,
            occurrenceDate.month,
            occurrenceDate.day,
            time?.hour ?? 0,
            time?.minute ?? 0,
          ),
        );
      }
    }
    return plan;
  }

  /// [planEventReminders] ב-isolate נפרד: כל אירוע חוזר בונה עשרות תאריכים
  /// מקומיים, וכל אחד קורא לאזור הזמן של מערכת ההפעלה (#6543).
  static Future<List<PlannedAlert>> planEventRemindersInBackground({
    required List<CustomEvent> events,
    required bool enabled,
    required int defaultMinutes,
    required bool soundEnabled,
    required DateTime now,
  }) async {
    if (!enabled || events.isEmpty) return const [];
    return Isolate.run(
      () => planEventReminders(
        events: events,
        enabled: enabled,
        defaultMinutes: defaultMinutes,
        soundEnabled: soundEnabled,
        now: now,
      ),
    );
  }

  /// [planZmanAlerts] ב-isolate נפרד: החישוב קורא לאזור הזמן של מערכת ההפעלה
  /// בכל תאריך, ובמחשב עמוס זה תקע את ה-UI לעשרות שניות (#5157).
  static Future<List<PlannedAlert>> planZmanAlertsInBackground({
    required Map<String, ZmanAlertPreference> alerts,
    required String city,
    required DateTime now,
    required bool twelveHourClock,
  }) async {
    if (alerts.isEmpty) return const [];
    return Isolate.run(() {
      NotificationService.initializeTimeZones();
      return planZmanAlerts(
        alerts: alerts,
        city: city,
        now: now,
        twelveHourClock: twelveHourClock,
      ).toList();
    });
  }

  /// התראות זמני היום ל-[city] בחלון המתגלגל.
  static Iterable<PlannedAlert> planZmanAlerts({
    required Map<String, ZmanAlertPreference> alerts,
    required String city,
    required DateTime now,
    bool twelveHourClock = false,
    // A single calculation supplies both the display label and actual date.
    Map<String, CalculatedZman> Function(DateTime, String, {Set<String>? only})?
    dailyZmanimProvider,
  }) sync* {
    if (alerts.isEmpty) return;
    final calculateDailyZmanim =
        dailyZmanimProvider ?? zmanim_helpers.calculateDailyZmanim;
    final requestedTimeIds = alerts.keys.toSet();
    // Keep results only for this planning session. Multiple alerts should
    // share each day's expensive calculation without retaining data globally.
    final perDayTimes = List<Map<String, CalculatedZman>?>.filled(
      zmanScheduleDaysAhead + 2,
      null,
    );
    final cityData = calendar_location.getCityData(city);
    final location = tz.getLocation(
      cityData?['timezone'] as String? ?? 'Asia/Jerusalem',
    );
    final nowInCity = tz.TZDateTime.from(now, location);
    // תאריך לוח של העיר, שאינו תלוי במעברי השעון של המכשיר.
    final today = DateTime.utc(nowInCity.year, nowInCity.month, nowInCity.day);

    for (final entry in alerts.entries) {
      final timeId = entry.key;
      final pref = entry.value;
      // The preceding logical day can still have an upcoming midnight zman.
      for (int i = -1; i <= zmanScheduleDaysAhead; i++) {
        final d = DateTime.utc(today.year, today.month, today.day + i);
        final daily = perDayTimes[i + 1] ??= calculateDailyZmanim(
          d,
          city,
          only: requestedTimeIds,
        );
        final calculated = daily[timeId];
        final instant = calculated?.instant;
        if (calculated == null || instant == null) continue;
        final timeStr = calculated.label;
        final localTime = tz.TZDateTime.from(instant, location);
        // Keep the established minute precision without rebuilding a wall time
        // on the wrong date or choosing a different offset at a DST fold.
        final eventDt = localTime.subtract(
          Duration(
            seconds: localTime.second,
            milliseconds: localTime.millisecond,
            microseconds: localTime.microsecond,
          ),
        );
        if (NotificationService.resolveScheduleTime(
              eventDate: eventDt,
              reminderMinutes: pref.minutesBefore,
              now: now,
            ) ==
            null) {
          continue;
        }
        final shownTime = zmanim_helpers
            .zmanTimeForDisplay(
              timeStr.replaceFirst(RegExp('[.:](?=\u2069)'), ''),
              twelveHourClock: twelveHourClock,
            )
            .replaceAll(RegExp('[\u2066\u2069]'), '');
        yield PlannedAlert(
          id: zmanNotificationId(timeId, d),
          title: 'תזכורת: ${pref.displayName}',
          body:
              'בעוד ${formatMinutesBefore(pref.minutesBefore)} ${pref.displayName} ($shownTime)',
          eventDate: eventDt,
          reminderMinutes: pref.minutesBefore,
          soundEnabled: true,
        );
      }
    }
  }

  static int zmanNotificationId(String timeId, DateTime date) {
    final y = date.year.toString();
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$timeId|$y$m$d'.hashCode & 0x7fffffff;
  }

  static String formatMinutesBefore(int minutes) {
    if (minutes <= 0) return 'עכשיו';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h > 0 && m > 0) return '$h שעות ו-$m דקות';
    if (h > 0) return '$h שעות';
    return '$m דקות';
  }
}
