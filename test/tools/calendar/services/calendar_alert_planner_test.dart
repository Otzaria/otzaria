import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/models/zman_alert_preference.dart';
import 'package:otzaria/tools/calendar/models/zman_definition.dart';
import 'package:otzaria/tools/calendar/services/calendar_alert_planner.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

CustomEvent _event(
  String id, {
  required DateTime date,
  RecurrenceType recurrence = RecurrenceType.none,
  TimeOfDay? time,
  int? minutes,
}) => CustomEvent(
  id: id,
  title: 'אירוע $id',
  description: 'תיאור',
  createdAt: DateTime(2026),
  baseGregorianDate: date,
  baseJewishYear: 5787,
  baseJewishMonth: 7,
  baseJewishDay: 1,
  recurrenceType: recurrence,
  recurringYears: null,
  eventTime: time,
  notificationMinutes: minutes,
);

void main() {
  tz_data.initializeTimeZones();

  int zmanId(String timeId, DateTime date) =>
      '$timeId|${date.year}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}'
          .hashCode &
      0x7fffffff;

  group('planZmanAlerts', () {
    // החלון חוצה את סוף שעון הקיץ בישראל (25.10.2026).
    final now = DateTime(2026, 10, 20, 0, 1);
    const alerts = {
      'sunrise': ZmanAlertPreference(minutesBefore: 15, displayName: 'הנץ'),
    };

    test(
      'civil planning includes dates skipped by the device timezone',
      () {
        final plannedDates = <int>{};
        CalendarAlertPlanner.planZmanAlerts(
          alerts: alerts,
          city: 'ירושלים',
          now: DateTime.utc(2011, 12, 29, 23),
          dailyZmanimProvider: (date, city, {only}) {
            if (date.month == 12) plannedDates.add(date.day);
            return {};
          },
        ).toList();
        expect(plannedDates, containsAll([29, 30, 31]));
      },
      skip: DateTime(2011, 12, 30).day == 30
          ? 'requires TZ=Pacific/Apia'
          : null,
    );

    test('multiple alert types share one selected calculation per date', () {
      final callsByDay = <int, int>{};
      final selectedIds = <Set<String>>[];
      Map<String, CalculatedZman> fakeDailyTimes(
        DateTime date,
        String city, {
        Set<String>? only,
      }) {
        expect(city, 'ירושלים');
        selectedIds.add(Set<String>.of(only!));
        callsByDay.update(
          date.millisecondsSinceEpoch,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        return {
          'first': CalculatedZman(
            label: '\u206608:00.\u2069',
            instant: tz.TZDateTime(
              tz.getLocation('Asia/Jerusalem'),
              date.year,
              date.month,
              date.day,
              8,
            ),
          ),
          'second': CalculatedZman(
            label: '\u206618:00:\u2069',
            instant: tz.TZDateTime(
              tz.getLocation('Asia/Jerusalem'),
              date.year,
              date.month,
              date.day,
              18,
              0,
              45,
            ),
          ),
        };
      }

      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: const {
          'first': ZmanAlertPreference(minutesBefore: 0, displayName: 'First'),
          'second': ZmanAlertPreference(
            minutesBefore: 0,
            displayName: 'Second',
          ),
        },
        city: 'ירושלים',
        now: DateTime(2026, 1, 1),
        dailyZmanimProvider: fakeDailyTimes,
      ).toList();

      expect(
        plan,
        hasLength(2 * (CalendarAlertPlanner.zmanScheduleDaysAhead + 1)),
      );
      expect(callsByDay.length, CalendarAlertPlanner.zmanScheduleDaysAhead + 2);
      expect(callsByDay.values.every((count) => count == 1), isTrue);
      expect(
        selectedIds.every(
          (ids) =>
              ids.length == 2 &&
              ids.contains('first') &&
              ids.contains('second'),
        ),
        isTrue,
      );
      expect(plan.first.body, contains('(08:00)'));
      expect(
        plan[CalendarAlertPlanner.zmanScheduleDaysAhead + 1].body,
        contains('(18:00)'),
      );
    });

    test('the selected city determines the first logical day', () {
      final newYork = tz.getLocation('America/New_York');
      final calls = <DateTime>[];
      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: const {
          'late': ZmanAlertPreference(minutesBefore: 0, displayName: 'Late'),
        },
        city: 'ניו יורק',
        now: DateTime.utc(2026, 7, 1, 2),
        dailyZmanimProvider: (date, city, {only}) {
          calls.add(date);
          if (date.year != 2026 || date.month != 6 || date.day != 30) {
            return const {};
          }
          return {
            'late': CalculatedZman(
              label: '22:30',
              instant: tz.TZDateTime(newYork, 2026, 6, 30, 22, 30),
            ),
          };
        },
      ).toList();

      expect(calls, hasLength(CalendarAlertPlanner.zmanScheduleDaysAhead + 2));
      expect(
        (calls.first.year, calls.first.month, calls.first.day),
        (2026, 6, 29),
      );
      expect(plan, hasLength(1));
      expect(plan.single.eventDate.toUtc(), DateTime.utc(2026, 7, 1, 2, 30));
      expect(plan.single.id, zmanId('late', DateTime(2026, 6, 30)));
    });

    test('both instants in a repeated clock hour retain their UTC offset', () {
      final newYork = tz.getLocation('America/New_York');
      final instants = {
        'early': tz.TZDateTime.from(
          DateTime.utc(2026, 11, 1, 5, 30, 45),
          newYork,
        ),
        'late': tz.TZDateTime.from(
          DateTime.utc(2026, 11, 1, 6, 30, 45),
          newYork,
        ),
      };
      expect(instants.values.map((time) => (time.hour, time.minute)), [
        (1, 30),
        (1, 30),
      ]);
      expect(
        instants['early']!.timeZoneOffset,
        isNot(instants['late']!.timeZoneOffset),
      );
      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: const {
          'early': ZmanAlertPreference(minutesBefore: 0, displayName: 'Early'),
          'late': ZmanAlertPreference(minutesBefore: 0, displayName: 'Late'),
        },
        city: 'ניו יורק',
        now: DateTime.utc(2026, 11, 1, 4),
        dailyZmanimProvider: (date, city, {only}) {
          if (date.year != 2026 || date.month != 11 || date.day != 1) {
            return const {};
          }
          return {
            for (final entry in instants.entries)
              entry.key: CalculatedZman(label: '01:30', instant: entry.value),
          };
        },
      ).toList();

      expect(plan.map((alert) => alert.eventDate.toUtc()), [
        DateTime.utc(2026, 11, 1, 5, 30),
        DateTime.utc(2026, 11, 1, 6, 30),
      ]);
      expect(plan.map((alert) => alert.id), [
        zmanId('early', DateTime(2026, 11, 1)),
        zmanId('late', DateTime(2026, 11, 1)),
      ]);
    });

    test('formatted Hebrew dates never become naive alert instants', () {
      final date = DateTime(2026, 8, 8);
      const ids = {'sunset', 'chatzosLayla', 'tchilasKidushLevana3'};
      final detailed = calculateDailyZmanim(date, 'ירושלים', only: ids);
      expect({
        for (final e in detailed.entries) e.key: e.value.label,
      }, calculateDailyTimes(date, 'ירושלים', only: ids));
      expect(detailed['sunset']!.instant, isNotNull);
      expect(detailed['chatzosLayla']!.instant, isNotNull);
      expect(detailed, contains('tchilasKidushLevana3'));
      expect(detailed['tchilasKidushLevana3']!.instant, isNull);
      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: const {
          'dateLabel': ZmanAlertPreference(
            minutesBefore: 0,
            displayName: 'Date',
          ),
        },
        city: 'ירושלים',
        now: date,
        dailyZmanimProvider: (date, city, {only}) => const {
          'dateLabel': CalculatedZman(label: 'ליל שבת ט״ז לחודש 02:37'),
        },
      );
      expect(plan, isEmpty);
    });

    test('every calendar day of the window is planned once', () {
      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: alerts,
        city: 'ירושלים',
        now: now,
      ).toList();

      expect(
        [for (final a in plan) DateUtils.dateOnly(a.eventDate)],
        [for (var i = 0; i <= 45; i++) DateTime(2026, 10, 20 + i)],
      );
      expect(
        plan.map((a) => a.id),
        [
          for (var i = 0; i <= 45; i++)
            zmanId('sunrise', DateTime(2026, 10, 20 + i)),
        ],
      );
    });

    test('שעת ההתראה מנוסחת לפי שעון 12 או 24 שעות', () {
      String firstBody({required bool twelveHourClock}) =>
          CalendarAlertPlanner.planZmanAlerts(
            alerts: const {
              'sunset': ZmanAlertPreference(
                minutesBefore: 10,
                displayName: 'שקיעה',
              ),
            },
            city: 'ירושלים',
            now: now,
            twelveHourClock: twelveHourClock,
          ).first.body;

      final clock = RegExp(
        r'\((\d{2}):(\d{2})\)$',
      ).firstMatch(firstBody(twelveHourClock: false))!;
      final hour = int.parse(clock[1]!);
      expect(hour, greaterThan(12));
      expect(
        firstBody(twelveHourClock: true),
        endsWith('(${hour - 12}:${clock[2]}\u200E\u00A0PM)'),
      );
    });

    test('the background plan equals the main-isolate plan', () async {
      final expected = CalendarAlertPlanner.planZmanAlerts(
        alerts: alerts,
        city: 'ירושלים',
        now: now,
      ).toList();

      final background = await CalendarAlertPlanner.planZmanAlertsInBackground(
        alerts: alerts,
        city: 'ירושלים',
        now: now,
        twelveHourClock: false,
      );

      expect(background, isNotEmpty);
      // שוויון מלא: התראה שכבר תוזמנה לא תיחשב שונה ותתוזמן שוב.
      expect(background, expected);
    });

    test('a zman that already passed today is not planned', () {
      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: alerts,
        city: 'ירושלים',
        now: DateTime(2026, 10, 20, 12),
      ).toList();

      expect(DateUtils.dateOnly(plan.first.eventDate), DateTime(2026, 10, 21));
    });

    test('שבת ויו״ט שומרים דקות שונות ומתוכננים רק בצאת היום המתאים', () {
      final plan = CalendarAlertPlanner.planZmanAlerts(
        alerts: const {
          'motzeiShabbos': ZmanAlertPreference(
            minutesBefore: 30,
            displayName: 'מוצאי שבת',
          ),
          'motzeiYomTov': ZmanAlertPreference(
            minutesBefore: 15,
            displayName: 'מוצאי יום טוב',
          ),
        },
        city: 'ירושלים',
        now: DateTime(2026, 4, 1),
      ).toList();

      expect(plan, isNotEmpty);
      for (final alert in plan) {
        final saturday = alert.eventDate.weekday == DateTime.saturday;
        final timeId = saturday ? 'motzeiShabbos' : 'motzeiYomTov';
        expect(alert.id, zmanId(timeId, alert.eventDate));
        expect(alert.reminderMinutes, saturday ? 30 : 15);
        if (!saturday) {
          expect(
            DateUtils.dateOnly(alert.eventDate),
            isIn([DateTime(2026, 4, 2), DateTime(2026, 4, 8)]),
          );
        }
      }
    });
  });

  group('planEventReminders', () {
    final now = DateTime(2026, 10, 20, 9);

    List<PlannedAlert> plan(List<CustomEvent> events, {bool enabled = true}) =>
        CalendarAlertPlanner.planEventReminders(
          events: events,
          enabled: enabled,
          defaultMinutes: 60,
          soundEnabled: false,
          now: now,
        );

    test('the background plan equals the main-isolate plan', () async {
      final events = [
        _event('a', date: DateTime(2026, 10, 25), minutes: 10),
        _event(
          'w',
          date: DateTime(2026, 10, 1),
          recurrence: RecurrenceType.weekly,
          time: const TimeOfDay(hour: 20, minute: 0),
        ),
      ];

      final background =
          await CalendarAlertPlanner.planEventRemindersInBackground(
            events: events,
            enabled: true,
            defaultMinutes: 60,
            soundEnabled: false,
            now: now,
          );

      expect(background, hasLength(greaterThan(1)));
      expect(background, plan(events));
    });

    test('a single event keeps the id derived from its event id', () {
      final result = plan([
        _event('a', date: DateTime(2026, 10, 25), minutes: 10),
      ]);

      expect(result, [
        PlannedAlert(
          id: 'a'.hashCode,
          title: 'אירוע a',
          body: 'תיאור',
          eventDate: DateTime(2026, 10, 25, 12),
          reminderMinutes: 10,
          soundEnabled: false,
        ),
      ]);
    });

    test('a weekly event plans each occurrence in the window', () {
      final result = plan([
        _event(
          'w',
          date: DateTime(2026, 10, 1),
          recurrence: RecurrenceType.weekly,
          time: const TimeOfDay(hour: 20, minute: 0),
        ),
      ]);

      final expectedDates = [
        for (
          var d = DateTime(2026, 10, 22);
          !d.isAfter(DateTime(2026, 12, 21));
          d = DateTime(d.year, d.month, d.day + 7)
        )
          d,
      ];
      expect(result.map((a) => a.id), [
        for (final d in expectedDates) 'w${d.year}${d.month}${d.day}'.hashCode,
      ]);
      expect(result.every((a) => a.reminderMinutes == 60), isTrue);
    });

    test('past events and disabled reminders plan nothing', () {
      expect(plan([_event('p', date: DateTime(2026, 10, 1))]), isEmpty);
      expect(
        plan([_event('a', date: DateTime(2026, 10, 25))], enabled: false),
        isEmpty,
      );
    });
  });
}
