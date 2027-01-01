import 'package:flutter_test/flutter_test.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/repository/google_calendar_repository.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_service.dart';

CustomEvent _event(RecurrenceType type, DateTime base, int years) {
  final jewish = JewishDate.fromDateTime(base);
  return CustomEvent(
    id: 'years',
    title: 'אירוע',
    description: '',
    createdAt: base,
    baseGregorianDate: base,
    baseJewishYear: jewish.getJewishYear(),
    baseJewishMonth: jewish.getJewishMonth(),
    baseJewishDay: jewish.getJewishDayOfMonth(),
    recurrenceType: type,
    recurringYears: years,
  );
}

List<DateTime> _starts(CustomEvent event, DateTime until) => [
  for (
    var day = event.baseGregorianDate;
    day.isBefore(until);
    day = DateTime(day.year, day.month, day.day + 1)
  )
    if (event.startsOccurrenceOn(day)) day,
];

void main() {
  // יום חמישי, ז' טבת תשפ"ז (שנה מעוברת).
  final base = DateTime(2026, 12, 17);

  group('"חזור למשך N שנים" נגמר N שנים אחרי ההתחלה (#8670)', () {
    test('שבועי לשנה אחת: חוזר עד 16.12.2027, לא נעצר בסוף השנה', () {
      final event = _event(RecurrenceType.weekly, base, 1);
      final starts = _starts(event, DateTime(2028, 2, 1));

      expect(event.occursOn(DateTime(2027, 1, 7)), isTrue);
      expect(starts, hasLength(53));
      expect(starts.last, DateTime(2027, 12, 16));
    });

    test('חודשי לועזי לשנה אחת: 12 מופעים, האחרון ב-17.11.2027', () {
      final event = _event(RecurrenceType.monthlyGregorian, base, 1);
      final starts = _starts(event, DateTime(2028, 2, 1));

      expect(starts, hasLength(12));
      expect(starts.last, DateTime(2027, 11, 17));
    });

    test('חודשי עברי לשנה אחת: 13 מופעים בשנה מעוברת, עד ז\' כסלו תשפ"ח', () {
      final event = _event(RecurrenceType.monthlyHebrew, base, 1);
      final starts = _starts(event, DateTime(2028, 2, 1));

      expect(starts, hasLength(13));
      final last = JewishDate.fromDateTime(starts.last);
      expect(last.getJewishYear(), 5788);
      expect(last.getJewishMonth(), JewishDate.KISLEV);
      expect(last.getJewishDayOfMonth(), 7);
    });

    test('חודשי עברי מל\' בחודש: אין חריגה, ורק חודשים מלאים', () {
      // ל' חשוון תשפ"ז קיים; השנה שאחריה נגמרת לפני ל' חשוון תשפ"ח.
      final start = (JewishDate()..setJewishDate(5787, JewishDate.CHESHVAN, 30))
          .getGregorianCalendar();
      final event = _event(
        RecurrenceType.monthlyHebrew,
        DateTime(start.year, start.month, start.day),
        1,
      );
      final starts = _starts(event, DateTime(2028, 6, 1));

      expect(starts, isNotEmpty);
      for (final day in starts) {
        expect(JewishDate.fromDateTime(day).getJewishDayOfMonth(), 30);
      }
      final last = JewishDate.fromDateTime(starts.last);
      expect(
        last.getJewishYear() * 100 + last.getJewishMonth(),
        lessThan(
          5788 * 100 + JewishDate.CHESHVAN,
        ),
      );
    });

    test('שנתי לשנתיים: שני מופעים, כמו קודם', () {
      for (final type in [
        RecurrenceType.annualGregorian,
        RecurrenceType.annualHebrew,
      ]) {
        final event = _event(type, base, 2);
        expect(
          _starts(event, DateTime(2031, 1, 1)),
          hasLength(2),
          reason: '$type',
        );
      }
    });

    test('שנתי מ-29.2 לארבע שנים: מופע אחד, כמו קודם', () {
      final event = _event(
        RecurrenceType.annualGregorian,
        DateTime(2028, 2, 29),
        4,
      );
      expect(_starts(event, DateTime(2034, 1, 1)), [DateTime(2028, 2, 29)]);
    });

    test('ההעלאה ל-Google נגמרת ביום האחרון שהלוח מציג', () {
      final google = GoogleCalendarRepository(GoogleCalendarService());

      String rule(CustomEvent event) =>
          google.toGoogleEvent(event, 'Asia/Jerusalem').recurrence!.single;

      expect(
        rule(_event(RecurrenceType.weekly, base, 1)),
        contains('UNTIL=20271216'),
      );
      expect(
        rule(_event(RecurrenceType.annualGregorian, base, 2)),
        contains('UNTIL=20281216'),
      );
    });
  });
}
