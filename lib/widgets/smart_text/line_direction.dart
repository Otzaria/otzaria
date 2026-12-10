import 'dart:ui' show TextDirection;

/// כיוון הבסיס של שורת ספר, לפי הטקסט הגלוי שלה.
///
/// הקורא כולו RTL, ולכן שורה באנגלית — גם עם מעט עברית באמצע — הוצגה מיושרת
/// לימין, והפיסוק שבקצותיה עבר לצד הלא נכון (סימן השאלה שבסוף
/// `Is one permitted…?` הופיע בקצה הימני). שורה שהתו החזק הראשון בה לטיני
/// **וגם** יש בה יותר אותיות לטיניות מאותיות RTL מוצגת LTR ומיושרת לשמאל.
///
/// התנאי הכפול שומר על שורה עברית שמתחילה במילה לועזית (`R' משה כתב…`):
/// היא נשארת RTL, כמו שורה עברית שמצטטת באנגלית (`פתחי הלכה – "two ounces".`).
///
/// [TextDirection.rtl] (ברירת המחדל הקיימת) גם כאשר:
/// - בשורה יש תג בלוק (`p`, `div`, כותרת, רשימה, טבלה…): לכל פסקה כיוון משלה,
///   וכיוון מפורש בקובץ (`<div style="direction:ltr">`, `<p dir="ltr">`) גובר.
/// - יש בה כיוון מפורש (`dir=` או `direction`) על תג כלשהו: המחבר הכריע, והמסלול
///   המהיר אינו מיישם `dir="rtl"` פנימי בתוך שורת LTR.
/// - יש בה פחות מ-[minLatinLetters] אותיות לטיניות.
///
/// תוכן `<i class="footnote">` אינו נספר — הוא אינו מוצג בתוך השורה. ישויות
/// מספריות (`&#1488;`) מפוענחות; ישויות בשם (`&nbsp;`) נחשבות ניטרליות.
TextDirection lineBaseDirection(String html) =>
    isLtrDominantLine(html) ? TextDirection.ltr : TextDirection.rtl;

/// מספר האותיות הלטיניות המינימלי לשורת LTR.
const int minLatinLetters = 3;

/// ר' [lineBaseDirection].
bool isLtrDominantLine(String html) {
  var latin = 0;
  var rtl = 0;
  var sawStrong = false;
  final length = html.length;
  var i = 0;
  while (i < length) {
    final c = html.codeUnitAt(i);
    if (c == 0x3C /* < */ ) {
      final end = html.indexOf('>', i + 1);
      if (end < 0) break;
      if (_isBlockTag(html, i + 1, end)) return false;
      if (_hasExplicitDirection(html, i + 1, end)) return false;
      if (_isFootnoteOpen(html, i, end)) {
        final close = html.indexOf('</i>', end + 1);
        if (close < 0) break;
        i = close + 4;
        continue;
      }
      i = end + 1;
      continue;
    }
    var code = c;
    if (c == 0x26 /* & */ ) {
      final semi = html.indexOf(';', i + 1);
      if (semi > i + 1 && semi - i <= 10) {
        code = _numericEntity(html, i + 1, semi) ?? 0x20;
        i = semi + 1;
      } else {
        i++;
      }
    } else {
      i++;
    }
    if (_isLatinLetter(code)) {
      latin++;
      sawStrong = true;
    } else if (_isRtlLetter(code)) {
      // שורה שהתו החזק הראשון בה RTL — יציאה מיידית (רוב שורות הספרייה).
      if (!sawStrong) return false;
      rtl++;
    }
  }
  return latin >= minLatinLetters && latin > rtl;
}

bool _isLatinLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7);

/// אותיות עבריות (כולל צורות מצגת) וערביות.
bool _isRtlLetter(int c) =>
    (c >= 0x05D0 && c <= 0x05F2) ||
    (c >= 0xFB1D && c <= 0xFB4F) ||
    (c >= 0x0620 && c <= 0x064A) ||
    (c >= 0x066E && c <= 0x06D3);

int? _numericEntity(String html, int start, int end) {
  if (html.codeUnitAt(start) != 0x23 /* # */ ) return null;
  final hex =
      start + 1 < end && (html.codeUnitAt(start + 1) | 0x20) == 0x78; // x/X
  return int.tryParse(
    html.substring(start + (hex ? 2 : 1), end),
    radix: hex ? 16 : 10,
  );
}

const Set<String> _blockTags = {
  'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', //
  'table', 'tr', 'td', 'th', 'blockquote', 'pre', 'center', 'hr', //
  'details', 'summary', 'dl', 'dt', 'dd', 'section', 'article',
};

/// שם התג שבין `<` ל-`>` (פותח או סוגר) הוא תג בלוק.
bool _isBlockTag(String html, int start, int end) {
  var s = start;
  if (s < end && html.codeUnitAt(s) == 0x2F /* / */ ) s++;
  var e = s;
  while (e < end) {
    final c = html.codeUnitAt(e) | 0x20;
    final isName =
        (c >= 0x61 && c <= 0x7A) ||
        (html.codeUnitAt(e) >= 0x30 && html.codeUnitAt(e) <= 0x39);
    if (!isName) break;
    e++;
  }
  if (e == s) return false;
  return _blockTags.contains(html.substring(s, e).toLowerCase());
}

final RegExp _footnoteOpen = RegExp(
  r'^<i\b[^>]*\bclass\s*=\s*"[^"]*\bfootnote\b',
  caseSensitive: false,
);

bool _isFootnoteOpen(String html, int start, int end) =>
    end - start > 3 &&
    (html.codeUnitAt(start + 1) | 0x20) == 0x69 /* i */ &&
    _footnoteOpen.hasMatch(html.substring(start, end + 1));

/// לתג שבין `<` ל-`>` יש `dir=` או `direction` ב-style.
bool _hasExplicitDirection(String html, int start, int end) {
  final tag = html.substring(start, end).toLowerCase();
  return tag.contains('dir=') || tag.contains('direction');
}
