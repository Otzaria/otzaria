import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_background.dart';
import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  final date = DateTime(2026, 6, 15);
  const city = 'ירושלים';

  test('מחשב ב-isolate נפרד, שמאתחל לעצמו את מסד אזורי הזמן', () async {
    final initializedBefore = tz.timeZoneDatabase.isInitialized;

    final times = await calculateDailyTimesInBackground(date, city);

    expect(times, isNotEmpty);
    expect(tz.timeZoneDatabase.isInitialized, initializedBefore);
  });

  group('אחרי אתחול אזורי הזמן', () {
    setUpAll(NotificationService.initializeTimeZones);

    test('מחזיר את אותם זמנים כמו החישוב הישיר', () async {
      expect(
        await calculateDailyTimesInBackground(date, city),
        calculateDailyTimes(date, city),
      );
      expect(
        await calculateDailyTimesForCoordinatesInBackground(
          date,
          latitude: 31.7784,
          longitude: 35.2066,
          elevation: 754,
          timeZoneId: 'Asia/Jerusalem',
          inIsrael: true,
        ),
        calculateDailyTimesForCoordinates(
          date,
          latitude: 31.7784,
          longitude: 35.2066,
          elevation: 754,
          timeZoneId: 'Asia/Jerusalem',
          inIsrael: true,
        ),
      );
    });

    test('שומר את התאריך במעבר שעון קיץ וגם בקלט UTC', () async {
      for (final date in [
        DateTime(2026, 3, 27, 1, 59),
        DateTime.utc(2026, 10, 25, 2, 1),
      ]) {
        expect(
          await calculateDailyTimesInBackground(date, city),
          calculateDailyTimes(date, city),
        );
      }
    });

    test('אזור זמן לא מוכר זורק LocationNotFoundException', () async {
      await expectLater(
        calculateDailyTimesForCoordinatesInBackground(
          date,
          latitude: 0,
          longitude: 0,
          elevation: 0,
          timeZoneId: 'No/Such_Zone',
          inIsrael: false,
        ),
        throwsA(isA<tz.LocationNotFoundException>()),
      );
    });

    test('קריאה שנכשלה אינה עוצרת את הקריאות שאחריה בתור', () async {
      final failed = calculateDailyTimesForCoordinatesInBackground(
        date,
        latitude: 0,
        longitude: 0,
        elevation: 0,
        timeZoneId: 'No/Such_Zone',
        inIsrael: false,
      );
      final next = calculateDailyTimesInBackground(date, city);

      await expectLater(failed, throwsA(isA<tz.LocationNotFoundException>()));
      expect(await next, calculateDailyTimes(date, city));
    });

    test('רצף קריאות מקבילות מחזיר לכל אחת את התאריך שלה', () async {
      final dates = [for (var day = 1; day <= 5; day++) DateTime(2026, 3, day)];
      final results = await Future.wait([
        for (final day in dates) calculateDailyTimesInBackground(day, city),
      ]);
      for (var i = 0; i < dates.length; i++) {
        expect(results[i], calculateDailyTimes(dates[i], city));
      }
    });
  });
}
