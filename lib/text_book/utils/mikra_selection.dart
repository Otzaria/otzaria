/// בחירה והעתקה בספר מקרא: חלון הבחירה חייב לראות את השורות כפי שהן מוצגות
/// (בלי מספר הפסוק, כותרת פרק ריקה), אחרת בחירה שחוצה פסוק או פרק לא תימצא.
/// הצרכנים (הערות, תוספים, דיווח טעות) מקבלים עמודות בשורה הרגילה, ולכן
/// עמודה בטקסט המוצג מוסטת בחזרה באורך מספר הפסוק שהוסר.
///
/// ההעתקה כמו התצוגה, בלי מספר הפסוק, ובלי סימוני הפרשיות {פ} ו-{ס}.
library;

import 'dart:math' as math;

import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/text_book/utils/mikra_structure.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// השורה [line] כפי שהיא מוצגת במקרא, להתאמת הבחירה. [html] — השורה אחרי
/// הזרקת הסימונים של המסך.
String mikraSelectionHtml(MikraStructure mikra, int line, String html) =>
    mikra.isHiddenLine(line) ? '' : mikraDisplayHtml(html);

/// כמה תווים להוסיף לעמודה [column] בשורה המוצגת במקרא כדי להגיע לעמודה בשורה
/// הרגילה המרונדרת: מספר הפסוק שהוסר מתחילתה, ולפני [column] — גם הקרי
/// והסוגריים של כל כתיב שהקרי שלו עבר לגליון. 0 כשאין התאמה ודאית.
int mikraColumnShift({
  required String rawLine,
  required int line,
  required MikraStructure mikra,
  required RenderSettings settings,
  int? column,
}) {
  if (mikra.isHiddenLine(line)) return 0;
  final standard = renderSelectionLine(rawText: rawLine, settings: settings);
  final shown = renderSelectionLine(
    rawText: mikraDisplayHtml(rawLine),
    settings: settings,
  );
  if (shown.isEmpty) return 0;
  final pieces = mikraKetivQerePieces(rawLine);
  // מקום הכתיב בשורה המוצגת: הטקסט שלפניו, ובסופו סימן שאינו בטקסט.
  int shownAt(int rawOffset) {
    const mark = '\uE000';
    return renderSelectionLine(
      rawText: '${mikraDisplayHtml(rawLine.substring(0, rawOffset))}$mark',
      settings: settings,
    ).indexOf(mark);
  }

  String rendered(String html) =>
      renderSelectionLine(rawText: html, settings: settings);
  // ראש הטקסט המוצג מופיע בשורה הרגילה מיד אחרי מספר הפסוק; סוף השורה
  // (סימוני הפרשיות) עשוי להיות שונה ברווחים, ולכן אין משווים אותו. הראש
  // נגמר לפני הכתיב הראשון, שבשורה הרגילה הוא עם הקרי; כתיב בראש השורה —
  // מחפשים אותו כמות שהוא בשורה הרגילה.
  final limit = pieces.isEmpty ? shown.length : shownAt(pieces.first.start);
  final head = limit > 0
      ? shown.substring(0, math.min(limit, 16))
      : rendered(rawLine.substring(pieces.first.start, pieces.first.end));
  final at = head.isEmpty ? -1 : standard.indexOf(head);
  final prefix = at > 0 ? at : 0;
  if (column == null) return prefix;
  var shift = prefix;
  for (final piece in pieces) {
    final before = shownAt(piece.start);
    if (before < 0 || column <= before) break;
    shift +=
        rendered(rawLine.substring(piece.start, piece.end)).length -
        // רווח בסוף הכתיב (במקום מקף הקרי) נספר: הסימן אחריו מונע את גזימתו.
        rendered('${piece.body}\uE000').indexOf('\uE000');
  }
  return shift;
}

final RegExp _copyMarkHtml = RegExp(
  r'(?:&nbsp;|\s|\u00A0)*<span class="mam-spi-(?:pe|samekh)">.*?</span>'
  r'(?:\s*<br\s*/?>)?',
  dotAll: true,
);
final RegExp _copyMarkText = RegExp(
  '[ \t\u00A0\u2003]*\\{[\u05E4\u05E1]\\}[ \t\u00A0\u2003]*',
);
final RegExp _spacesBeforeBreak = RegExp(r' +\n');
final RegExp _spacesAfterBreak = RegExp(r'\n +');

/// שורת מקור להעתקה במקרא ("העתק את כל הפסקה"): בלי מספר הפסוק ובלי סימוני
/// הפרשיות. סתומה באמצע השורה נשארת רווח אחד; פתוחה באמצע פסוק — שבירת שורה,
/// כמו בתצוגה.
String mikraCopyHtml(String html) =>
    stripMikraVersePrefix(
          mikraKetivQereHtml(html).replaceAll(kMikraQereGap, ''),
        )
        .replaceAllMapped(
          _copyMarkHtml,
          (m) => m[0]!.contains('mam-spi-pe') && !mikraBlankAfter(m)
              ? '<br>'
              : ' ',
        )
        .trimRight();

/// טקסט נבחר להעתקה במקרא: בלי {פ} ו-{ס} ובלי ריווח הסתומה.
String mikraCopyText(String text) => text
    .replaceAll(_copyMarkText, ' ')
    .replaceAll(_spacesBeforeBreak, '\n')
    .replaceAll(_spacesAfterBreak, '\n')
    .trim();

/// שורות המקור להעתקת בחירה במקרא: השורה [index] כמו בהעתקה, כדי שה-HTML
/// המעוצב שנגזר ממנה יתאים לטקסט שהועתק. שאר השורות כמות שהן.
List<String> mikraCopyContent(List<String> content, int? index) {
  if (index == null || index < 0 || index >= content.length) return content;
  return List<String>.of(content)..[index] = mikraCopyHtml(content[index]);
}
