import 'package:kosher_dart/kosher_dart.dart';

import '../models/biography.dart';

final _hebrewFormatter = HebrewDateFormatter()
  ..hebrewFormat = true
  ..useLongHebrewYears = true;

typedef _GregorianValue = ({
  DateTime first,
  DateTime last,
  bool yearOnly,
  bool approximate,
});

/// מוסיף עברית מחושבת לתצוגת מקור לועזי, תוך שמירת דיוקו והסתייגויותיו.
String formatBiographyLifeEvent(LifeEvent event) {
  final source = event.gregorian;
  if (event.hebrew != null || source == null) return event.display;
  final derived = _deriveHebrew(source);
  if (derived == null) return event.display;
  return ['$source ($derived)', ?event.place].join(', ');
}

String? _deriveHebrew(String source) {
  final alternatives = _alternatives(source.trim());
  if (alternatives == null) return null;
  final values = <_GregorianValue>[];
  for (final alternative in alternatives) {
    final value = _parseGregorianValue(alternative);
    if (value == null) return null;
    values.add(value);
  }
  final onlyYears = values.every((value) => value.yearOnly);
  final text = <String>[];
  for (final value in values) {
    final first = JewishDate.fromDateTime(value.first);
    String converted;
    if (value.yearOnly) {
      final last = JewishDate.fromDateTime(value.last);
      final start = _hebrewYear(first.getJewishYear());
      final end = _hebrewYear(last.getJewishYear());
      converted = start == end ? start : '$start–$end';
      if (!onlyYears) converted = '$converted [שנה בלבד]';
    } else {
      converted =
          '${_hebrewFormatter.formatHebrewNumber(first.getJewishDayOfMonth())} '
          '${_hebrewFormatter.formatMonth(first)} ${_hebrewYear(first.getJewishYear())}';
    }
    text.add(value.approximate ? 'בערך $converted' : converted);
  }
  final precision = onlyYears ? ', לפי שנה בלבד' : '';
  return 'עברית מחושבת$precision: ${text.join(' או ')}';
}

String _hebrewYear(int year) =>
    year > 9999 ? '$year' : _hebrewFormatter.formatHebrewNumber(year);

List<String>? _alternatives(String source) {
  final matches = RegExp(r'\s*\(או:\s*([^()]*)\)').allMatches(source).toList();
  if (matches.isEmpty) return source.split(RegExp(r'\s+או\s+'));
  final parts = [source.substring(0, matches.first.start).trim()];
  var end = matches.first.start;
  for (final match in matches) {
    if (source.substring(end, match.start).trim().isNotEmpty) return null;
    parts.add(match.group(1)!.trim());
    end = match.end;
  }
  return source.substring(end).trim().isEmpty ? parts : null;
}

_GregorianValue? _parseGregorianValue(String input) {
  var source = input.trim();
  var approximate = false;
  final prefix = RegExp(r'^(?:בערך|בסביבות|בקירוב|~|≈)\s*').firstMatch(source);
  if (prefix != null) {
    approximate = true;
    source = source.substring(prefix.end).trim();
  }
  final suffix = RegExp(r'\s*(?:לערך|בערך|בקירוב|\(בקירוב\))$')
      .firstMatch(source);
  if (suffix != null) {
    approximate = true;
    source = source.substring(0, suffix.start).trim();
  }
  final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(source);
  if (iso != null) {
    return _day(
      int.parse(iso[1]!),
      int.parse(iso[2]!),
      int.parse(iso[3]!),
      approximate,
    );
  }
  final numericDate = RegExp(r'^(\d{1,2})([./])(\d{1,2})\2(\d{4})$')
      .firstMatch(source);
  if (numericDate != null) {
    final first = int.parse(numericDate[1]!);
    final second = int.parse(numericDate[3]!);
    if (first <= 12 && second <= 12 && first != second) return null;
    return _day(
      int.parse(numericDate[4]!),
      first > 12 ? second : first,
      first > 12 ? first : second,
      approximate,
    );
  }
  if (RegExp(r'^\d{1,4}$').hasMatch(source)) {
    final year = int.parse(source);
    return _years(year, year, approximate);
  }
  final interval =
      RegExp(r'^בין\s+(\d{1,4})\s+ל[-־]?\s*(\d{1,4})$').firstMatch(source) ??
      // Short bare endpoints can be a partial month/year or day/month date.
      // Ancient one/two-digit years need the explicit "בין ... ל-..." form.
      RegExp(r'^(\d{3,4})\s*[-–־]\s*(\d{3,4})$').firstMatch(source);
  if (interval != null) {
    return _years(
      int.parse(interval[1]!),
      int.parse(interval[2]!),
      approximate,
    );
  }
  final decade = RegExp(r'^שנות\s+ה[-־](\d{3,4})$').firstMatch(source);
  if (decade != null) {
    final first = int.parse(decade[1]!);
    return first % 10 == 0 ? _years(first, first + 9, approximate) : null;
  }
  final centuryDecade = RegExp(
    r'^שנות\s+ה[-־](\d{2})\s+של\s+המאה\s+ה[-־](\d{1,2})$',
  ).firstMatch(source);
  if (centuryDecade != null) {
    final decade = int.parse(centuryDecade[1]!);
    final century = int.parse(centuryDecade[2]!);
    if (century < 1 || decade % 10 != 0 || decade > 90) return null;
    final first = (century - 1) * 100 + decade;
    return _years(first, first + 9, approximate);
  }
  return null;
}

_GregorianValue? _years(int first, int last, bool approximate) {
  if (first < 1 || last > 9999 || first > last) return null;
  return (
    first: DateTime.utc(first),
    last: DateTime.utc(last, 12, 31),
    yearOnly: true,
    approximate: approximate,
  );
}

_GregorianValue? _day(int year, int month, int day, bool approximate) {
  if (year < 1 ||
      year > 9999 ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > 31) {
    return null;
  }
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return (first: date, last: date, yearOnly: false, approximate: approximate);
}
