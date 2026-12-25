import 'package:otzaria/utils/calendar_days.dart';

const _weekdays = [
  'ב׳',
  'ג׳',
  'ד׳',
  'ה׳',
  'ו׳',
  'שבת',
  'א׳',
];

/// מועד רשומת היסטוריה בשורה צפופה: שעה להיום ולאתמול, יום בשבוע לשבוע
/// האחרון, ותאריך לישנים יותר. null לרשומה שנשמרה בלי מועד.
String? historyTimeLabel(DateTime? time, {DateTime? now}) {
  if (time == null) return null;
  final today = now ?? DateTime.now();
  String two(int value) => value.toString().padLeft(2, '0');
  final day = DateTime(time.year, time.month, time.day);
  if (!day.isBefore(
    addCalendarDays(DateTime(today.year, today.month, today.day), -1),
  )) {
    return '${two(time.hour)}:${two(time.minute)}';
  }
  if (!day.isBefore(
    addCalendarDays(DateTime(today.year, today.month, today.day), -6),
  )) {
    final name = _weekdays[time.weekday - 1];
    return time.weekday == DateTime.saturday ? name : 'יום $name';
  }
  return '${time.day}.${time.month}.${time.year % 100}';
}
