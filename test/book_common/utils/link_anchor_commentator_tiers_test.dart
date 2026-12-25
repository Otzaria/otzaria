import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/models/links.dart';

// #4394 (העקרונות של Bshlomecha, סבב 2): ציון המפרש לפי קומתו בהיררכיה —
// ראשי גדול בשורה, שני קטן יותר, שלישי בכתב עילי. בתוך הקומה ההבחנה היא
// בסוגריים (עגולים/מרובעים, ובשעת הדחק מסולסלים) ובהדגשה — לא בכתב רש"י.
// ציון בשורה מוקף רווח דק, והגופן דק וקבוע, בלי תלות בגופן הקריאה.

LinkAnchorVariant _variantOf(String title) =>
    kLinkAnchorVariants[linkAnchorStyleIndexFor(title)];

Link _link(String title, int anchorStart, String label) => Link(
  heRef: '$title, א, $label',
  index1: 1,
  path2: title,
  index2: 1,
  connectionType: 'commentary',
  anchorStart: anchorStart,
  anchorLabel: label,
);

const _thin = ' ';

/// המפרשים שיש להם עוגני-מילה בספרי השולחן ערוך (ספריה v42, טבלת
/// link_anchor), לפי שם הספר כפי שהוא במסד.
const _commentatorsOnBase = {
  'שולחן ערוך, אורח חיים': [
    'משנה ברורה',
    'באר הגולה על שולחן ערוך אורח חיים',
    'מגן אברהם',
    'באר היטב אורח חיים',
    'טורי זהב על שולחן ערוך אורח חיים',
    'שערי תשובה על שולחן ערוך אורח חיים',
    'עטרת זקנים על שולחן ערוך אורח חיים',
    'חק יעקב על שולחן ערוך אורח חיים',
    'אשל אברהם על שולחן ערוך אורח חיים',
  ],
  'שולחן ערוך, יורה דעה': [
    'באר הגולה על שולחן ערוך יורה דעה',
    'ביאור הגר"א על שולחן ערוך יורה דעה',
    'שפתי כהן על שולחן ערוך יורה דעה',
    'באר היטב יורה דעה',
    'טורי זהב על שולחן ערוך יורה דעה',
    'נקודות הכסף על שולחן ערוך יורה דעה',
    'חוות דעת חדושים',
    'חוות דעת ביאורים',
    'כרתי על שולחן ערוך יורה דעה',
    'פלתי על שולחן ערוך יורה דעה',
    // v44 ("חדושי" עד v43).
    'חידושי הלכות נדה על שולחן ערוך יורה דעה',
    'תורת השלמים על שולחן ערוך יורה דעה',
  ],
  'שולחן ערוך, אבן העזר': [
    'באר הגולה על שולחן ערוך אבן העזר',
    'ביאור הגר"א על שולחן ערוך אבן העזר',
    'בית שמואל',
    'באר היטב אבן העזר',
    'חלקת מחוקק',
    'טורי זהב על שולחן ערוך אבן העזר',
  ],
  'שולחן ערוך, חושן משפט': [
    'באר הגולה על שולחן ערוך חושן משפט',
    'ביאור הגר"א על שולחן ערוך חושן משפט',
    'מאירת עיניים על שולחן ערוך חושן משפט',
    'באר היטב חשן משפט',
    'שפתי כהן על שולחן ערוך חושן משפט',
    'נתיבות המשפט, חידושים על שולחן ערוך חושן משפט',
    'נתיבות המשפט, ביאורים על שולחן ערוך חושן משפט',
    'קצות החושן על שולחן ערוך חושן משפט',
    'אורים ותומים, אורים',
    'אורים ותומים, תומים',
  ],
  'טור': ['בית יוסף', 'ב"ח', 'פרישה', 'דרישה', 'דרכי משה'],
  'שולחן ערוך הרב': ['קונטרס אחרון על שולחן ערוך הרב'],
};

/// הגהות שנפגשות על אותו דף ברי"ף, בר"ן, בנימוקי יוסף ובסמ"ק (ספריה v42):
/// המפתח הכללי "הגהות" נתן לכולן אותו ציון.
const _glossesOnSamePage = [
  [
    'הגהות הב"ח על רי"ף בבא מציעא',
    'הגהות מאלפס ישן על בבא מציעא',
    'הגהות חוות יאיר על בבא מציעא',
  ],
  ['הגהות רבנו פרץ על ספר מצוות קטן', 'הגהות חדשות על ספר מצוות קטן'],
];

/// ציונים באותו מקום בשורה, שבהם Y-PLONI מצא סימון זהה לשני מפרשים (PR
/// #7346, ספריה v42): מזהה השורה, האופסט והמפרשים שעוגנו בו.
const _sameSpotInYorehDeah = [
  // יו"ד צא:א.
  (
    6337257,
    39,
    [
      'כרתי על שולחן ערוך יורה דעה',
      'חוות דעת ביאורים',
      'חוות דעת חדושים',
    ],
  ),
  // יו"ד קי:ו.
  (6337374, 146, ['כרתי על שולחן ערוך יורה דעה', 'חוות דעת חדושים']),
  (
    6337374,
    492,
    [
      'פלתי על שולחן ערוך יורה דעה',
      'כרתי על שולחן ערוך יורה דעה',
      'שפתי כהן על שולחן ערוך יורה דעה',
      'חוות דעת חדושים',
    ],
  ),
  // יו"ד קכז:א.
  (
    6337580,
    28,
    [
      'ביאור הגר"א על שולחן ערוך יורה דעה',
      'שפתי כהן על שולחן ערוך יורה דעה',
      'חוות דעת ביאורים',
    ],
  ),
  // יו"ד קסא:א.
  (
    6337837,
    4,
    [
      'טורי זהב על שולחן ערוך יורה דעה',
      'באר הגולה על שולחן ערוך יורה דעה',
      'ביאור הגר"א על שולחן ערוך יורה דעה',
      'שפתי כהן על שולחן ערוך יורה דעה',
      'חוות דעת ביאורים',
    ],
  ),
];

/// מפרשים שאינם נפגשים באותה שורה (ספריה v42: אפס שורות משותפות), ולכן
/// חולקים סגנון: תורת השלמים וחידושי הלכות נדה הם בהלכות נדה ובשר בחלב,
/// ושם אין כרתי ופלתי. כל ששת הסגנונות של הקומה השנייה ביו"ד תפוסים בידי
/// מפרשים שנפגשים באותה שורה (#4394, הערה ב).
const _sharesStyleWith = {
  'תורת השלמים על שולחן ערוך יורה דעה': 'כרתי על שולחן ערוך יורה דעה',
  'חידושי הלכות נדה על שולחן ערוך יורה דעה': 'פלתי על שולחן ערוך יורה דעה',
};

/// שמות שכתיבם השתנה ב-v44: הכתיב עד v43 והכתיב של v44 — אותו ספר.
const _respelledInV44 = [
  (
    'חדושי הלכות נדה על שולחן ערוך יורה דעה',
    'חידושי הלכות נדה על שולחן ערוך יורה דעה',
  ),
  ('רבינו אפרים על בבא קמא', 'רבנו אפרים על בבא קמא'),
];

void main() {
  test('שם שכתיבו השתנה ב-v44 מקבל את הציון שבטבלה בשני הכתיבים', () {
    for (final (old, v44) in _respelledInV44) {
      expect(_variantOf(v44), _variantOf(old), reason: v44);
    }
    // חידושי הלכות נדה כמו פלתי, שאינו נפגש איתו; ב-v44 הוא נפגש עם באר
    // היטב ב-72 שורות ביו"ד.
    expect(
      _variantOf('חידושי הלכות נדה על שולחן ערוך יורה דעה'),
      _variantOf('פלתי על שולחן ערוך יורה דעה'),
    );
    expect(
      _variantOf('חידושי הלכות נדה על שולחן ערוך יורה דעה'),
      isNot(_variantOf('באר היטב יורה דעה')),
    );
    // ברי"ף בבא קמא (v44) רבנו אפרים נפגש עם שלטי הגיבורים, ההגהות וחידושי
    // אנשי שם.
    const rifBavaKamma = [
      'שלטי הגיבורים על בבא קמא',
      'הגהות חוות יאיר על בבא קמא',
      'הגהות הב"ח על רי"ף בבא קמא',
      'הגהות מאלפס ישן על בבא קמא',
      'חידושי אנשי שם על בבא קמא',
    ];
    for (final other in rifBavaKamma) {
      expect(
        _variantOf('רבנו אפרים על בבא קמא'),
        isNot(_variantOf(other)),
        reason: other,
      );
    }
  });

  test('הקומה והסוגריים לפי שם המפרש, כפי שהוא במסד', () {
    const p = LinkAnchorDelimiter.parentheses;
    const b = LinkAnchorDelimiter.brackets;
    const none = LinkAnchorDelimiter.none;
    const expected = {
      'מגן אברהם': (LinkAnchorTier.primary, p),
      // מקביל למג"א — אותם סוגריים; מג"א בכתב מרובע, ט"ז במקורות.
      'טורי זהב על שולחן ערוך אורח חיים': (LinkAnchorTier.primary, p),
      'באר היטב אורח חיים': (LinkAnchorTier.secondary, p),
      'שערי תשובה על שולחן ערוך אורח חיים': (LinkAnchorTier.secondary, b),
      'שער הציון': (LinkAnchorTier.secondary, p),
      'באר הגולה על שולחן ערוך אורח חיים': (LinkAnchorTier.tertiary, none),
      'יכין ברכות': (LinkAnchorTier.tertiary, none),
      // שני מפרשים בכתב עילי שנפגשים על אותו דף — השני בסוגריים.
      'נקודות הכסף על שולחן ערוך יורה דעה': (LinkAnchorTier.tertiary, b),
      'בועז על משנה ברכות': (LinkAnchorTier.tertiary, b),
    };
    for (final MapEntry(key: title, value: (tier, delimiter))
        in expected.entries) {
      final variant = _variantOf(title);
      expect(variant.tier, tier, reason: title);
      expect(variant.delimiter, delimiter, reason: title);
    }
  });

  test('מפרש שאינו בטבלה — קומה שנייה, בסוגריים', () {
    for (final title in [
      'מחצית השקל על שולחן ערוך אורח חיים',
      // תחילית בלי רווח אינה מתאימה: "יכיני" אינו "יכין".
      'יכיני הכל',
    ]) {
      final variant = _variantOf(title);
      expect(variant.tier, LinkAnchorTier.secondary, reason: title);
      expect(variant.delimiter, isNot(LinkAnchorDelimiter.none));
    }
  });

  test('על כל דף בשולחן ערוך כל מפרש מסומן נבדל מחברו', () {
    for (final MapEntry(key: base, value: titles)
        in _commentatorsOnBase.entries) {
      final distinct = titles.where(
        (title) => !_sharesStyleWith.containsKey(title),
      );
      final variants = {
        for (final title in distinct) linkAnchorStyleIndexFor(title): title,
      };
      // חידושים וביאורים של נתיבות המשפט — מפרש אחד, בסגנון אחד (סבב 4).
      final commentators = {
        for (final title in distinct)
          title.startsWith('נתיבות המשפט,') ? 'נתיבות המשפט' : title,
      };
      expect(variants, hasLength(commentators.length), reason: base);
      // מפרש שחולק סגנון — רק עם המפרש שאינו נפגש איתו.
      for (final title in titles.where(_sharesStyleWith.containsKey)) {
        expect(
          titles.where(
            (other) =>
                other != title &&
                other != _sharesStyleWith[title] &&
                linkAnchorStyleIndexFor(other) ==
                    linkAnchorStyleIndexFor(title),
          ),
          isEmpty,
          reason: title,
        );
        expect(
          linkAnchorStyleIndexFor(title),
          linkAnchorStyleIndexFor(_sharesStyleWith[title]!),
          reason: title,
        );
      }
      // כתב עילי בלי סוגריים — רק למפרש אחד בדף.
      expect(
        titles.where((title) {
          final variant = _variantOf(title);
          return variant.delimiter == LinkAnchorDelimiter.none;
        }),
        hasLength(lessThanOrEqualTo(1)),
        reason: base,
      );
    }
  });

  test('ציונים באותו מקום ביורה דעה — כל מפרש בסימון משלו', () {
    for (final (lineId, offset, titles) in _sameSpotInYorehDeah) {
      final styles = {for (final title in titles) _variantOf(title)};
      expect(styles, hasLength(titles.length), reason: '$lineId:$offset');
    }
  });

  test('הגהות שונות על אותו דף — כל אחת בסימון משלה', () {
    for (final titles in _glossesOnSamePage) {
      final styles = {for (final title in titles) _variantOf(title)};
      expect(styles, hasLength(titles.length), reason: titles.first);
    }
  });

  test('משנה ברורה, קצות החושן ונתיבות המשפט מסומנים בתוך השולחן ערוך', () {
    // Y-PLONI (סבב 3): "שכח מזה" — הציונים שמשתמשים רואים היום נשארים.
    const oc = 'שולחן ערוך, אורח חיים';
    const cm = 'שולחן ערוך, חושן משפט';
    for (final (base, title) in [
      (oc, 'משנה ברורה'),
      (cm, 'קצות החושן על שולחן ערוך חושן משפט'),
      (cm, 'נתיבות המשפט, חידושים על שולחן ערוך חושן משפט'),
      (cm, 'נתיבות המשפט, ביאורים על שולחן ערוך חושן משפט'),
    ]) {
      expect(linkAnchorHiddenOnBase(base, title), isFalse, reason: title);
    }
    // פמ"ג מקושר על מגן אברהם וט"ז, ולא על השולחן ערוך עצמו.
    expect(
      linkAnchorHiddenOnBase(oc, 'פרי מגדים אשל אברהם על אורח חיים'),
      isTrue,
    );
    expect(linkAnchorHiddenOnBase(null, 'פרי מגדים אשל אברהם'), isFalse);

    final mb = _link('משנה ברורה', 3, 'א');
    final ma = _link('מגן אברהם', 3, 'א');
    final links = [mb, ma];
    final html = injectLinkAnchorMarkers(
      rawLine: 'המשכים לבית',
      anchorLinks: links,
      styleIndexByCommentator: anchorStyleIndexByCommentator(links),
      baseTitle: oc,
    );
    expect('link-anchor '.allMatches(html), hasLength(2));
    // שני ציוני "א" באותו מקום — מג"א בעגולים, משנה ברורה במסולסלים.
    expect(html, contains('>$_thin(א)$_thin</'));
    expect(html, contains('>$_thin{א}$_thin</'));
  });

  test('הציונים שחזרו — סגנון שאין למפרש אחר באותו ספר', () {
    const p = LinkAnchorTier.primary;
    const s = LinkAnchorTier.secondary;
    const braces = LinkAnchorDelimiter.braces;
    const brackets = LinkAnchorDelimiter.brackets;
    // השלישי: כתב מרובע (סבב 4).
    const expected = {
      'משנה ברורה': (p, braces, false),
      'קצות החושן על שולחן ערוך חושן משפט': (p, braces, true),
      'נתיבות המשפט, חידושים על שולחן ערוך חושן משפט': (s, brackets, false),
      'נתיבות המשפט, ביאורים על שולחן ערוך חושן משפט': (s, brackets, false),
    };
    for (final MapEntry(key: title, value: (tier, delimiter, square))
        in expected.entries) {
      final variant = _variantOf(title);
      expect(
        (variant.tier, variant.delimiter, variant.square),
        (tier, delimiter, square),
        reason: title,
      );
    }
  });

  test('ציון בסוגריים, ורווח שאינו נשבר בינו לבין המילה שאחריו', () {
    // סעיף ג באורח חיים א: ציונים צמודים יצרו "מילה חדשה" (היא).
    final links = [
      _link('טורי זהב על שולחן ערוך אורח חיים', 4, 'ה'),
      _link('באר היטב אורח חיים', 4, 'י'),
      _link('באר הגולה על שולחן ערוך אורח חיים', 4, 'א'),
    ];
    final html = injectLinkAnchorMarkers(
      rawLine: 'ואם לא',
      anchorLinks: links,
      styleIndexByCommentator: anchorStyleIndexByCommentator(links),
    );
    // העוגן אחרי רווח: אחרי כל ציון, גם העילי, רווח שאינו נשבר — קטן מרווח
    // בין מילים ואינו נמתח (#4394, הערה א של Bshlomecha).
    expect(html, contains('>(ה)$kLinkAnchorTrailingGap</span>'));
    expect(html, contains('>(י)$kLinkAnchorTrailingGap</span>'));
    expect(html, contains('>א$kLinkAnchorTrailingGap</span>'));
    // בחלוניות הציון מוצג בסוגריים שלו, בלי הרווחים.
    expect(anchorMarkerText(links[0]), '(ה)');
    expect(anchorMarkerText(links[2]), 'א');
  });

  test('גופן הציון קבוע — מקורות או פרנק, לא כתב רש"י ולא גופן הקריאה', () {
    const reading = TextStyle(
      fontSize: 20,
      fontFamily: 'FrankRuhlCLM',
      fontWeight: FontWeight.bold,
      fontStyle: FontStyle.italic,
    );
    for (final variant in kLinkAnchorVariants) {
      final style = applyLinkAnchorVariant(
        variant,
        reading.copyWith(fontFamily: 'TaameyDavidCLM'),
      );
      expect(
        style.fontFamily,
        variant.square ? kLinkAnchorSquareFont : kLinkAnchorMarkerFont,
      );
      expect(style.fontFamily, isNot('NotoRashiHebrew'));
      expect(
        style.fontWeight,
        variant.bold ? FontWeight.bold : FontWeight.normal,
      );
      expect(style.fontStyle, FontStyle.normal);
      expect(linkAnchorVariantCss(variant)['font-family'], style.fontFamily);
    }
  });

  test('ראשי גדול משני, שני גדול משלישי; רק השלישי מורם; גוון בהיר', () {
    final primary = LinkAnchorTier.primary;
    final secondary = LinkAnchorTier.secondary;
    final tertiary = LinkAnchorTier.tertiary;
    expect(primary.scale, greaterThan(secondary.scale));
    expect(secondary.scale, greaterThan(tertiary.scale));
    expect(
      [primary.raised, secondary.raised, tertiary.raised],
      [
        false,
        false,
        true,
      ],
    );
    for (final tier in LinkAnchorTier.values) {
      expect(tier.opacity, lessThan(1), reason: '$tier: גוון בהיר יותר');
    }
  });
}
