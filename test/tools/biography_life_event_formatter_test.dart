import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/utils/biography_life_event_formatter.dart';

String _derived(String source) {
  final text = formatBiographyLifeEvent(LifeEvent(gregorian: source));
  expect(text, startsWith('$source (עברית מחושבת'), reason: source);
  return text.substring(source.length + 2, text.length - 1);
}

// Decode what the user actually sees, then convert it back through the calendar.
// This checks the displayed date, including its millennium, rather than a
// private parser value or a second copy of the Gregorian input parser.
int _number(String text) {
  if (int.tryParse(text) case final int number) return number;
  const values = {
    'א': 1,
    'ב': 2,
    'ג': 3,
    'ד': 4,
    'ה': 5,
    'ו': 6,
    'ז': 7,
    'ח': 8,
    'ט': 9,
    'י': 10,
    'כ': 20,
    'ל': 30,
    'מ': 40,
    'נ': 50,
    'ס': 60,
    'ע': 70,
    'פ': 80,
    'צ': 90,
    'ק': 100,
    'ר': 200,
    'ש': 300,
    'ת': 400,
  };
  int letters(String part) => part
      .replaceAll(RegExp('[׳״]'), '')
      .split('')
      .fold(0, (sum, letter) => sum + values[letter]!);
  final parts = text.split(' ');
  if (parts.length == 1) return letters(parts.single);
  expect(parts, hasLength(2));
  return letters(parts.first) * 1000 +
      (parts.last == 'אלפים' ? 0 : letters(parts.last));
}

DateTime _displayedDay(String source) {
  final text = _derived(source).substring('עברית מחושבת: '.length);
  const months = {
    'ניסן': 1,
    'אייר': 2,
    'סיוון': 3,
    'תמוז': 4,
    'אב': 5,
    'אלול': 6,
    'תשרי': 7,
    'חשוון': 8,
    'כסלו': 9,
    'טבת': 10,
    'שבט': 11,
    'אדר א׳': 12,
    'אדר ב׳': 13,
    'אדר': 12,
  };
  final match = RegExp('^([^ ]+) (${months.keys.join('|')}) (.+)\$')
      .firstMatch(text);
  expect(match, isNotNull, reason: text);
  final day = JewishDate.fromDateTime(DateTime.utc(2000))
    ..setJewishDate(_number(match![3]!), months[match[2]]!, _number(match[1]!));
  return day.getGregorianCalendar();
}

List<(int, int)> _displayedYearRanges(String source) {
  final text = _derived(source)
      .substring('עברית מחושבת, לפי שנה בלבד: '.length);
  return text.split(' או ').map((value) {
    final range = value.replaceFirst(RegExp('^בערך '), '').split('–');
    expect(range, hasLength(2), reason: value);
    return (_number(range.first), _number(range.last));
  }).toList();
}

void main() {
  group('biography Gregorian source precision', () {
    test(
      'displayed full dates round-trip across historical and year boundaries',
      () {
        for (final (source, date) in [
          ('0001-01-01', DateTime.utc(1)),
          ('0500-04-01', DateTime.utc(500, 4, 1)),
          ('1000-01-01', DateTime.utc(1000)),
          ('1582-10-04', DateTime.utc(1582, 10, 4)),
          ('1582-10-15', DateTime.utc(1582, 10, 15)),
          ('1700-03-01', DateTime.utc(1700, 3, 1)),
          ('1900-03-01', DateTime.utc(1900, 3, 1)),
          ('2000-02-29', DateTime.utc(2000, 2, 29)),
          ('2024-10-02', DateTime.utc(2024, 10, 2)),
          ('2024-10-03', DateTime.utc(2024, 10, 3)),
          ('9999-12-31', DateTime.utc(9999, 12, 31)),
        ]) {
          expect(_displayedDay(source), date, reason: source);
        }
      },
    );

    test(
      'the Hebrew new year changes the date and keeps the full millennium',
      () {
        expect(_derived('2024-10-02'), 'עברית מחושבת: כ״ט אלול ה׳ תשפ״ד');
        expect(_derived('2024-10-03'), 'עברית מחושבת: א׳ תשרי ה׳ תשפ״ה');
      },
    );

    test(
      'unambiguous slash and dot dates retain their exact source notation',
      () {
        for (final source in [
          '16/9/2023',
          '9/16/2023',
          '16.9.2023',
          '9.16.2023',
        ]) {
          expect(_displayedDay(source), DateTime.utc(2023, 9, 16));
        }
        expect(_displayedDay('10/10/2024'), DateTime.utc(2024, 10, 10));
      },
    );

    test(
      'year precision spans both Hebrew years without inventing a month or day',
      () {
        for (final year in [1, 999, 1000, 2024, 6239, 9999]) {
          expect(_displayedYearRanges('$year'), [(year + 3760, year + 3761)]);
        }
        expect(_derived('9999'), 'עברית מחושבת, לפי שנה בלבד: 13759–13760');
      },
    );

    test('closed intervals and explicit decades remain intervals', () {
      for (final (source, first, last) in [
        ('בין 1220 ל-1225', 4980, 4986),
        ('1220–1225', 4980, 4986),
        ('בסביבות 1460-1470', 5220, 5231),
        ('שנות ה-1530', 5290, 5300),
        ('שנות ה-70 של המאה ה-12', 4930, 4940),
      ]) {
        expect(_displayedYearRanges(source), [(first, last)], reason: source);
      }
    });

    test('equal-year alternatives preserve branch order and approximation', () {
      for (final year in [1075, 1165]) {
        final source = 'בערך $year (או: $year)';
        final derived = _derived(source);
        final branches = derived
            .substring('עברית מחושבת, לפי שנה בלבד: '.length)
            .split(' או ');
        expect(branches, hasLength(2));
        expect(branches.first, 'בערך ${branches.last}');
        expect(_displayedYearRanges(source), [
          (year + 3760, year + 3761),
          (year + 3760, year + 3761),
        ]);
      }
    });

    test(
      'alternative years and closed ranges are never collapsed into one range',
      () {
        expect(_displayedYearRanges('1773 או 1774'), [
          (5533, 5534),
          (5534, 5535),
        ]);
        expect(_displayedYearRanges('1220 (או: בין 1220 ל-1235)'), [
          (4980, 4981),
          (4980, 4996),
        ]);
        expect(_displayedYearRanges('1519 בקירוב (או: שנות ה-1530)'), [
          (5279, 5280),
          (5290, 5300),
        ]);
      },
    );

    test(
      'common approximation markers remain attached to the derived value',
      () {
        for (final source in [
          'בערך 2024',
          'בסביבות 2024',
          'בקירוב 2024',
          '~2024',
          '≈2024',
          '2024 לערך',
          '2024 בערך',
          '2024 בקירוב',
          '2024 (בקירוב)',
        ]) {
          expect(
            _derived(source),
            'עברית מחושבת, לפי שנה בלבד: בערך ה׳ תשפ״ד–ה׳ תשפ״ה',
          );
        }
      },
    );

    test(
      'mixed full-date and year alternatives label the year branch explicitly',
      () {
        expect(
          _derived('2024-10-03 (או: 2024)'),
          'עברית מחושבת: א׳ תשרי ה׳ תשפ״ה או ה׳ תשפ״ד–ה׳ תשפ״ה [שנה בלבד]',
        );
      },
    );

    test(
      'ambiguous, invalid, BCE and open-ended values are retained atomically',
      () {
        for (final source in [
          '3/10/2024',
          '03.10.2024',
          '1900-02-29',
          '2024-02-30',
          '2024-13-01',
          '2024-00-01',
          '2024-01-00',
          '0000-01-01',
          '13/13/2024',
          '2024-10',
          '0',
          '-44',
          '44 BCE',
          'לפני הספירה',
          '10000',
          '1618/1619',
          '1806/7',
          'אחרי 982',
          'לפני 1489',
          '1345 (או: אחרי 1340)',
          '1580 (או: אחרי 1574)',
          'אחרי 1810 (או: 1815)',
          'בין 1390 ל-1380',
          'שנות ה-1531',
          'שנות ה-95 של המאה ה-12',
          'שנות ה-70 של המאה ה-0',
          '2024 (או: )',
          '2024 (או: 2025) טקסט לא מזוהה',
          '',
        ]) {
          final event = LifeEvent(gregorian: source, place: 'ירושלים');
          expect(
            formatBiographyLifeEvent(event),
            event.display,
            reason: source,
          );
        }
      },
    );

    test('partial month/year forms never become ancient year ranges', () {
      for (final source in [
        '03-2024',
        '12-2024',
        '13-2024',
        '3-2024',
        '2024-03',
        '2024-12',
        '2024-13',
        '2024-3',
        '03/2024',
        '2024/03',
        '03.2024',
        '2024.03',
        '03–2024',
        '2024–03',
        '03־2024',
        '2024־03',
        '3-4',
        '99-100',
        'בערך 03-2024',
        '2024 (או: 03-2024)',
      ]) {
        final event = LifeEvent(gregorian: source);
        expect(formatBiographyLifeEvent(event), event.display, reason: source);
      }
      expect(_displayedYearRanges('בין 3 ל-2024'), [(3763, 5785)]);
      expect(_displayedYearRanges('בין 3 ל-4'), [(3763, 3765)]);
      expect(_displayedYearRanges('בין 99 ל-100'), [(3859, 3861)]);
      expect(_displayedYearRanges('1460-1470'), [(5220, 5231)]);
    });

    test('existing Hebrew source and place-only events are unchanged', () {
      for (final event in [
        const LifeEvent(hebrew: 'תתצ״ח', gregorian: '1138', place: 'קורדובה'),
        const LifeEvent(hebrew: 'בערך ה׳ ק״מ'),
        const LifeEvent(place: 'ירושלים'),
        const LifeEvent(),
      ]) {
        expect(formatBiographyLifeEvent(event), event.display);
      }
    });
  });
}
