import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';

void main() {
  group('prependSectionMarker', () {
    test('מקדים אות מודגשת בסוגריים מרובעים לפני התוכן', () {
      expect(
        prependSectionMarker('רַבִּי הוֹשַׁעְיָה רַבָּה פָּתַח', 'א'),
        '<b class="section-marker">[א]</b> רַבִּי הוֹשַׁעְיָה רַבָּה פָּתַח',
      );
    });

    test('תווית רב-אותית (יא, סעיף ג) נשמרת כלשונה', () {
      expect(
        prependSectionMarker('טקסט', 'סעיף ג'),
        '<b class="section-marker">[סעיף ג]</b> טקסט',
      );
    });

    test('שורה עם תגי HTML — הסמן נכנס לפני התג הראשון', () {
      expect(
        prependSectionMarker('<big>בְּ</big>רֵאשִׁית', 'ב'),
        '<b class="section-marker">[ב]</b> <big>בְּ</big>רֵאשִׁית',
      );
    });

    test('label null — השורה חוזרת כמות שהיא', () {
      expect(prependSectionMarker('טקסט', null), 'טקסט');
    });

    test('label ריק — השורה חוזרת כמות שהיא', () {
      expect(prependSectionMarker('טקסט', ''), 'טקסט');
    });

    test('שורה ריקה — נשארת ריקה גם עם label', () {
      expect(prependSectionMarker('', 'א'), '');
    });
  });

  group('lineOpensWithSeifLetter', () {
    test('אות זהה בראש השורה, גם אחרי תגיות', () {
      expect(lineOpensWithSeifLetter('(ג) <b>יתעלף.</b>', 'סעיף ג'), isTrue);
      expect(lineOpensWithSeifLetter(' <b>(יג)</b> טקסט', 'סעיף יג'), isTrue);
    });

    test('אות שונה, אות באמצע השורה או שורה בלי אות', () {
      expect(lineOpensWithSeifLetter('(ה) טקסט', 'סעיף ג'), isFalse);
      expect(lineOpensWithSeifLetter('טקסט (ג) טקסט', 'סעיף ג'), isFalse);
      expect(
        lineOpensWithSeifLetter('<b>ובו סעיף אחד:</b>', 'סעיף א'),
        isFalse,
      );
      expect(lineOpensWithSeifLetter(null, 'סעיף א'), isFalse);
    });

    test('תווית שאינה סעיף (אות מדרש) אינה מושמטת', () {
      expect(lineOpensWithSeifLetter('(א) טקסט', 'א'), isFalse);
    });
  });

  group('sectionHeadingsHtml', () {
    test('כל כותרת נכנסת כבלוק h3 עם מחלקת העיצוב, לפי הסדר', () {
      expect(
        sectionHeadingsHtml(const [
          (label: 'הלכות תפילין', kind: InlineSectionHeadingKind.section),
          (label: 'דיני הנחה', kind: InlineSectionHeadingKind.section),
        ]),
        '<h3 class="$kSectionHeadingClass">הלכות תפילין</h3>'
        '<h3 class="$kSectionHeadingClass">דיני הנחה</h3>',
      );
    });
  });

  group('cleanSectionHeadingLabel', () {
    test('מסיר קידומת בסוגריים (קיצור שולחן ערוך) ורווח/שורה חדשה', () {
      expect(
        cleanSectionHeadingLabel('[סימן א] דיני השכמת הבקר\n'),
        'דיני השכמת הבקר',
      );
    });

    test('מסיר BOM', () {
      expect(cleanSectionHeadingLabel('﻿סיפורים חדשים'), 'סיפורים חדשים');
    });
  });

  group('sectionHeadingLinesAbove', () {
    test('עולה מעל כותרת הסימן הצמודה (שולחן ערוך: סימן ח)', () {
      expect(sectionHeadingLinesAbove(['<h2>סימן ח</h2>', '(ד) טקסט']), 1);
    });

    test('עולה מעל רצף כותרות (בית יוסף: סימן + סעיף קטן)', () {
      expect(
        sectionHeadingLinesAbove(['<h4>סעיף קטן א</h4>', '<h3>סימן א</h3>']),
        2,
      );
    });

    test('לא עולה מעל כותרת הספר (h1) או מעל שורת טקסט', () {
      expect(sectionHeadingLinesAbove(['<h1>טור</h1>', null]), 0);
      expect(sectionHeadingLinesAbove(['טקסט', '<h2>סימן א</h2>']), 0);
      expect(sectionHeadingLinesAbove([null, null]), 0);
    });
  });

  group('isSectionHeadingVisible', () {
    test('כותרת מנוקדת בכתיב מלא בראש השורה — גלויה (מסילת ישרים)', () {
      expect(
        isSectionHeadingVisible('בביאור מדת הזהירות', [
          '<b>בְּבֵאוּר מִדַּת הַזְּהִירוּת</b> הִנֵּה עִנְיַן',
          '<h2>פרק ב</h2>',
          null,
        ]),
        isTrue,
      );
    });

    test('מספור "(א)" לפני הכותרת אינו מסתיר אותה', () {
      expect(
        isSectionHeadingVisible('הלכות ציצית', [
          '(א) <b>הלכות ציצית ועטיפתו. ובו יז סעיפים:</b>',
          '<h2>סימן ח</h2>',
          null,
        ]),
        isTrue,
      );
    });

    test('כותרת מקוצרת שתי שורות לפני — גלויה (טור)', () {
      expect(
        isSectionHeadingVisible('הלכות ברכות השחר ושאר ברכות', [
          'טקסט הסימן',
          '<h3>סימן מז</h3>',
          '<b>הלכות ברכות השחר </b> <i data-commentator="Bach"></i>',
        ]),
        isTrue,
      );
    });

    test('הכותרת לא כתובה בסביבה — חסרה (שולחן ערוך)', () {
      expect(
        isSectionHeadingVisible('הלכות הנהגת האדם בבוקר', [
          '(א) <b>דין השכמת הבוקר. ובו ט סעיפים:</b>',
          '<h2>סימן א</h2>',
          'יוסף קארו',
        ]),
        isFalse,
      );
    });

    test('אזכור באמצע השורה אינו נחשב כותרת גלויה', () {
      expect(
        isSectionHeadingVisible('הלכות תפילין', [
          '(א) כדי שלא יעבור על המצות, כמבואר לעיל הלכות תפילין',
          null,
          null,
        ]),
        isFalse,
      );
    });

    test('שורה ארוכה: ההתאמה בראשה נמצאת גם בלי לנרמל את כולה', () {
      final line =
          '(א) <b>הלכות ציצית</b> ${'טקסט ארוך <i>עם תגיות</i> ' * 500}';
      expect(isSectionHeadingVisible('הלכות ציצית', [line]), isTrue);
    });

    test('טקסט בתוך תגית שנחתכה אינו נחשב גלוי', () {
      final line =
          '<a t="הלכות ציצית שבת שבת שבת שבת שבת שבת שבת שבת">'
          '${'טקסט רגיל ' * 50}';
      expect(isSectionHeadingVisible('הלכות ציצית', [line]), isFalse);
    });
  });

  group('buildSectionHeadings', () {
    const section = InlineSectionHeadingKind.section;

    test('לא קורא שורות שמעל כותרת שכבר גלויה בשורתה', () {
      final read = <int>[];
      final headings = buildSectionHeadings(
        [(lineIndex: 10, label: 'הלכות ציצית', kind: section)],
        (i) {
          read.add(i);
          return i == 10 ? '<b>הלכות ציצית</b>' : 'טקסט';
        },
      );
      expect(headings, isEmpty);
      expect(read, [10]);
    });

    const yachinLines = ['<h2>פרק א</h2>', '<h3>אות א</h3>', 'תוכן הפירוש'];
    String? yachinLineAt(int i) =>
        i >= 0 && i < yachinLines.length ? yachinLines[i] : null;

    test('כותרת בת אינה עולה מעל שורת ההורה (תפארת ישראל, issue #5791)', () {
      final headings = buildSectionHeadings([
        (lineIndex: 0, label: 'פרק א', kind: section),
        (lineIndex: 2, label: 'משנה א', kind: section),
      ], yachinLineAt);
      // מוזרקת לפני שורה 1: פרק א ← משנה א ← אות א ← תוכן.
      expect(headings, {
        1: [(label: 'משנה א', kind: section)],
      });
    });

    test('בלי רשומה מעוגנת מעליה — עולה מעל רצף הכותרות', () {
      final headings = buildSectionHeadings([
        (lineIndex: 2, label: 'משנה א', kind: section),
      ], yachinLineAt);
      expect(headings, {
        0: [(label: 'משנה א', kind: section)],
      });
    });
  });

  group('parashaHeadingLabel', () {
    test('שם פרשה מקבל קידומת "פרשת", גם בכתיב חסר או מורחב', () {
      expect(parashaHeadingLabel('נח'), 'פרשת נח');
      expect(parashaHeadingLabel('בהעלותך'), 'פרשת בהעלותך');
      expect(parashaHeadingLabel('קדשים'), 'פרשת קדשים');
      expect(parashaHeadingLabel('שלח לך'), 'פרשת שלח לך');
    });

    test('תווית שכבר מתחילה ב"פרשת" נשארת כלשונה', () {
      expect(parashaHeadingLabel('פרשת נח'), 'פרשת נח');
    });

    test('תווית שאינה פרשה (רבנו בחיי: "הקדמה לספר") — null', () {
      expect(parashaHeadingLabel('הקדמה לספר'), isNull);
      expect(parashaHeadingLabel('ספר בראשית'), isNull);
      expect(parashaHeadingLabel('איוב'), isNull);
    });

    test('"פרשת בראשית" אינה נבלעת בדיבור המתחיל "בראשית" (רש"י)', () {
      final label = parashaHeadingLabel('בראשית')!;
      expect(
        isSectionHeadingVisible(label, ['<b>בראשית.</b> אמר רבי יצחק']),
        isFalse,
      );
    });
  });

  group('monthlyCycleHeadingLabel (issue #2720)', () {
    test('כותרת ספריא בעברית מקבלת "לחודש"', () {
      expect(monthlyCycleHeadingLabel('יום ד׳'), 'יום ד׳ לחודש');
      expect(monthlyCycleHeadingLabel("יום ד'"), 'יום ד׳ לחודש');
      expect(monthlyCycleHeadingLabel('יום י"א'), 'יום י״א לחודש');
      expect(monthlyCycleHeadingLabel('יום כ״ו לחודש'), 'יום כ״ו לחודש');
    });

    test('כותרת באנגלית או מספר בלבד מוצגת בעברית', () {
      expect(monthlyCycleHeadingLabel('Day 4'), 'יום ד׳ לחודש');
      expect(monthlyCycleHeadingLabel('Day 15'), 'יום ט״ו לחודש');
      expect(monthlyCycleHeadingLabel('30'), 'יום ל׳ לחודש');
      expect(monthlyCycleHeadingLabel('ל'), 'יום ל׳ לחודש');
    });

    test('כותרת שאינה יום בחודש נשארת כמות שהיא', () {
      expect(monthlyCycleHeadingLabel('Day 31'), 'Day 31');
      final largeLabel = 'Day ${'9' * 30}';
      expect(monthlyCycleHeadingLabel(largeLabel), largeLabel);
      expect(monthlyCycleHeadingLabel(' ספר ראשון '), 'ספר ראשון');
    });
  });

  group('injectsSectionHeadings', () {
    test('ספרים וימים מוזרקים רק בתהילים', () {
      expect(injectsSectionHeadings('Topic'), isTrue);
      expect(injectsSectionHeadings('Parasha'), isTrue);
      expect(injectsSectionHeadings(kMonthlyCycleStructureKey), isTrue);
      expect(kMonthlyCycleStructureKey, '30 Day Cycle');
      expect(injectsSectionHeadings('Simanim'), isFalse);
      expect(injectsSectionHeadings('Book'), isFalse);
      expect(injectsSectionHeadings('7 Day Cycle'), isFalse);
      expect(injectsSectionHeadings('Book', bookTitle: 'תהלים'), isTrue);
      expect(
        injectsSectionHeadings('7 Day Cycle', bookTitle: 'תהילים'),
        isTrue,
      );
    });
  });
}
