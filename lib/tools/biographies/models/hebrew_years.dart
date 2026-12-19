import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart'
    show formatHebrewYear;
import 'package:otzaria/utils/text/numeral_formats.dart';

/// The Hebrew year of a [LifeEvent]: [first] and [last] place it on a timeline
/// and [text] is what is shown. They differ when the year is not certain.
class HebrewYears {
  const HebrewYears({
    required this.first,
    required this.last,
    required this.text,
  });

  final int first;
  final int last;
  final String text;

  /// The year written in the Hebrew date, as it is written there. Only when
  /// the date has none, the Gregorian year gives the two Hebrew years that
  /// begin and end in it: choosing one of them would be a guess.
  static HebrewYears? of(LifeEvent? event) {
    if (event == null) return null;
    return _written(event.hebrew) ?? _fromGregorian(event.gregorianYear);
  }

  static HebrewYears? _written(String? date) {
    if (date == null) return null;
    final found = _year.allMatches(date).toList();
    if (found.isEmpty) return null;
    final years = found.map(_valueOf).toList()..sort();
    // "בערך", "בין... ל..." and the like are part of what is known.
    final plain = found.length == 1 && !_uncertain.hasMatch(date);
    return HebrewYears(
      first: years.first,
      last: years.last,
      text: plain ? found.single[0]! : date,
    );
  }

  static HebrewYears? _fromGregorian(int? year) {
    if (year == null) return null;
    // There is no year 0.
    final first = year + (year > 0 ? 3760 : 3761);
    return HebrewYears(
      first: first,
      last: first + 1,
      text:
          '${formatFullHebrewYear(first)} או ${formatFullHebrewYear(first + 1)}',
    );
  }
}

/// [formatHebrewYear] with the thousands in every millennium ("ד׳תתס״ה").
String formatFullHebrewYear(int year) {
  final thousands = year ~/ 1000;
  if (thousands < 1 || thousands > 6) return formatHebrewYear(year);
  final letter = 'אבגדהו'[thousands - 1];
  if (year % 1000 == 0) return '$letter׳ אלפים';
  return thousands == 5
      ? formatHebrewYear(year)
      : '$letter׳${formatHebrewYear(year)}';
}

/// A year in a date: with the thousands ("ד'תתס"ה", "ה'נ'", "ה' אלפים"), or
/// without them, from a hundred up ("תק"ג"), which no day of a month reaches.
/// "ר"ח" is ראש חודש.
final _year = RegExp(
  r'''(?<=(?:^|[^א-ת'׳"״])ל?)(?:ה['׳] אלפים'''
  r'''|(?<thousands>[א-ו])['׳](?<rest>[א-ת]{1,4}["״][א-ת]|[א-ת]['׳]?)'''
  r'''|(?!ר["״]ח)ה?(?<short>ת{0,2}[ק-ת][א-צ]{0,3}["״][א-ת]))(?![א-ת"״])''',
);

final _uncertain = RegExp(
  '(?<![א-ת])(?:בערך|לערך|בקירוב|משוער|בסביבות|סביב|כנראה|או|בין|לפני|אחרי|'
  'ראשית|תחילת|סוף|שנות)(?![א-ת])',
);

int _valueOf(RegExpMatch match) {
  final rest = match.namedGroup('rest');
  if (rest != null) {
    return gematriaToNumber(match.namedGroup('thousands')!) * 1000 +
        gematriaToNumber(rest);
  }
  final short = match.namedGroup('short');
  if (short == null) return 5000;
  final year = 5000 + gematriaToNumber(short);
  // "תתק"ל" is of the fifth millennium, as the sixth has not come to it.
  return year > DateTime.now().year + 3761 ? year - 1000 : year;
}
