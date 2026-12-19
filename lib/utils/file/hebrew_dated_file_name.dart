import 'package:kosher_dart/kosher_dart.dart';

/// שם קובץ מוצע לייצוא: [baseName], התאריך העברי של [date] (למשל
/// "ג׳ טבת תשפ״ז") והסיומת [extension].
///
/// הגרש והגרשיים הם תווי יוניקוד, ולכן מותרים בשם קובץ גם ב-Windows.
String hebrewDatedFileName(String baseName, String extension, DateTime date) {
  final hebrewDate = (HebrewDateFormatter()..hebrewFormat = true).format(
    JewishCalendar.fromDateTime(date),
  );
  return '$baseName $hebrewDate.$extension';
}
