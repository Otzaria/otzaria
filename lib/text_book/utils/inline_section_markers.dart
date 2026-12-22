/// סמני חלוקה וכותרות מוזרקים לתצוגה אחרי ציוני העוגנים,
/// כדי לשמור על אופסטי המקור שלהם.
library;

import 'dart:convert';

import 'package:otzaria/tools/tikkun_korim/data/parasha_index.g.dart';
import 'package:otzaria/utils/text/numeral_formats.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show removeAttachedMarks;

/// סמן חלוקה מודגש בסוגריים, עם קישור למקור כשיש יעד ודאי.
String prependSectionMarker(String html, String? label, {String? sourceUrl}) {
  if (label == null || label.isEmpty || html.isEmpty) {
    return html;
  }
  final marker = sourceUrl == null
      ? '[$label]'
      : '<a class="section-source" '
            'href="${const HtmlEscape().convert(sourceUrl)}">[$label]</a>';
  return '<b class="section-marker">$marker</b> $html';
}

/// מחלקת תג הסעיף של הטור, `<b data-otzaria-tur-seif="true">[סעיף א]</b>`:
/// מוצגת רק האות, מודגשת ומעט גדולה, בכתב מרובע (#4394, Bshlomecha).
const String kTurSeifClass = 'tur-seif';

/// גודל אות הסעיף ביחס לטקסט. בגופן קבוע (הכתב המרובע של הציונים), ולכן
/// הגודל נבחר לפי גובה האותיות: פי 1.3 נותן אות גבוהה לפחות פי 1.25 מאותיות
/// הטקסט בפרנק, בדוד ובכתר (Bshlomecha, 22.12: "אינה גדולה משאר הכתב ...
/// יש להיזהר לא להגדיל יתר על המידה"). גובה השורה אינו משתנה
/// (exactLineHeightStrut).
const double kTurSeifLetterScale = 1.3;

/// "[", "סעיף "/"סעיפים " ו-"]" שבתג הסעיף: נשארים בטקסט — להעתקה, לבחירה,
/// לחיפוש ולעוגני המפרשים, שנמדדים בתווים גלויים — אבל זעירים ושקופים.
const String kTurSeifHiddenClass = 'tur-seif-hidden';

/// גודל התווים המוסתרים של תג הסעיף ביחס לטקסט שסביבם.
const double kTurSeifHiddenScale = 0.01;

/// הרווח שאחרי "סעיף" בתג הסעיף: שקוף, אינו נשבר, וברוחב רווח רגיל — כך
/// שלפני האות יש מעט יותר ריווח מבין שתי מילים (#4394, Bshlomecha: האות
/// "כמעט התחלה של סעיף חדש"). כשאין דבר מימין לאות הרווח זעיר כשאר התווים
/// המוסתרים, והאות עומדת בשוליים: בתג שפותח את השורה בספר (תחילת פסקה,
/// אחרי `<br>`) כבר כאן, ובשבירת שורה — בפריסה עצמה (tur_seif_gap_fit.dart).
const String kTurSeifGapClass = 'tur-seif-gap';

const String _turSeifOpen = '<b data-otzaria-tur-seif="true">';
final RegExp _turSeifTag = RegExp(
  '${RegExp.escape(_turSeifOpen)}(.*?)</b>',
  dotAll: true,
);

/// התג עם הרווח שאחריו, אם יש — ראו [markTurSeifTags].
final RegExp _turSeifTagAndSpace = RegExp(
  '${RegExp.escape(_turSeifOpen)}(.*?)</b>( ?)',
  dotAll: true,
);
final RegExp _tagOrText = RegExp(r'<[^>]*>|[^<]+');
final RegExp _turSeifHidden = RegExp(r'\[|\]|(סעיפים|סעיף)(\s?)');

/// מסמן את תגי הסעיף של הטור לתצוגה בלבד; התווים עצמם אינם משתנים, מלבד
/// שני רווחים שמוצגים כ-U+00A0 (ראו [withTurSeifSpaces]): זה שאחרי "סעיף",
/// וזה שאחרי התג — אות הסעיף והמילה שאחריה הן יחידה אחת, ובשבירת שורה האות
/// אינה נשארת לבדה בסוף השורה (#4394, Bshlomecha: "כל המשמעות שלה זה ביחס
/// למה שנכתב אחריה").
String markTurSeifTags(String html) {
  if (!html.contains(_turSeifOpen)) return html;
  return html.replaceAllMapped(_turSeifTagAndSpace, (tag) {
    final wideGap = !_opensLine(html, tag.start);
    final inner = tag[1]!.replaceAllMapped(
      _tagOrText,
      (part) => part[0]!.startsWith('<')
          ? part[0]!
          : _markTurSeifText(part[0]!, wideGap: wideGap),
    );
    final glue = tag[2]!.isEmpty ? '' : '\u00A0';
    return '<b class="$kTurSeifClass" data-otzaria-tur-seif="true">$inner</b>'
        '$glue';
  });
}

final RegExp _lineStartTag = RegExp(
  r'<br\b[^>]*>|</?(?:p|div|h[1-6]|li|tr|td|blockquote)\b[^>]*>',
  caseSensitive: false,
);
final RegExp _anyTag = RegExp(r'<[^>]*>');

/// האם אין טקסט גלוי לפני [end] באותה שורה (מתחילת ה-HTML או מהמעבר האחרון).
bool _opensLine(String html, int end) {
  final before = html.substring(0, end);
  final lineStart = _lineStartTag.allMatches(before).lastOrNull?.end ?? 0;
  return before
      .substring(lineStart)
      .replaceAll(_anyTag, '')
      .replaceAll('&nbsp;', ' ')
      .trim()
      .isEmpty;
}

/// גם החלק הגלוי עטוף ב-span: בלעדיו הרווח שבסוף "סעיף " עובר אל האות
/// (כללי הרווחים של HTML) ונראה בגודלה.
String _markTurSeifText(String text, {required bool wideGap}) {
  final out = StringBuffer();
  var written = 0;
  void visible(int end) {
    if (end > written) {
      out.write('<span>${text.substring(written, end)}</span>');
    }
  }

  for (final hidden in _turSeifHidden.allMatches(text)) {
    visible(hidden.start);
    final word = hidden[1];
    final gap = hidden[2] ?? '';
    if (word == null || gap.isEmpty || !wideGap) {
      // הרווח (אם יש) נשאר בתוך החלק המוסתר, זעיר ואינו נשבר (nowrap).
      out.write('<span class="$kTurSeifHiddenClass">${hidden[0]}</span>');
    } else {
      // U+00A0 כבר ב-HTML: ב-fwfh אלמנט שכולו רווח רגיל מקבל את סגנון הריצה
      // שלפניו (הזעירה). רווח שאינו נשבר אינו נמתח ביישור לשני הצדדים, ובהעתקה
      // הוא חוזר לרווח רגיל (withTurSeifSpaces).
      out.write('<span class="$kTurSeifHiddenClass">$word</span>');
      out.write('<span class="$kTurSeifGapClass">\u00A0</span>');
    }
    written = hidden.end;
  }
  visible(text.length);
  return out.toString();
}

final RegExp _turSeifShownGap = RegExp(
  '(?<![א-ת])(סעיפים|סעיף)\u00A0|'
  '(?<=(?<![א-ת])(?:סעיפים|סעיף)[^\\[\\]\\n]{1,12}\\])\u00A0',
);

/// בתצוגה הרווח שאחרי "סעיף" בתג הסעיף של הטור אינו נשבר (U+00A0), כדי
/// שלא יימתח ביישור לשני הצדדים, וגם הרווח שאחרי התג — כדי שהאות לא תיפרד
/// מהמילה שאחריה. בטקסט שנבחר להעתקה שניהם חוזרים לרווח רגיל, כמו בספר.
String withTurSeifSpaces(String text) => text.contains('\u00A0')
    ? text.replaceAllMapped(
        _turSeifShownGap,
        (gap) => gap[1] == null ? ' ' : '${gap[1]} ',
      )
    : text;

/// להדפסה ולייצוא ל-PDF, שבהם הטקסט פשוט ובלי עיצוב: נשארת רק אות הסעיף,
/// כמו בקורא (#4394). העתקה וייצוא לעריכה (Word) אינם עוברים כאן.
String turSeifLettersOnly(String html) {
  if (!html.contains(_turSeifOpen)) return html;
  return html.replaceAllMapped(_turSeifTag, (tag) {
    final inner = tag[1]!.replaceAllMapped(
      _tagOrText,
      (part) => part[0]!.startsWith('<')
          ? part[0]!
          : part[0]!.replaceAll(_turSeifHidden, ''),
    );
    return '$_turSeifOpen$inner</b>';
  });
}

final RegExp _openingLetter = RegExp(r'^(?:\s|<[^>]*>)*\(([^()\s]+)\)');

/// האם [html] כבר נפתח באות הסעיף של [label] ("סעיף ג" מול "(ג) ..."),
/// כך שהסמן המוזרק רק היה משכפל אותה.
bool lineOpensWithSeifLetter(String? html, String label) {
  if (html == null || !label.startsWith('סעיף ')) return false;
  final letter = _openingLetter.firstMatch(html)?.group(1);
  return letter != null && letter == label.substring('סעיף '.length).trim();
}

/// מחלקת ה-CSS של כותרת נושא מוזרקת (מבנה `Topic`), לעיצובה ברנדרר.
const String kSectionHeadingClass = 'section-heading';

/// מחלקת ה-CSS של ציון עלייה בחומש ("ראשון", "שני"...), שמוצג עדין מכותרת.
const String kAliyahHeadingClass = 'aliyah-heading';

/// שמות העליות כפי שהם במבנה `Parasha` של החומש (ילדי הפרשה ברמה 1).
const Set<String> kAliyahLabels = {
  'ראשון',
  'שני',
  'שלישי',
  'רביעי',
  'חמישי',
  'שישי',
  'שביעי',
  'מפטיר',
};

/// האם [label] הוא שם עלייה (ולא, למשל, "פסוק כה" שגם הוא ילד של פרשה).
bool isAliyahLabel(String label) => kAliyahLabels.contains(label.trim());

/// סוג כותרת מוזרקת כפי שנקבע במקור הכותרות.
enum InlineSectionHeadingKind { section, aliyah }

typedef InlineSectionHeading = ({String label, InlineSectionHeadingKind kind});
typedef InlineSectionHeadingRow = ({
  int lineIndex,
  String label,
  InlineSectionHeadingKind kind,
});

/// כותרות שנפתחות בשורה, כל אחת כבלוק `<h3>`.
String sectionHeadingsHtml(List<InlineSectionHeading> headings) => headings.map(
  (heading) {
    final extraClass = heading.kind == InlineSectionHeadingKind.aliyah
        ? ' $kAliyahHeadingClass'
        : '';
    return '<h3 class="$kSectionHeadingClass$extraClass">${heading.label}</h3>';
  },
).join();

final RegExp _bracketPrefix = RegExp(r'^\s*\[[^\]]*\]\s*');

/// תווית כותרת נושא לתצוגה: בלי BOM ובלי קידומת בסוגריים ("[סימן א] ")
/// שמשכפלת את כותרת הסימן הגלויה.
String cleanSectionHeadingLabel(String label) =>
    label.replaceAll('\ufeff', '').replaceFirst(_bracketPrefix, '').trim();

final Set<String> _parashaKeys = {
  for (final parasha in kAllParashotOrder) _normalizeForMatch(parasha),
};

/// תווית כותרת פרשה: "נח" ← "פרשת נח". תווית שאינה שם פרשה ("הקדמה",
/// "ספר בראשית") מחזירה null — היא לא פרשה ולא מוזרקת.
String? parashaHeadingLabel(String label) {
  final key = _normalizeForMatch(label);
  if (key.startsWith('פרשת ')) return label.trim();
  final isParashaName = _parashaKeys.any(
    (parasha) => key == parasha || key.startsWith('$parasha '),
  );
  return isParashaName ? 'פרשת ${label.trim()}' : null;
}

/// מבנה החלוקה החודשית של תהלים (מספריא): עלה אחד לכל יום בחודש.
const String kMonthlyCycleStructureKey = '30 Day Cycle';

bool isTehillimBookTitle(String title) => title == 'תהלים' || title == 'תהילים';

/// מבני הכותרות החלופיות שכותרותיהם מוזרקות לגוף הטקסט
/// ([buildSectionHeadings]). ב-`Parasha` — הפרשה (רמה 0) והעליות שלה (רמה 1).
bool injectsSectionHeadings(String structureKey, {String? bookTitle}) =>
    structureKey == 'Topic' ||
    structureKey == 'Parasha' ||
    structureKey == kMonthlyCycleStructureKey ||
    (isTehillimBookTitle(bookTitle ?? '') &&
        (structureKey == 'Book' || structureKey == '7 Day Cycle'));

final RegExp _dayDigits = RegExp(r'^(?:day\s*)?(\d+)$', caseSensitive: false);
final RegExp _dayLetters = RegExp('^(?:יום\\s+)?([א-ת]{1,2})(?:\\s+לחודש)?\$');

/// תווית יום בחלוקה החודשית: "יום ד׳" / "Day 4" ← "יום ד׳ לחודש".
/// תווית שאינה יום 1–30 חוזרת כמות שהיא.
String monthlyCycleHeadingLabel(String label) {
  final trimmed = label.trim();
  final plain = trimmed.replaceAll(RegExp('[\'"׳״]'), '');
  final digits = _dayDigits.firstMatch(plain)?.group(1);
  final letters = _dayLetters.firstMatch(plain)?.group(1);
  final day = digits != null
      ? int.tryParse(digits) ?? 0
      : gematriaToNumber(letters ?? '');
  if (day < 1 || day > 30) return trimmed;
  final numeral = toHebrewNumeral(day);
  final marked = numeral.length == 1
      ? '$numeral׳'
      : '${numeral.substring(0, numeral.length - 1)}״${numeral.substring(numeral.length - 1)}';
  return 'יום $marked לחודש';
}

final RegExp _regularHeadingLine = RegExp(r'^\s*<h[2-6]\b');

/// כמה שורות כותרת רגילות (h2–h6) צמודות מעל שורת היעד ([linesAbove],
/// מהקרובה לרחוקה). הן תת-חלוקה של הנושא, ולכן כותרת הנושא מוצגת לפניהן.
int sectionHeadingLinesAbove(Iterable<String?> linesAbove) {
  var count = 0;
  for (final line in linesAbove) {
    if (line == null || !_regularHeadingLine.hasMatch(line)) break;
    count++;
  }
  return count;
}

final RegExp _htmlTag = RegExp(r'<[^>]+>');
final RegExp _nikudAndMatres = RegExp(r'[֑-ׇוי]');
final RegExp _nonLetters = RegExp(r'[^א-ת0-9 ]');
final RegExp _spaces = RegExp(r'\s+');

// בלי ו/י: הכותרת בעץ ובגוף הספר כתובות לעיתים בכתיב שונה (בביאור/בְּבֵאוּר).
String _normalizeForMatch(String text) => text
    .replaceAll(_htmlTag, ' ')
    .replaceAll(_nikudAndMatres, '')
    .replaceAll(_nonLetters, ' ')
    .replaceAll(_spaces, ' ')
    .trim();

/// תחילית של [_normalizeForMatch] באורך [length] לפחות, או השורה כולה.
/// חותכים לפני תגית פתוחה: אחרת תוכן התגית היה נשאר בנרמול.
String _normalizedPrefix(String line, int length) {
  for (var end = length * 2; end < line.length; end *= 2) {
    final open = line.indexOf('<', line.lastIndexOf('>', end - 1) + 1);
    final prefix = _normalizeForMatch(
      line.substring(0, open >= 0 && open < end ? open : end),
    );
    if (prefix.length >= length) return prefix;
  }
  return _normalizeForMatch(line);
}

/// כותרות הנושא להזרקה, לפי שורת העוגן שלהן. [rows] ממוינות לפי שורה ורמה;
/// [lineAt] מחזיר את תוכן השורה, או null מחוץ לספר; נקרא רק לשורות שהבדיקה
/// מגיעה אליהן, כדי שקורא עצל יפענח מעט שורות.
///
/// כותרת אינה עולה אל שורה שרשומה אחרת מעוגנת בה (גם רשומה גלויה שלא
/// הוזרקה): שם מתחילה הרשומה הקודמת — לרוב ההורה ("פרק א" מעל "משנה א").
Map<int, List<InlineSectionHeading>> buildSectionHeadings(
  Iterable<InlineSectionHeadingRow> rows,
  String? Function(int lineIndex) lineAt,
) {
  final anchoredLines = {for (final row in rows) row.lineIndex};
  final headings = <int, List<InlineSectionHeading>>{};
  for (final row in rows) {
    final label = cleanSectionHeadingLabel(row.label);
    if (label.isEmpty) continue;
    String? above(int offset) => lineAt(row.lineIndex - offset);
    final window = const [0, 1, 2].map(above);
    final visible = row.kind == InlineSectionHeadingKind.aliyah
        ? _isAliyahHeadingVisible(label, window)
        : isSectionHeadingVisible(label, window);
    if (visible) continue;
    final liftable = const [
      1,
      2,
    ].takeWhile((offset) => !anchoredLines.contains(row.lineIndex - offset));
    final anchor =
        row.lineIndex - sectionHeadingLinesAbove(liftable.map(above));
    headings.putIfAbsent(anchor, () => []).add((label: label, kind: row.kind));
  }
  return headings;
}

final _leadingHeadingTags = RegExp(r'(?:\s*<[^>]+>)*');
final _printedHeadingBoundary = RegExp(r'</|<br\b', caseSensitive: false);

String _printedAliyahLabel(String text) =>
    removeAttachedMarks(text).replaceAll(_nonLetters, ' ').trim();

// שם עלייה יכול להיות גם חלק ממילה בפסוק ("שני" ב"בשנת"), לכן נדרש ציון עצמאי.
bool _isAliyahHeadingVisible(String label, Iterable<String?> windowLines) {
  for (final line in windowLines.nonNulls) {
    final opening = _openingLetter.firstMatch(line);
    if (opening != null && _printedAliyahLabel(opening[1]!) == label) {
      return true;
    }
    final start = _leadingHeadingTags
        .matchAsPrefix(line, opening?.end ?? 0)!
        .end;
    final end = line.indexOf('<', start);
    if (end != -1 && _printedHeadingBoundary.matchAsPrefix(line, end) == null) {
      continue;
    }
    final text = line.substring(start, end == -1 ? null : end);
    if (_printedAliyahLabel(text) == label) return true;
  }
  return false;
}

/// האם הכותרת כבר גלויה בפתיחת שורת היעד או באחת השורות שלפניה
/// ([windowLines]) — שלוש מילותיה הראשונות בראש אחת מהן.
bool isSectionHeadingVisible(String label, Iterable<String?> windowLines) {
  final key = _normalizeForMatch(label).split(' ').take(3).join(' ');
  if (key.isEmpty) return true;
  for (final line in windowLines) {
    if (line == null) continue;
    final index = _normalizedPrefix(line, key.length + 9).indexOf(key);
    // מעט תווים לפני — מספור כמו "(א)" בראש השורה.
    if (index >= 0 && index <= 8) return true;
  }
  return false;
}
