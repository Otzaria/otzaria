import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';

// #4394, הערה ב של Bshlomecha על PR #7346 (16.12): כתב מרובע לצד כתב
// המקורות — "העיקרון המנחה צריך להיות בזוגות מקבילים":
// - חלקים של אותו ספר: מכנה משותף — אותו גופן, וסוגריים שונים.
// - מפרשים מקבילים (כמו מג"א וט"ז): אותם סוגריים, אחד בכתב מרובע ואחד במקורות.
// ובלי הדגשה: כתב מרובע עדיף עליה (סבב 4).

LinkAnchorVariant _variantOf(String title) =>
    kLinkAnchorVariants[linkAnchorStyleIndexFor(title)];

String _describe(String title) {
  final variant = _variantOf(title);
  return '$title: ${variant.tier.name} ${variant.delimiter.wrap('א')} '
      '${variant.square ? 'מרובע' : 'מקורות'}${variant.bold ? ' מודגש' : ''}';
}

/// חלקים של אותו ספר שיש להם ציונים בשו"ע ובטור (ספריה v42). חידושים
/// וביאורים של נתיבות המשפט מאוחדים בכוונה (Y-PLONI), ואינם כאן.
const _partsOfOneBook = [
  ('אורים ותומים, אורים', 'אורים ותומים, תומים'),
  ('חוות דעת ביאורים', 'חוות דעת חדושים'),
  ('כרתי על שולחן ערוך יורה דעה', 'פלתי על שולחן ערוך יורה דעה'),
  ('פרישה', 'דרישה'),
];

/// מפרשים מקבילים באותו ספר בסיס.
const _parallel = [
  // אורח חיים.
  ('מגן אברהם', 'טורי זהב על שולחן ערוך אורח חיים'),
  // יורה דעה: ש"ך וט"ז; כרתי (ביאורים) מול ביאורי חוות דעת, ופלתי
  // (חידושים) מול חידושי חוות דעת.
  ('שפתי כהן על שולחן ערוך יורה דעה', 'טורי זהב על שולחן ערוך יורה דעה'),
  ('כרתי על שולחן ערוך יורה דעה', 'חוות דעת ביאורים'),
  ('פלתי על שולחן ערוך יורה דעה', 'חוות דעת חדושים'),
  // אבן העזר.
  ('חלקת מחוקק', 'בית שמואל'),
  // חושן משפט.
  (
    'שפתי כהן על שולחן ערוך חושן משפט',
    'מאירת עיניים על שולחן ערוך חושן משפט',
  ),
  // טור: בית יוסף וב"ח — "זוג מקביל, כמו מג"א וט"ז" (Bshlomecha על PR
  // #7669, 17.12).
  ('בית יוסף', 'ב"ח'),
];

/// כל המפרשים שיש להם ציונים בשו"ע ובטור (ספריה v42).
const _allCommentators = [
  'משנה ברורה',
  'באר הגולה על שולחן ערוך אורח חיים',
  'מגן אברהם',
  'באר היטב אורח חיים',
  'טורי זהב על שולחן ערוך אורח חיים',
  'שערי תשובה על שולחן ערוך אורח חיים',
  'עטרת זקנים על שולחן ערוך אורח חיים',
  'חק יעקב על שולחן ערוך אורח חיים',
  'אשל אברהם על שולחן ערוך אורח חיים',
  'ביאור הגר"א על שולחן ערוך יורה דעה',
  'שפתי כהן על שולחן ערוך יורה דעה',
  'באר היטב יורה דעה',
  'טורי זהב על שולחן ערוך יורה דעה',
  'נקודות הכסף על שולחן ערוך יורה דעה',
  'חוות דעת חדושים',
  'חוות דעת ביאורים',
  'כרתי על שולחן ערוך יורה דעה',
  'פלתי על שולחן ערוך יורה דעה',
  'חדושי הלכות נדה על שולחן ערוך יורה דעה',
  'חידושי הלכות נדה על שולחן ערוך יורה דעה',
  'תורת השלמים על שולחן ערוך יורה דעה',
  'בית שמואל',
  'חלקת מחוקק',
  'מאירת עיניים על שולחן ערוך חושן משפט',
  'שפתי כהן על שולחן ערוך חושן משפט',
  'נתיבות המשפט, חידושים על שולחן ערוך חושן משפט',
  'קצות החושן על שולחן ערוך חושן משפט',
  'אורים ותומים, אורים',
  'אורים ותומים, תומים',
  'בית יוסף',
  'ב"ח',
  'פרישה',
  'דרישה',
  'דרכי משה',
  'קונטרס אחרון על שולחן ערוך הרב',
];

void main() {
  test('חלקים של אותו ספר — אותו גופן, סוגריים שונים', () {
    for (final (a, b) in _partsOfOneBook) {
      final reason = '${_describe(a)} / ${_describe(b)}';
      expect(_variantOf(a).tier, _variantOf(b).tier, reason: reason);
      expect(_variantOf(a).square, _variantOf(b).square, reason: reason);
      expect(
        _variantOf(a).delimiter,
        isNot(_variantOf(b).delimiter),
        reason: reason,
      );
    }
  });

  test('מפרשים מקבילים — אותם סוגריים, אחד בכתב מרובע ואחד במקורות', () {
    for (final (a, b) in _parallel) {
      final reason = '${_describe(a)} / ${_describe(b)}';
      expect(_variantOf(a).tier, _variantOf(b).tier, reason: reason);
      expect(_variantOf(a).delimiter, _variantOf(b).delimiter, reason: reason);
      expect(_variantOf(a).square, isNot(_variantOf(b).square), reason: reason);
    }
  });

  test('אף מפרש בשו"ע ובטור אינו מודגש', () {
    for (final title in _allCommentators) {
      expect(_variantOf(title).bold, isFalse, reason: _describe(title));
    }
  });

  // ומי בכתב מרובע בזוג: Bshlomecha ב-#4394 (7.12) — "מג"א מרובע, ט"ז רש"י,
  // וכך בהתאמה בפמ"ג א"א ומ"ז". הט"ז מקביל גם לש"ך ביו"ד, ולכן הש"ך בכתב
  // מרובע, והסמ"ע שמקביל לו בחו"מ — במקורות.
  test('מג"א בכתב מרובע וט"ז במקורות, ואשל אברהם כמו מג"א', () {
    const square = [
      'מגן אברהם',
      'אשל אברהם על שולחן ערוך אורח חיים',
      'שפתי כהן על שולחן ערוך יורה דעה',
      'שפתי כהן על שולחן ערוך חושן משפט',
    ];
    const sources = [
      'טורי זהב על שולחן ערוך אורח חיים',
      'טורי זהב על שולחן ערוך יורה דעה',
      'טורי זהב על שולחן ערוך אבן העזר',
      'מאירת עיניים על שולחן ערוך חושן משפט',
    ];
    for (final title in square) {
      expect(_variantOf(title).square, isTrue, reason: _describe(title));
    }
    for (final title in sources) {
      expect(_variantOf(title).square, isFalse, reason: _describe(title));
    }
  });

  // Bshlomecha על PR #7669 (17.12): "ב"י וב"ח אמורים להיות זוג מקביל, כמו
  // מג"א וט"ז. לא יתכן שהב"ח יקבל סוגריים מסולסלים. ואדרבה - דרכי משה אמור
  // להיות בהדרגה למטה מב"י [אמנם לא קומה אחריו, אבל חצי..], ומתאים לו
  // מקורות."
  group('טור: ב"י וב"ח זוג מקביל, ודרכי משה חצי קומה מתחת לב"י', () {
    test('ב"י בכתב מרובע וב"ח במקורות, כמו מג"א וט"ז', () {
      expect(
        _variantOf('בית יוסף').square,
        isTrue,
        reason: _describe('בית יוסף'),
      );
      expect(_variantOf('ב"ח').square, isFalse, reason: _describe('ב"ח'));
      expect(
        _variantOf('ב"ח').tier,
        _variantOf('בית יוסף').tier,
        reason: '${_describe('בית יוסף')} / ${_describe('ב"ח')}',
      );
    });

    test('ב"ח לעולם אינו בסוגריים מסולסלים — גם לא בראש הקטע במפרש', () {
      expect(
        _variantOf('ב"ח').delimiter,
        isNot(LinkAnchorDelimiter.braces),
        reason: _describe('ב"ח'),
      );
      final bach = Link(
        heRef: 'ב"ח, אורח חיים, א, א',
        index1: 1,
        path2: 'ב"ח',
        index2: 1,
        connectionType: 'commentary',
        anchorStart: 4,
        anchorLabel: 'א',
      );
      expect(anchorMarkerText(bach), isNot(contains('{')));
      final head = markCommentaryHeadLetter('{א} <b>ומ"ש</b>. כתב', bach);
      expect(head, contains('data-marker="[א]"'));
    });

    test('דרכי משה במקורות, באותה קומה של ב"י — והב"י בולט ממנו בכתב '
        'המרובע', () {
      final by = _variantOf('בית יוסף');
      final dm = _variantOf('דרכי משה');
      final reason = '${_describe('בית יוסף')} / ${_describe('דרכי משה')}';
      expect(dm.square, isFalse, reason: reason);
      expect(dm.tier, by.tier, reason: reason);
      expect(by.square, isTrue, reason: reason);
      // ודרכי משה אינו נראה כב"ח, שנפגש איתו באותה שורה.
      expect(dm.delimiter, isNot(_variantOf('ב"ח').delimiter), reason: reason);
    });
  });
}
