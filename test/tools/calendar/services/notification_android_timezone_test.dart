import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/calendar/models/zman_alert_preference.dart';
import 'package:otzaria/tools/calendar/services/calendar_alert_planner.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('Android receives distinct instants for both repeated hours', () async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger = binding.defaultBinaryMessenger;
    final payloads = <Map<Object?, Object?>>[];
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    NotificationService().resetForTesting();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'initialize') return true;
      expect(call.method, 'zonedSchedule');
      payloads.add(call.arguments as Map<Object?, Object?>);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      tz.setLocalLocation(tz.getLocation('Asia/Jerusalem'));
      debugDefaultTargetPlatformOverride = null;
      NotificationService().resetForTesting();
    });

    NotificationService.initializeTimeZones();
    final octoberEnd = DateTime.utc(DateTime.now().year + 1, 10, 31);
    final sunday = octoberEnd.subtract(
      Duration(days: octoberEnd.weekday % 7),
    );
    final first = sunday.subtract(const Duration(hours: 1, minutes: 30));
    final second = first.add(const Duration(hours: 1));
    final jerusalem = tz.getLocation('Asia/Jerusalem');
    for (final instant in [first, second]) {
      final local = tz.TZDateTime.from(instant, jerusalem);
      expect((local.hour, local.minute), (1, 30));
    }

    final planned = CalendarAlertPlanner.planZmanAlerts(
      alerts: const {
        'melaveMalka': ZmanAlertPreference(
          minutesBefore: 0,
          displayName: 'מלווה מלכה',
        ),
      },
      city: 'ניו יורק',
      now: first.subtract(const Duration(days: 1)),
    ).first;
    await NotificationService().ensureInitialized();
    for (final location in [jerusalem, tz.getLocation('America/New_York')]) {
      tz.setLocalLocation(location);
      for (final (index, instant) in [first, second].indexed) {
        final minutesBefore = planned.eventDate.difference(instant).inMinutes;
        expect(minutesBefore, inInclusiveRange(0, 23 * 60 + 59));
        await NotificationService().scheduleNotification(
          id: index,
          title: planned.title,
          body: planned.body,
          eventDate: planned.eventDate,
          reminderMinutes: minutesBefore,
        );
      }
    }

    expect(
      payloads.map((payload) => payload['timeZoneName']),
      List.filled(4, tz.UTC.name),
    );
    final isoDates = [first.toIso8601String(), second.toIso8601String()];
    expect(
      payloads.map((payload) => payload['scheduledDateTimeISO8601']),
      [...isoDates, ...isoDates],
    );
    final wallDates = [for (final iso in isoDates) iso.split('.').first];
    expect(
      payloads.map((payload) => payload['scheduledDateTime']),
      [...wallDates, ...wallDates],
    );
    expect(
      payloads.map((payload) => payload['matchDateTimeComponents']),
      [null, null, null, null],
    );
  });
}
