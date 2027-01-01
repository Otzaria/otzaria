import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentator_name_matching.dart';

void main() {
  group(
    'findMatchingCommentator with a stray link from another book (#7255)',
    () {
      const shabbatCommentators = [
        'גליון הש"ס על שבת',
        'רש"י על בבא קמא',
        'רש"י על שבת',
        'תוספות על בבא בתרא',
        'תוספות על שבת',
      ];

      test('a category base name picks the commentary on the open book', () {
        expect(
          findMatchingCommentator(
            'רש"י',
            shabbatCommentators,
            commentedBookTitle: 'שבת',
          ),
          'רש"י על שבת',
        );
        expect(
          findMatchingCommentator(
            'תוספות',
            shabbatCommentators,
            commentedBookTitle: 'שבת',
          ),
          'תוספות על שבת',
        );
      });

      test('the choice does not depend on the order of the list', () {
        expect(
          findMatchingCommentator(
            'רש"י',
            shabbatCommentators.reversed.toList(),
            commentedBookTitle: 'שבת',
          ),
          'רש"י על שבת',
        );
      });

      test('the entire title after על must match the open book', () {
        const expected = 'ביאור על שבת';
        const candidates = [
          'ביאור על משנה שבת',
          'ביאור על פירוש על שבת',
          expected,
        ];

        for (final available in [candidates, candidates.reversed.toList()]) {
          expect(
            findMatchingCommentator(
              'ביאור',
              available,
              commentedBookTitle: 'שבת',
            ),
            expected,
          );
        }
      });

      test('commentary titles without על can match the open book', () {
        expect(
          findMatchingCommentator('ביאור', const [
            'ביאור על משנה שבת',
            'ביאור שבת',
          ], commentedBookTitle: 'שבת'),
          'ביאור שבת',
        );
      });

      test(
        'without a commentary on the open book the first base match stays',
        () {
          expect(
            findMatchingCommentator('רש"י', const [
              'רש"י על בבא קמא',
            ], commentedBookTitle: 'שבת'),
            'רש"י על בבא קמא',
          );
        },
      );
    },
  );

  group('findMatchingCommentator without a commented book', () {
    test('a missing name matches nothing', () {
      expect(findMatchingCommentator(null, const ['רש"י על בראשית']), isNull);
    });

    test('an exact match wins over a longer name', () {
      expect(
        findMatchingCommentator('רש"י', const ['רש"י על בראשית', 'רש"י']),
        'רש"י',
      );
    });

    test('a prefix match wins over a containing name', () {
      expect(
        findMatchingCommentator('אבן עזרא', const [
          'פירוש אבן עזרא',
          'אבן עזרא על בראשית',
        ]),
        'אבן עזרא על בראשית',
      );
    });

    test('a containing name is matched', () {
      expect(
        findMatchingCommentator('אבן עזרא', const ['פירוש אבן עזרא']),
        'פירוש אבן עזרא',
      );
    });

    test('a name that contains an available one is matched last', () {
      expect(
        findMatchingCommentator('רמב"ן על בראשית', const ['רמב"ן']),
        'רמב"ן',
      );
    });

    test('a name with no match returns null', () {
      expect(findMatchingCommentator('ספורנו', const ['רש"י']), isNull);
    });
  });

  group('גרשיים (״) ומירכאות (") בשם המפרש נחשבים זהים (#7962)', () {
    const bavaKamma = [
      'רש"י על בבא קמא',
      'רשב"א על בבא קמא',
      'רמב"ן על בבא קמא',
      'שיטה מקובצת על בבא קמא',
      'קרן אורה על בבא קמא',
    ];

    test('שם בסיס שנשמר בגרשיים מוצא את המפרש שכתוב במירכאות', () {
      expect(
        findMatchingCommentator(
          'רשב״א',
          bavaKamma,
          commentedBookTitle: 'בבא קמא',
        ),
        'רשב"א על בבא קמא',
      );
      expect(
        findMatchingCommentator(
          'רמב״ן',
          bavaKamma,
          commentedBookTitle: 'בבא קמא',
        ),
        'רמב"ן על בבא קמא',
      );
    });

    test('גם בכיוון ההפוך: מירכאות בשם השמור, גרשיים בספר', () {
      expect(
        findMatchingCommentator(
          'רשב"א',
          const ['רשב״א על בבא מציעא', 'רש״י על בבא מציעא'],
          commentedBookTitle: 'בבא מציעא',
        ),
        'רשב״א על בבא מציעא',
      );
    });

    test("גרש (׳) וגרש פשוט (') זהים", () {
      expect(
        findMatchingCommentator('ר׳ חננאל', const ["ר' חננאל על פסחים"]),
        "ר' חננאל על פסחים",
      );
    });

    test('בלי גרשיים כלל אין התאמה: ר"ן אינו "קרן אורה"', () {
      expect(
        findMatchingCommentator(
          'ר״ן',
          bavaKamma,
          commentedBookTitle: 'בבא קמא',
        ),
        isNull,
      );
    });
  });

  group('commentaryGroupDisplayTitles', () {
    const book = 'משנה תורה, הלכות שבת';
    Map<String, String> titlesOf(List<String> titles, [String of = book]) =>
        commentaryGroupDisplayTitles(titles, commentedBookTitle: of);

    test('הסיומת של הספר הנלמד מוסרת', () {
      expect(titlesOf(['מגיד משנה על $book', 'אור הישר']), {
        'מגיד משנה על $book': 'מגיד משנה',
        'אור הישר': 'אור הישר',
      });
    });

    test('שם שמפנה לספר אחר נשאר מלא', () {
      const other = 'מגיד משנה על משנה תורה, הלכות שביתת יום טוב';
      const short = 'מעשה רקח על הלכות עירובין';
      expect(titlesOf([other, short]), {other: other, short: short});
    });

    test('כתיב מלא וחסר, פסיק והחלק שאחריו, וכינויי הספר', () {
      const of = 'שולחן ערוך, אורח חיים';
      expect(
        commentaryGroupDisplayTitles(
          [
            'אליה רבה על שלחן ערוך אורח חיים',
            'באר היטב על שו"ע או"ח',
            'חק יעקב על ארח חיים',
            'אוצר ההלכה על שולחן ערוך אורח חיים חלק א',
            'טורי זהב על שולחן ערוך יורה דעה',
          ],
          commentedBookTitle: of,
          commentedBookAliases: ['שוע אוח'],
        ).values,
        [
          'אליה רבה',
          'באר היטב',
          'חק יעקב',
          'אוצר ההלכה חלק א',
          'טורי זהב על שולחן ערוך יורה דעה',
        ],
      );
    });

    test('כשההסרה יוצרת שם כפול, השם נשאר מלא', () {
      expect(titlesOf(['אור שמח על $book', 'אור שמח']), {
        'אור שמח על $book': 'אור שמח על $book',
        'אור שמח': 'אור שמח',
      });
    });

    test('חזרה לשם מלא אינה יוצרת התנגשות בכותרת של קבוצה נוספת', () {
      final titles = ['אור שמח', 'אור שמח על שבת', 'אור שמח על שבת על שבת'];
      expect(titlesOf(titles, 'שבת'), {
        for (final title in titles) title: title,
      });
      expect(titlesOf(titles.skip(1).toList(), 'שבת').values, titles.take(2));
    });

    test('ספר שאחרי "על" מזוהה גם לפי המסכת או הנושא שלו', () {
      String shortened(String title, String of) =>
          titlesOf([title], of)[title]!;

      expect(
        shortened('שלטי הגיבורים על גיטין', 'רי"ף גיטין'),
        'שלטי הגיבורים',
      );
      expect(
        shortened('שלטי הגיבורים על מנחות', 'הלכות קטנות לרי"ף (מנחות)'),
        'שלטי הגיבורים',
      );
      expect(shortened('בועז על משנה ערכין', 'יכין ערכין'), 'בועז');
      expect(shortened('חפץ חיים על הרמב"ם', book), 'חפץ חיים');
      expect(
        shortened('ילקוט שמעוני על התורה', 'בראשית'),
        'ילקוט שמעוני',
      );
      expect(
        shortened('ילקוט שמעוני על התורה', 'ישעיהו'),
        'ילקוט שמעוני על התורה',
      );
    });

    test('בירושלמי שם המסכת מוסר רק ממפרש שאומר שהוא על הירושלמי', () {
      expect(
        titlesOf(['נועם ירושלמי על פסחים'], 'תלמוד ירושלמי פסחים').values,
        ['נועם ירושלמי'],
      );
      expect(
        titlesOf(
          ['תוספות על עבודה זרה'],
          'תלמוד ירושלמי עבודה זרה',
        ).values,
        ['תוספות על עבודה זרה'],
      );
    });

    test('גם בזיהוי לפי המסכת, שם כפול נשאר מלא', () {
      const titles = ['שלטי הגיבורים על גיטין', 'שלטי הגיבורים'];
      expect(titlesOf(titles, 'רי"ף גיטין'), {
        for (final title in titles) title: title,
      });
    });

    test('שם שכולו הסיומת, או ספר בלי שם, אינם משתנים', () {
      expect(titlesOf([' על $book']), {' על $book': ' על $book'});
      expect(titlesOf(['רש"י על בראשית'], ''), {
        'רש"י על בראשית': 'רש"י על בראשית',
      });
    });
  });
}
