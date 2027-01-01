/// ציוני המפרשים בתוך ספר הבסיס: הקומה, הסוגריים, הגופן וההדגשה של כל מפרש,
/// ומפרשים שאינם מסומנים על בסיס מסוים. הועבר מ-link_anchor_markers.dart.
library;

import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';

/// הקצאת וריאנט טיפוגרפי קבוע לכל מפרש שיש לו עוגני-מילה — לסמני-האות
/// (עוגן-נקודה) בלבד: הקומה שלו בהיררכיה וכתב מרובע או רש"י
/// ([kLinkAnchorCommentatorTiers]).
///
/// הווריאנט נגזר מהכותרת עצמה, ולכן אינו משתנה כשטעינת חלון גלילה מוסיפה
/// מפרשים חדשים לרשימה.
Map<String, int> anchorStyleIndexByCommentator(Iterable<Link> links) {
  final titles = links
      .where((link) => link.anchorStart != null)
      .map((link) => link.path2)
      .toSet();
  return {for (final title in titles) title: linkAnchorStyleIndexFor(title)};
}

/// הקומה, הסוגריים, הגופן וההדגשה של ציוני המפרשים, לפי תחילת שם הספר
/// (#4394, העקרונות של Bshlomecha). שם שמתחיל במפתח ואחריו רווח מתאים, למשל
/// "באר היטב אורח חיים" ו"טורי זהב על שולחן ערוך יורה דעה".
///
/// ההבחנה העיקרית בתוך קומה היא (עגולים) מול [מרובעים], כמו בשולחן ערוך
/// הנדפס; {מסולסלים} וכתב מרובע — כשמפרש נוסף צריך הבחנה משלו על אותו דף
/// (כתב מרובע עדיף על הדגשה). כתב עילי בלי סוגריים — רק למפרש אחד מאלה
/// שנפגשים על אותו דף.
const Map<String, LinkAnchorVariant> kLinkAnchorCommentatorVariants = {
  // נושאי כלים ראשיים.
  'מגן אברהם': LinkAnchorVariant(LinkAnchorTier.primary),
  'טורי זהב': LinkAnchorVariant(
    LinkAnchorTier.primary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  // משנה ברורה — {מסולסלים}: בעגולים ובמרובעים כבר מג"א וט"ז באו"ח.
  'משנה ברורה': LinkAnchorVariant(
    LinkAnchorTier.primary,
    delimiter: LinkAnchorDelimiter.braces,
  ),
  // קצות החושן בחו"מ: נתיבות המשפט מובל ממנו, ולכן בולט יותר — כתב מרובע
  // (Bshlomecha: עדיף על הדגשה).
  'קצות החושן': LinkAnchorVariant(
    LinkAnchorTier.primary,
    delimiter: LinkAnchorDelimiter.braces,
    square: true,
  ),
  'שפתי כהן': LinkAnchorVariant(LinkAnchorTier.primary),
  'מאירת עיניים': LinkAnchorVariant(
    LinkAnchorTier.primary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  'חלקת מחוקק': LinkAnchorVariant(LinkAnchorTier.primary),
  // באבן העזר גם ט"ז במרובעים.
  'בית שמואל': LinkAnchorVariant(
    LinkAnchorTier.primary,
    delimiter: LinkAnchorDelimiter.brackets,
    square: true,
  ),
  // נושאי כלים שניים.
  'באר היטב': LinkAnchorVariant(LinkAnchorTier.secondary),
  'שערי תשובה': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  'פתחי תשובה': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  'ביאור הגר"א': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.braces,
  ),
  'עטרת זקנים': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.braces,
  ),
  'חק יעקב': LinkAnchorVariant(LinkAnchorTier.secondary, square: true),
  // בחו"מ: חידושים וביאורים של נתיבות המשפט — סגנון אחד (Bshlomecha).
  'נתיבות המשפט': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  // אורים ותומים בחו"מ — כתב מרובע: עגולים ומסולסלים בכתב מקורות כבר לבאר
  // היטב ולגר"א.
  'אורים ותומים, אורים': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    square: true,
  ),
  'אורים ותומים, תומים': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.braces,
    square: true,
  ),
  'שער הציון': LinkAnchorVariant(LinkAnchorTier.secondary),
  // ביורה דעה: חוות דעת נפגש באותו מקום עם כרתי (בסוגריים מרובעים, מודגש)
  // ועם הגר"א (במסולסלים) — כתב מרובע מבדיל אותו משניהם (PR #7346).
  'חוות דעת חדושים': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.brackets,
    square: true,
  ),
  'חוות דעת ביאורים': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.braces,
    square: true,
  ),
  // בטור: בית יוסף במרובעים ומודגש, דרישה בעגולים — פרישה ודרכי משה בכתב
  // מרובע, כדי שלא יקבלו את הסימון של בית יוסף.
  'פרישה': LinkAnchorVariant(LinkAnchorTier.secondary, square: true),
  'דרכי משה': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.brackets,
    square: true,
  ),
  // ברי"ף בבא קמא: רבינו אפרים נפגש עם שלטי הגיבורים, והשגות הראב"ד עם
  // חידושי אנשי שם — ובלי שורה כאן כל זוג היה מקבל אותו ציון.
  'רבינו אפרים': LinkAnchorVariant(
    LinkAnchorTier.secondary,
    delimiter: LinkAnchorDelimiter.brackets,
    square: true,
  ),
  'השגות הראב"ד': LinkAnchorVariant(LinkAnchorTier.secondary, square: true),
  // שלישיים: הערות על הערות — כתב עילי.
  'באר הגולה': LinkAnchorVariant(
    LinkAnchorTier.tertiary,
    delimiter: LinkAnchorDelimiter.none,
  ),
  // ביורה דעה הוא נפגש עם באר הגולה.
  'נקודות הכסף': LinkAnchorVariant(
    LinkAnchorTier.tertiary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  'יכין': LinkAnchorVariant(
    LinkAnchorTier.tertiary,
    delimiter: LinkAnchorDelimiter.none,
  ),
  'בועז': LinkAnchorVariant(
    LinkAnchorTier.tertiary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  // הגהות שנפגשות על אותו דף ברי"ף ובסמ"ק — כל אחת בסוגריים משלה; לפני
  // המפתח הכללי "הגהות", שאחרת היה נותן לכולן אותו ציון.
  'הגהות מאלפס ישן': LinkAnchorVariant(
    LinkAnchorTier.tertiary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  'הגהות חוות יאיר': LinkAnchorVariant(
    LinkAnchorTier.tertiary,
    delimiter: LinkAnchorDelimiter.braces,
  ),
  'הגהות חדשות': LinkAnchorVariant(
    LinkAnchorTier.tertiary,
    delimiter: LinkAnchorDelimiter.brackets,
  ),
  'הגהות': LinkAnchorVariant(LinkAnchorTier.tertiary),
};

/// מפרשים שאינם מסומנים בתוך ספר בסיס מסוים, לפי שם הבסיס ותחילת שם המפרש
/// (#4394, Bshlomecha): פמ"ג מקושר על מגן אברהם וט"ז, ולא על השולחן ערוך
/// עצמו.
const Map<String, List<String>> kLinkAnchorHiddenOnBase = {
  'שולחן ערוך, אורח חיים': ['פרי מגדים'],
};

/// האם ציוני [commentator] אינם מוצגים בתוך [baseTitle].
bool linkAnchorHiddenOnBase(String? baseTitle, String commentator) =>
    kLinkAnchorHiddenOnBase[baseTitle]?.any(
      (key) => _titleMatches(commentator, key),
    ) ??
    false;

/// אינדקס הווריאנט של המפרש [title]. מפרש שאינו בטבלה הוא בקומה השנייה,
/// והסוגריים וההדגשה נגזרים מהשם — כדי ששני מפרשים לא מוכרים על אותו דף
/// יובחנו לעתים קרובות.
int linkAnchorStyleIndexFor(String title) {
  for (final MapEntry(:key, value: variant)
      in kLinkAnchorCommentatorVariants.entries) {
    if (_titleMatches(title, key)) {
      return linkAnchorVariantIndex(
        variant.tier,
        delimiter: variant.delimiter,
        bold: variant.bold,
        square: variant.square,
      );
    }
  }
  var hash = 0x811c9dc5;
  for (final rune in title.runes) {
    hash = ((hash ^ rune) * 0x01000193) & 0xffffffff;
  }
  const delimiters = [
    LinkAnchorDelimiter.parentheses,
    LinkAnchorDelimiter.brackets,
    LinkAnchorDelimiter.braces,
  ];
  return linkAnchorVariantIndex(
    LinkAnchorTier.secondary,
    delimiter: delimiters[(hash >> 1) % delimiters.length],
    bold: hash.isOdd,
  );
}

bool _titleMatches(String title, String key) =>
    title == key || title.startsWith('$key ') || title.startsWith('$key,');
