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

  DateTime fourthNightHour(DateTime day, {String city = 'ירושלים'}) {
    final sunset = buildZmanimCalendarContext(
      day,
      city,
    )!.zmanimCalendar.getSeaLevelSunset()!;
    final sunrise = buildZmanimCalendarContext(
      DateTime(day.year, day.month, day.day + 1),
      city,
    )!.zmanimCalendar.getSeaLevelSunrise()!;
    return sunset.add(
      Duration(milliseconds: sunrise.difference(sunset).inMilliseconds ~/ 3),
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

  for (final saturday in [DateTime(2026, 8, 8), DateTime(2026, 11, 7)]) {
    test(
      'Melave malka ends the fourth proportional night hour on $saturday',
      () {
        final times = calculateDailyZmanim(saturday, 'ירושלים', only: _mealIds);
        expect(times, contains('melaveMalka'));
        final expected = tz.TZDateTime.from(
          fourthNightHour(saturday),
          jerusalem,
        );
        final actual = times['melaveMalka']!;
        expect(actual.instant, isNotNull);
        expect(
          actual.instant!.difference(expected).inMilliseconds.abs(),
          lessThanOrEqualTo(1),
        );
        expect(actual.label, formatZmanTime(expected, jerusalem));
        expect(
          (expected.year, expected.month, expected.day),
          (saturday.year, saturday.month, saturday.day),
        );
        final sunset = buildZmanimCalendarContext(
          saturday,
          'ירושלים',
        )!.zmanimCalendar.getSeaLevelSunset()!;
        expect(actual.instant!.isAfter(sunset), isTrue);
        expect(actual.instant!.isBefore(nightMidpoint(saturday)), isTrue);
        expect(
          actual.instant!.difference(sunset).inMinutes,
          isNot(const Duration(hours: 4).inMinutes),
        );
        expect(times, isNot(contains('fridayRegularMeal')));
        expect(kDefaultEnabledZmanim.intersection(_mealIds), isEmpty);
        final definition = kZmanimRegistry.firstWhere(
          (d) => d.id == 'melaveMalka',
        );
        expect(definition.fullName, 'מלווה מלכה לכתחילה — סוף שעה רביעית');
        expect(definition.defaultEnabled, isFalse);
      },
    );
  }

  test('Melave malka uses the next civil sunrise across both DST changes', () {
    final newYork = tz.getLocation('America/New_York');
    for (final saturday in [
      tz.TZDateTime(newYork, 2026, 3, 7, 23, 30),
      tz.TZDateTime(newYork, 2026, 10, 31, 0, 30),
    ]) {
      final nextMorning = tz.TZDateTime(
        newYork,
        saturday.year,
        saturday.month,
        saturday.day + 1,
        8,
      );
      expect(saturday.timeZoneOffset, isNot(nextMorning.timeZoneOffset));
      final expected = fourthNightHour(saturday, city: 'ניו יורק');
      final actual = calculateDailyZmanim(
        saturday,
        'ניו יורק',
        only: const {'melaveMalka'},
      )['melaveMalka']!;
      expect(actual.instant, isNotNull);
      expect(
        actual.instant!.difference(expected).inMilliseconds.abs(),
        lessThanOrEqualTo(1),
      );
      expect(actual.label, formatZmanTime(expected, newYork));
    }
  });

  test('Coordinate meal times omit nights with unavailable sunset', () {
    for (final saturday in [DateTime(2026, 6, 20), DateTime(2026, 12, 19)]) {
      final context = buildZmanimCalendarContextForCoordinates(
        saturday,
        latitude: 90,
        longitude: 18.9553,
        timeZoneId: 'Europe/Oslo',
      );
      expect(context.zmanimCalendar.getSeaLevelSunset(), isNull);
      expect(
        calculateDailyTimesForCoordinates(
          saturday,
          latitude: 90,
          longitude: 18.9553,
          timeZoneId: 'Europe/Oslo',
        ),
        isNot(contains('melaveMalka')),
      );
    }
  });

  test('Coordinate meal times use the same fourth-hour calculation', () {
    final saturday = DateTime(2026, 8, 8);
    final times = calculateDailyTimesForCoordinates(
      saturday,
      latitude: 40.7128,
      longitude: -74.0060,
      timeZoneId: 'America/New_York',
    );
    final sunset = buildZmanimCalendarContextForCoordinates(
      saturday,
      latitude: 40.7128,
      longitude: -74.0060,
      timeZoneId: 'America/New_York',
    ).zmanimCalendar.getSeaLevelSunset()!;
    final sunrise = buildZmanimCalendarContextForCoordinates(
      DateTime(2026, 8, 9),
      latitude: 40.7128,
      longitude: -74.0060,
      timeZoneId: 'America/New_York',
    ).zmanimCalendar.getSeaLevelSunrise()!;
    final expected = sunset.add(
      Duration(milliseconds: sunrise.difference(sunset).inMilliseconds ~/ 3),
    );
    expect(
      times['melaveMalka'],
      formatZmanTime(expected, tz.getLocation('America/New_York')),
    );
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
            minutesBefore: 20,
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
        expect(local.weekday, DateTime.saturday);
        final sourceDay = DateTime(local.year, local.month, local.day);
        expect(sourceDay.weekday, DateTime.saturday);
        expect(
          alert.id,
          CalendarAlertPlanner.zmanNotificationId('melaveMalka', sourceDay),
        );
        expect(
          alert.eventDate,
          minute(tz.TZDateTime.from(fourthNightHour(sourceDay), jerusalem)),
        );
        expect(alert.reminderMinutes, 20);
      }
      expect(plan.map((alert) => alert.id).toSet(), hasLength(plan.length));
    },
  );

  test('Helsinki melave malka retains Saturday after civil midnight', () {
    const city = 'הלסינקי';
    final helsinki = tz.getLocation('Europe/Helsinki');
    final saturday = DateTime.utc(2026, 6, 20);
    final expected = minute(
      tz.TZDateTime.from(fourthNightHour(saturday, city: city), helsinki),
    );
    expect(expected.weekday, DateTime.sunday);
    final now = tz.TZDateTime(helsinki, 2026, 6, 21, 0, 5);
    expect(now.isBefore(expected), isTrue);

    final alert = CalendarAlertPlanner.planZmanAlerts(
      alerts: const {
        'melaveMalka': ZmanAlertPreference(
          minutesBefore: 0,
          displayName: 'מלווה מלכה',
        ),
      },
      city: city,
      now: now,
    ).first;
    expect(alert.eventDate, expected);
    expect(
      alert.id,
      CalendarAlertPlanner.zmanNotificationId('melaveMalka', saturday),
    );
  });

  test(
    'Melave malka does not leave a midnight alert after its time passed',
    () {
      final id = CalendarAlertPlanner.zmanNotificationId(
        'melaveMalka',
        DateTime(2026, 8, 8),
      );
      for (final now in [
        tz.TZDateTime(jerusalem, 2026, 8, 8, 23, 50),
        tz.TZDateTime(jerusalem, 2026, 8, 9, 0, 10),
      ]) {
        final plan = CalendarAlertPlanner.planZmanAlerts(
          alerts: const {
            'melaveMalka': ZmanAlertPreference(
              minutesBefore: 0,
              displayName: 'מלווה מלכה',
            ),
          },
          city: 'ירושלים',
          now: now,
        );
        expect(plan.where((alert) => alert.id == id), isEmpty);
      }
    },
  );
}
