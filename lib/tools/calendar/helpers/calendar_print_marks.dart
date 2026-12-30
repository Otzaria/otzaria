import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/theme/calendar_event_colors.dart';
import 'package:pdf/pdf.dart';

/// סוג סימון יהודי של יום בדף המודפס; קובע את הצבע שלו.
enum PrintMarkKind { yomTov, fast, cholHamoed, minor, roshChodesh, parsha }

/// סימון יהודי של יום: שם החג, ראש חודש או פרשת השבוע.
class PrintMark {
  final String text;
  final PrintMarkKind kind;

  const PrintMark(this.text, this.kind);
}

/// הצבעים של הדפים המודפסים: קווים דקים וצבע אחד לכל סוג תוכן.
abstract final class CalendarPrintPalette {
  static const PdfColor ink = PdfColor.fromInt(0xFF222222);
  static const PdfColor grid = PdfColor.fromInt(0xFFD9D9D9);
  static const PdfColor muted = PdfColor.fromInt(0xFF777777);
  static const PdfColor shabbatTint = PdfColor.fromInt(0xFFF3F6FA);
  static const PdfColor yomTov = PdfColor.fromInt(0xFFA32D2D);
  static const PdfColor yomTovTint = PdfColor.fromInt(0xFFFDF3F3);
  static const PdfColor fast = PdfColor.fromInt(0xFF5F5E5A);
  static const PdfColor holiday = PdfColor.fromInt(0xFF854F0B);
  static const PdfColor roshChodesh = PdfColor.fromInt(0xFF3C3489);
  static const PdfColor parsha = PdfColor.fromInt(0xFF534AB7);
  static const PdfColor zman = PdfColor.fromInt(0xFF185FA5);
  static const PdfColor defaultEvent = PdfColor.fromInt(0xFF5F5E5A);

  static PdfColor markColor(PrintMarkKind kind) => switch (kind) {
    PrintMarkKind.yomTov => yomTov,
    PrintMarkKind.fast => fast,
    PrintMarkKind.cholHamoed || PrintMarkKind.minor => holiday,
    PrintMarkKind.roshChodesh => roshChodesh,
    PrintMarkKind.parsha => parsha,
  };

  /// צבע האירוע האישי לפי הפלטה של לוח השנה; בלי צבע - אפור כהה.
  static PdfColor eventColor(int? colorIndex) {
    final palette = CalendarEventColors.palette;
    if (colorIndex == null || colorIndex < 0 || colorIndex >= palette.length) {
      return defaultEvent;
    }
    return PdfColor.fromInt(palette[colorIndex].color.toARGB32());
  }
}

final HebrewDateFormatter _formatter = HebrewDateFormatter()
  ..hebrewFormat = true;

/// הסימונים היהודיים של [date]: חגים ותעניות, ראש חודש ופרשת השבוע.
List<PrintMark> printMarksForDate(DateTime date, {required bool inIsrael}) {
  final jc = JewishCalendar.fromDateTime(date)..inIsrael = inIsrael;
  final marks = <PrintMark>[];

  final yomTov = _formatter.formatYomTov(jc);
  if (yomTov.isNotEmpty) {
    // רק יום טוב שאסור במלאכה הוא "חג": isYomTov של ספריית התאריכים כולל גם
    // חול המועד, הושענא רבה, חנוכה, פורים ול"ג בעומר.
    final kind = jc.isYomTovAssurBemelacha()
        ? PrintMarkKind.yomTov
        : jc.isCholHamoed() ||
              jc.getYomTovIndex() == JewishCalendar.HOSHANA_RABBA
        ? PrintMarkKind.cholHamoed
        : jc.isTaanis()
        ? PrintMarkKind.fast
        : PrintMarkKind.minor;
    for (final name in yomTov.split(',')) {
      final text = name.trim();
      if (text.isNotEmpty) marks.add(PrintMark(text, kind));
    }
  }

  if (jc.isRoshChodesh() && !marks.any((m) => m.text == 'ראש חודש')) {
    marks.add(const PrintMark('ר"ח', PrintMarkKind.roshChodesh));
  }

  if (jc.getDayOfWeek() == 7) {
    final parsha = _formatter.formatParsha(jc);
    if (parsha.isNotEmpty) marks.add(PrintMark(parsha, PrintMarkKind.parsha));
  }
  return marks;
}

/// הסוג החזק ביותר ביום - הוא שצובע את התא; פרשה לא צובעת.
PrintMarkKind? strongestMarkKind(List<PrintMark> marks) {
  const order = [
    PrintMarkKind.yomTov,
    PrintMarkKind.fast,
    PrintMarkKind.cholHamoed,
    PrintMarkKind.minor,
    PrintMarkKind.roshChodesh,
  ];
  for (final kind in order) {
    if (marks.any((m) => m.kind == kind)) return kind;
  }
  return null;
}
