import 'dart:isolate';

import 'package:otzaria/tools/calendar/helpers/zmanim_helpers.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';

/// [calculateDailyTimes] ב-isolate נפרד: כל זמן בונה תאריכים מקומיים, וכל
/// אחד קורא לאזור הזמן של מערכת ההפעלה. במחשב עמוס זה תקע את ה-UI (#6587).
Future<Map<String, String>> calculateDailyTimesInBackground(
  DateTime date,
  String city, {
  void Function()? checkActive,
}) => _runInTurn(() => calculateDailyTimes(date, city), checkActive);

/// [calculateDailyTimesForCoordinates] ב-isolate נפרד, כמו
/// [calculateDailyTimesInBackground].
Future<Map<String, String>> calculateDailyTimesForCoordinatesInBackground(
  DateTime date, {
  required double latitude,
  required double longitude,
  required double elevation,
  required String timeZoneId,
  required bool inIsrael,
  void Function()? checkActive,
}) => _runInTurn(
  () => calculateDailyTimesForCoordinates(
    date,
    latitude: latitude,
    longitude: longitude,
    elevation: elevation,
    timeZoneId: timeZoneId,
    inIsrael: inIsrael,
  ),
  checkActive,
);

Future<void> _tail = Future.value();

// בדיקת הבעלות רצה ב-isolate הקורא, לפני מסירת העבודה ולאחר החישוב.
Future<Map<String, String>> _runInTurn(
  Map<String, String> Function() compute,
  void Function()? checkActive,
) {
  final result = _tail.then((_) async {
    checkActive?.call();
    try {
      return await _calculateInWorker(compute);
    } finally {
      checkActive?.call();
    }
  });
  _tail = result.then<void>((_) {}, onError: (Object _) {});
  return result;
}

Future<Map<String, String>> _calculateInWorker(
  Map<String, String> Function() compute,
) => Isolate.run(() {
  NotificationService.initializeTimeZones();
  return compute();
}, debugName: 'PluginDailyTimes');
