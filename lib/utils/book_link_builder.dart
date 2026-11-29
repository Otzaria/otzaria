// לוגיקה טהורה לבניית קישורי deep link לספרים.
// קובץ זה אינו תלוי ב-Flutter ולכן ניתן לבדיקה עם dart test רגיל.

import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';

/// ערך הפרמטר `source` בקישור: אין לרשמי, `user` לאישי, `db:<slug>` למצורף.
String? bookLinkSourceParam(BookSource source) => switch (source) {
  OfficialBookSource() => null,
  UserBookSource() => 'user',
  AttachedBookSource(:final slug) => 'db:$slug',
};

/// המקור מתוך הפרמטר `source` של קישור (בלי פרמטר — רשמי). null לערך לא מוכר.
BookSource? parseBookLinkSourceParam(String? value) {
  if (value == null) return BookSource.official;
  final trimmed = value.trim();
  final lower = trimmed.toLowerCase();
  if (lower == 'official') return BookSource.official;
  if (lower == 'user') return BookSource.user;
  if (lower.startsWith('db:')) {
    final slug = trimmed.substring(3);
    return BookSource.isValidSlug(slug) ? BookSource.attached(slug) : null;
  }
  return null;
}

String _bookSourceSuffix(BookSource source) {
  final param = bookLinkSourceParam(source);
  return param == null ? '' : '?source=${Uri.encodeQueryComponent(param)}';
}

String _queryPrefix(BookSource source) {
  final param = bookLinkSourceParam(source);
  return param == null ? '?' : '?source=${Uri.encodeQueryComponent(param)}&';
}

/// בניית קישור ישיר לספר טקסט לפי מזהה ומקור.
String buildBookLink(int bookId, {BookSource source = BookSource.official}) =>
    'otzaria://open/book/$bookId${_bookSourceSuffix(source)}';

/// בניית קישור ישיר לספר PDF לפי מזהה ומקור.
String buildPdfBookLink(
  int bookId, {
  BookSource source = BookSource.official,
}) => 'otzaria://open/pdf/$bookId${_bookSourceSuffix(source)}';

/// בניית קישור ישיר למקטע ספציפי בספר טקסט.
/// ערכי index שליליים מוחלפים ב-0.
String buildSectionLink(
  int bookId,
  int index, {
  BookSource source = BookSource.official,
}) =>
    'otzaria://open/book/$bookId${_queryPrefix(source)}index=${index < 0 ? 0 : index}';

/// בניית קישור ישיר לעמוד ספציפי בספר PDF.
/// ערכי page שליליים מוחלפים ב-1.
String buildPdfPageLink(
  int bookId,
  int page, {
  BookSource source = BookSource.official,
}) =>
    'otzaria://open/pdf/$bookId${_queryPrefix(source)}index=${page < 1 ? 1 : page}';

/// בניית קישור למקטע עם הדגשת המקטע כולו.
/// ערכי index שליליים מוחלפים ב-0.
String buildSectionMarkLink(
  int bookId,
  int index, {
  BookSource source = BookSource.official,
}) =>
    'otzaria://open/book/$bookId${_queryPrefix(source)}index=${index < 0 ? 0 : index}&mark';

/// בניית קישור למקטע עם הדגשת טקסט ספציפי.
/// text ריק או רווחים בלבד → מחזיר null (לא לבנות קישור).
/// ערכי index שליליים מוחלפים ב-0.
String? buildTextMarkLink(
  int bookId,
  int index,
  String text, {
  BookSource source = BookSource.official,
  TextHighlightRange? range,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final encoded = Uri.encodeComponent(trimmed);
  final target = range?.isValid == true ? range : null;
  final first = target?.startLine ?? (index < 0 ? 0 : index);
  final bounds = target == null
      ? ''
      : '&endIndex=${target.endLine}&startOffset=${target.startOffset}'
            '&endOffset=${target.endOffset}';
  return 'otzaria://open/book/$bookId${_queryPrefix(source)}index=$first&m=$encoded$bounds';
}

/// בניית רשימת פריטי תת-תפריט "העתק קישור ישיר" עבור תפריט הלחיצה הימנית.
/// הקישור לספר עצמו מוצג בתפריט "אפשרויות נוספות" שבסרגל העליון, ולכן אינו
/// כלול כאן כדי למנוע כפילות.
/// מחזיר 2 פריטים ללא טקסט מסומן, 3 פריטים עם טקסט מסומן לא-ריק.
/// כל פריט מכיל label ו-link (link יכול להיות null אם הבנייה נכשלה).
List<({DirectLinkKind kind, String label, String? link})>
buildDirectLinkSubmenuEntries({
  required int bookId,
  BookSource source = BookSource.official,
  required int index,
  required String? selectedText,
  TextMarkSelection? markSelection,
}) {
  final entries = <({DirectLinkKind kind, String label, String? link})>[
    (
      kind: DirectLinkKind.section,
      label: 'העתק קישור למקטע זה',
      link: buildSectionLink(bookId, index, source: source),
    ),
    (
      kind: DirectLinkKind.sectionMark,
      label: 'העתק קישור עם הדגשת המקטע',
      link: buildSectionMarkLink(bookId, index, source: source),
    ),
  ];

  final text = markSelection?.text ?? selectedText;
  if (text != null && text.trim().isNotEmpty) {
    entries.add((
      kind: DirectLinkKind.textMark,
      label: 'העתק קישור עם הדגשת הטקסט',
      link: buildTextMarkLink(
        bookId,
        markSelection?.index ?? index,
        text,
        source: source,
        range: markSelection?.range,
      ),
    ));
  }

  return entries;
}

/// סוג הקישור שכל פריט בתת-התפריט מייצר. הקובץ הזה הוא לוגיקה טהורה ואינו
/// מכיר `IconData`, ולכן הוא מוסר את הסוג ושכבת ה-UI בוחרת לו אייקון.
enum DirectLinkKind { section, sectionMark, textMark }
