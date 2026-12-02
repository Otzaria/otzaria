import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/models/zman_alert_preference.dart';
import 'package:otzaria/tools/calendar/services/calendar_alert_planner.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

const _mealIds = {'fridayRegularMeal', 'melaveMalka'};

void main() {
  tz_data.initializeTimeZones();
  final jerusalem = tz.getLocation('Asia/Jerusalem');

  DateTime nightMidpoint(DateTime day) {
    final sunset = buildZmanimCalendarContext(
      day,
      'ירושלים',
    )!.zmanimCalendar.getSeaLevelSunset()!;
    final nextDay = DateTime(day.year, day.month, day.day + 1);
    final sunrise = buildZmanimCalendarContext(
      nextDay,
      'ירושלים',
    )!.zmanimCalendar.getSeaLevelSunrise()!;
    return sunset.add(
      Duration(
        milliseconds: sunrise.difference(sunset).inMilliseconds ~/ 2,
      ),
    );
  }

  DateTime minute(DateTime value) => value.subtract(
    Duration(
      seconds: value.second,
      milliseconds: value.millisecond,
      microseconds: value.microsecond,
    ),
  );

  List<PlannedAlert> midnightPlan(DateTime now) =>
      CalendarAlertPlanner.planZmanAlerts(
        alerts: const {
          'chatzosLayla': ZmanAlertPreference(
            minutesBefore: 0,
            displayName: 'חצות לילה',
          ),
        },
        city: 'ירושלים',
        now: now,
      ).toList();

  test('Friday meal time starts at nine GRA hours and is opt-in', () {
    final friday = DateTime(2026, 8, 7);
    final times = calculateDailyTimes(friday, 'ירושלים', only: _mealIds);
    expect(
      times,
      contains('fridayRegularMeal'),
      reason: 'The opt-in Friday regular-meal time must be available.',
    );
    final cal = buildZmanimCalendarContext(friday, 'ירושלים')!.zmanimCalendar;
    final sunrise = cal.getElevationAdjustedSunrise()!;
    final sunset = cal.getElevationAdjustedSunset()!;
    final nineHours = sunrise.add(
      Duration(
        milliseconds: (sunset.difference(sunrise).inMilliseconds * 3 / 4)
            .toInt(),
      ),
    );
    expect(times['fridayRegularMeal'], formatZmanTime(nineHours, jerusalem));
    expect(times, isNot(contains('melaveMalka')));
    expect(kDefaultEnabledZmanim.intersection(_mealIds), isEmpty);
    final definition = kZmanimRegistry.firstWhere(
      (d) => d.id == 'fridayRegularMeal',
    );
    expect(definition.fullName, 'הימנעות מסעודה רגילה — תחילת שעה עשירית');
    expect(definition.defaultEnabled, isFalse);
  });

  test('Saturday melave malka uses the following night and is opt-in', () {
    final saturday = DateTime(2026, 8, 8);
    final times = calculateDailyTimes(saturday, 'ירושלים', only: _mealIds);
    expect(
      times,
      contains('melaveMalka'),
      reason: 'The opt-in melave malka time must be available on Saturday.',
    );
    final midpoint = tz.TZDateTime.from(nightMidpoint(saturday), jerusalem);
    expect((midpoint.year, midpoint.month, midpoint.day), (2026, 8, 9));
    expect(times['melaveMalka'], formatZmanTime(midpoint, jerusalem));
    expect(times, isNot(contains('fridayRegularMeal')));
    expect(kDefaultEnabledZmanim.intersection(_mealIds), isEmpty);
    final definition = kZmanimRegistry.firstWhere((d) => d.id == 'melaveMalka');
    expect(definition.fullName, 'מלווה מלכה — עד חצות לכתחילה');
    expect(definition.defaultEnabled, isFalse);
  });

  test('Meal reminders are absent on ordinary weekdays', () {
    for (var offset = 0; offset < 5; offset++) {
      expect(
        calculateDailyTimes(
          DateTime(2026, 8, 9 + offset),
          'ירושלים',
          only: _mealIds,
        ),
        isEmpty,
      );
    }
  });

  test('Meal reminders omit fast and holiday nights with no regular meal', () {
    final fastingFriday = DateTime(2025, 1, 10);
    expect(fastingFriday.weekday, DateTime.friday);
    expect(JewishCalendar.fromDateTime(fastingFriday).isTaanis(), isTrue);
    expect(
      calculateDailyTimes(fastingFriday, 'ירושלים', only: _mealIds),
      isEmpty,
    );

    final tishaBeavEve = DateTime(2025, 8, 2);
    expect(tishaBeavEve.weekday, DateTime.saturday);
    expect(
      JewishCalendar.fromDateTime(DateTime(2025, 8, 3)).getYomTovIndex(),
      JewishCalendar.TISHA_BEAV,
    );
    expect(
      calculateDailyTimes(tishaBeavEve, 'ירושלים', only: _mealIds),
      isEmpty,
    );
    // The existing Saturday-to-weekday rule excludes a Yom Tov beginning tonight.
    expect(
      calculateDailyTimes(DateTime(2025, 4, 12), 'ירושלים', only: _mealIds),
      isEmpty,
    );
  });

  test('Midnight alert retains the following civil date', () {
    final saturday = DateTime(2026, 8, 8);
    final expectedId = CalendarAlertPlanner.zmanNotificationId(
      'chatzosLayla',
      saturday,
    );
    final candidates = midnightPlan(tz.TZDateTime(jerusalem, 2026, 8, 8, 10))
        .where((alert) => alert.id == expectedId)
        .toList();
    expect(
      candidates,
      hasLength(1),
      reason:
          'The midnight alert must retain Saturday as its logical source day.',
    );
    final expected = minute(
      tz.TZDateTime.from(nightMidpoint(saturday), jerusalem),
    );
    expect(candidates.single.eventDate, expected);
    expect((expected.year, expected.month, expected.day), (2026, 8, 9));
  });

  test('Midnight alert remains available after civil midnight', () {
    final saturday = DateTime(2026, 8, 8);
    final expectedId = CalendarAlertPlanner.zmanNotificationId(
      'chatzosLayla',
      saturday,
    );
    final candidates = midnightPlan(tz.TZDateTime(jerusalem, 2026, 8, 9, 0, 10))
        .where((alert) => alert.id == expectedId)
        .toList();
    expect(
      candidates,
      hasLength(1),
      reason:
          'The previous logical day must remain eligible after civil midnight.',
    );
    expect(
      candidates.single.eventDate,
      minute(tz.TZDateTime.from(nightMidpoint(saturday), jerusalem)),
    );
  });

  test('Winter midnight remains on the same civil day', () {
    final saturday = DateTime(2026, 11, 7);
    final expected = minute(
      tz.TZDateTime.from(nightMidpoint(saturday), jerusalem),
    );
    expect((expected.year, expected.month, expected.day), (2026, 11, 7));
    final id = CalendarAlertPlanner.zmanNotificationId(
      'chatzosLayla',
      saturday,
    );
    final candidates = midnightPlan(tz.TZDateTime(jerusalem, 2026, 11, 7, 20))
        .where((alert) => alert.id == id)
        .toList();
    expect(candidates, hasLength(1));
    expect(candidates.single.eventDate, expected);
  });

  test(
    'Melave malka alerts occur only on the corresponding Saturday night',
    () {
      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: const {
          'melaveMalka': ZmanAlertPreference(
            minutesBefore: 0,
            displayName: 'מלווה מלכה',
          ),
        },
        city: 'ירושלים',
        now: tz.TZDateTime(jerusalem, 2026, 8, 1, 10),
      ).toList();
      expect(
        plan,
        isNotEmpty,
        reason: 'At least one enabled Saturday melave malka reminder must be planned.',
      );
      for (final alert in plan) {
        final local = tz.TZDateTime.from(alert.eventDate, jerusalem);
        expect(local.weekday, DateTime.sunday);
        final sourceDay = DateTime(local.year, local.month, local.day - 1);
        expect(sourceDay.weekday, DateTime.saturday);
        expect(
          alert.id,
          CalendarAlertPlanner.zmanNotificationId('melaveMalka', sourceDay),
        );
        expect(
          alert.eventDate,
          minute(tz.TZDateTime.from(nightMidpoint(sourceDay), jerusalem)),
        );
      }
    },
  );
}
