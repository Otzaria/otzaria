import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';

/// מילה שהוקלדה בשדה התאריך נקראה כמספר: כל האותיות נסכמו בלי בדיקה,
/// ו"אחד ניסן" הפך ל-י"ג בניסן. מילה שאינה מספר צריכה להחזיר null, כדי
/// שהדיאלוג יגיד שהתאריך לא תקין — ולא לקפוץ לתאריך אחר.
void main() {
  const currentYear = 5787;

  DateTime? parse(String input) =>
      parseCalendarDate(input, currentJewishYear: currentYear);

  DateTime hebrew(int year, int month, int day) => DateUtils.dateOnly(
    (JewishDate()..setJewishDate(year, month, day)).getGregorianCalendar(),
  );

  group('מילה שאינה מספר אינה תאריך', () {
    for (final input in [
      'אחד ניסן',
      'חג ניסן',
      'זה ניסן',
      'בא ניסן',
      'טוב אדר',
      'אב אב',
      'ו ניסן הבא',
      'ו ניסן הזה',
      'ו ניסן זה',
    ]) {
      test(input, () => expect(parse(input), isNull));
    }
  });

  group('מספרים שנכתבים כך נשארים', () {
    test('חי ו-ח"י אלול', () {
      expect(DateUtils.dateOnly(parse('חי אלול')!), hebrew(currentYear, 6, 18));
      expect(
        DateUtils.dateOnly(parse('ח"י אלול')!),
        hebrew(currentYear, 6, 18),
      );
      expect(DateUtils.dateOnly(parse('יח אלול')!), hebrew(currentYear, 6, 18));
    });

    test('ט"ו וט"ז', () {
      expect(
        DateUtils.dateOnly(parse('ט"ו שבט')!),
        hebrew(currentYear, 11, 15),
      );
      expect(
        DateUtils.dateOnly(parse('ט״ז ניסן')!),
        hebrew(currentYear, 1, 16),
      );
    });

    test('כ"ה אדר ב תשפ"ד', () {
      expect(
        DateUtils.dateOnly(parse('כ"ה אדר ב תשפ"ד')!),
        hebrew(5784, 13, 25),
      );
    });

    test('שנה באות סופית, בסדר אחר, מקוצרת, ועם ה׳ בהתחלה', () {
      expect(hebrewYearToInt('תש"ך'), 5720);
      expect(hebrewYearToInt('תש"ם'), 5740);
      expect(hebrewYearToInt('תש"ף'), 5780);
      expect(hebrewYearToInt('תרח"צ'), 5698);
      expect(hebrewYearToInt('ער"ב'), 5272);
      expect(hebrewYearToInt('פו', currentJewishYear: currentYear), 5786);
      expect(hebrewYearToInt('התשפ"ז'), 5787);
      expect(DateUtils.dateOnly(parse('ו ניסן תרח"צ')!), hebrew(5698, 1, 6));
      expect(DateUtils.dateOnly(parse('ו ניסן פו')!), hebrew(5786, 1, 6));
      expect(DateUtils.dateOnly(parse('ו ניסן התשפ"ז')!), hebrew(5787, 1, 6));
    });
  });
}
