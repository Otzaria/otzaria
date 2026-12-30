import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

import 'support/alias_rules_fixture.dart';

/// החוזה של מודול כינויי הספרים — המקום היחיד לכללי הכינויים.
void main() {
  group('מילות קישור', () {
    test('"על" בין מילים מושמטת; בקצוות נשארת', () {
      expect(bookNameAcronymForm('רשבא על בק'), 'רשבא בק');
      expect(bookNameAcronymForm('על התורה'), 'על התורה');
      expect(bookNameAcronymForm('אוצרות יוסף על'), 'אוצרות יוסף על');
    });

    test('הצורה כוללת את כתיב וו/יי', () {
      expect(bookNameAcronymForm('מקוואות'), 'מקואות');
    });

    test('"מסכת" באמצע — גיבוי נפרד; בראש ובסוף נשארת', () {
      expect(bookNameTractateAcronymForm('תוס מסכת יומא'), 'תוס יומא');
      expect(bookNameTractateAcronymForm('מסכת סופרים'), 'מסכת סופרים');
      expect(bookNameTractateAcronymForm('רשבא בק'), 'רשבא בק');
      expect(isTractateWord('מסכת'), isTrue);
      expect(isTractateWord('מס'), isFalse);
    });
  });

  group('כינויים נגזרים מהכותרת', () {
    final rules = fixtureAliasRules();

    test('וקטורי הבדיקה המשותפים (data/alias_rules_cases.tsv)', () {
      final cases = aliasRuleCases();
      expect(cases.length, greaterThan(40));
      for (final (title, aliases) in cases) {
        expect(derivedBookAliases(title, rules), aliases, reason: title);
      }
    });

    test('הבדיקה הזולה לפני נרמול אינה מחמיצה כותרת שיש לה כינוי', () {
      for (final (title, aliases) in aliasRuleCases()) {
        if (aliases.isEmpty) continue;
        expect(mayHaveDerivedBookAliases(title, rules), isTrue, reason: title);
      }
      expect(
        mayHaveDerivedBookAliases('רַמְבַּ"ם עַל מִשְׁנָה סוכה', rules),
        isTrue,
      );
      expect(mayHaveDerivedBookAliases('רשב"א על בבא קמא', rules), isTrue);
      expect(mayHaveDerivedBookAliases('רשב"א על ברכות', rules), isFalse);
    });

    test('"X על <מסכת>" — ראשי התיבות של המסכת, ובלי "חידושי" (#6412)', () {
      expect(
        derivedBookAliases(
          normalizeForFindRefMatch('חידושי רמב"ן על בבא מציעא'),
          rules,
        ),
        ['חידושי רמבן במ', 'רמבן במ', 'חידושי רמבן על במ'],
      );
    });

    test('ספרייה בלי כללים — בלי כינויים נגזרים', () {
      const empty = BookAliasRules.empty;
      expect(empty.isEmpty, isTrue);
      expect(derivedBookAliases('רמבם על משנה סוכה', empty), isEmpty);
      expect(mayHaveDerivedBookAliases('רמב"ם על משנה סוכה', empty), isFalse);
      expect(BookAliasRules.fromSqlRows(const []).isEmpty, isTrue);
    });

    test('סוג לא מוכר ושורה פגומה נשמטים', () {
      final rules = BookAliasRules.fromSqlRows(const [
        {
          'id': 1,
          'kind': 'kind_from_the_future',
          'pattern': 'רשבא',
          'replacement': 'ר',
        },
        {'id': 2, 'kind': 'section', 'pattern': 'בבא קמא', 'replacement': null},
        {'id': 3, 'kind': 'section', 'pattern': 'בבא קמא', 'replacement': ''},
        {'id': 4, 'kind': 'phrase', 'pattern': 'רשבא', 'replacement': ''},
        {
          'id': 5,
          'kind': 'section',
          'pattern': 'בבא בתרא',
          'replacement': 'בב',
        },
      ]);
      expect(derivedBookAliases('רשבא על בבא קמא', rules), isEmpty);
      expect(derivedBookAliases('רשבא על בבא בתרא', rules), ['רשבא בב']);
    });

    test('הכללים לפי סדר המזהים, לא לפי סדר השורות', () {
      final rules = BookAliasRules.fromRows(const [
        (id: 2, kind: 'phrase', pattern: 'תוספות', replacement: 'תוס'),
        (id: 1, kind: 'phrase', pattern: 'תוספות', replacement: 'תוספ'),
      ]);
      expect(derivedBookAliases('תוספות על ברכות', rules), [
        'תוספ על ברכות',
        'תוס על ברכות',
      ]);
    });

    test('ההשמטה אחרי "על" רק כשנשארות מילים אחריה', () {
      final rules = BookAliasRules.fromRows(const [
        (id: 1, kind: 'after_al', pattern: 'משנה תורה', replacement: ''),
      ]);
      expect(derivedBookAliases('אור שמח על משנה תורה', rules), isEmpty);
      expect(derivedBookAliases('משנה תורה הלכות דעות', rules), isEmpty);
      expect(derivedBookAliases('אור שמח על משנה תורה דעות', rules), [
        'אור שמח על דעות',
      ]);
    });

    test('לכל מקור לכל היותר ${BookAliasRules.maxPhraseVariants} צירופים', () {
      const title = 'חידושי רבי עקיבא איגר על משנה תורה הלכות ברכות';
      expect(
        derivedBookAliases(title, rules),
        hasLength(BookAliasRules.maxPhraseVariants),
      );
    });
  });

  group('כלל category — ספרי יסוד בקטגוריית שורש', () {
    final rules = fixtureAliasRules();
    const empty = AcronymCacheData(
      acronymsByBookId: {},
      bookIdsByBigram: {},
      rowCount: 0,
    );

    Map<int, List<String>> categoryOf(
      List<({int id, String title, String? baseCategory})> books, {
      Map<int, List<String>> literal = const {},
    }) => withCategoryAliases(
      AcronymCacheData(
        acronymsByBookId: literal,
        bookIdsByBigram: buildBookAliasBigrams(literal),
        rowCount: 0,
      ),
      books,
      rules,
    ).acronymsByBookId;

    test('וקטורי הבדיקה המשותפים (data/category_rules_cases.tsv)', () {
      final cases = categoryRuleCases();
      expect(cases.length, greaterThan(5));
      for (final (root, title, aliases) in cases) {
        final category = categoryOf([
          (id: 1, title: title, baseCategory: root),
        ]);
        // הכינויים מתחלקים בין הנגזרים מהכותרת לכינויי הספר, ולכן הסדר שונה
        // מהמימוש המפנה: משווים בלי סדר, אבל גם בלי כפילויות.
        final all = [...derivedBookAliases(title, rules), ...?category[1]];
        expect(all, unorderedEquals(aliases), reason: title);
      }
    });

    test('רק לספר היסוד עצמו, לא לכל ספר באותה כותרת', () {
      final category = categoryOf([
        (id: 1, title: 'נדה', baseCategory: 'תלמוד בבלי'),
        (id: 2, title: 'נדה', baseCategory: null),
        (id: 3, title: 'משנה פאה', baseCategory: null),
      ]);
      expect(category[1], ['בבלי נדה', 'תלמוד בבלי נדה', 'תלמוד נדה']);
      expect(category.keys, [1]);
      // ספר אישי או מסד מצורף באותה כותרת: הגזירה לפי כותרת בלבד.
      expect(derivedBookAliases('נדה', rules), isEmpty);
    });

    test('הקטגוריה מנורמלת, וספר ששמו שם הקטגוריה אינו מקבל כינוי', () {
      final category = categoryOf([
        (id: 1, title: 'כתובות', baseCategory: 'תלמוד  בבלי'),
        (id: 2, title: 'משנה', baseCategory: 'משנה'),
      ]);
      expect(category[1], contains('תלמוד כתובות'));
      expect(category.containsKey(2), isFalse);
    });

    test('כינוי מילולי או כותרת של ספר אחר, ושני ספרים — נשמט', () {
      final category = categoryOf(
        [
          (id: 1, title: 'נדרים', baseCategory: 'תלמוד בבלי'),
          (id: 2, title: 'ביאור גמרא נוחה', baseCategory: null),
          (id: 3, title: 'משנה ברכות', baseCategory: 'משנה'),
          (id: 4, title: 'ברכות', baseCategory: 'משנה'),
        ],
        literal: {
          2: ['תלמוד נדרים'],
        },
      );
      expect(category[1], ['בבלי נדרים', 'תלמוד בבלי נדרים']);
      expect(category[2], ['תלמוד נדרים']);
      expect(category.containsKey(3), isFalse);
      expect(category.containsKey(4), isFalse);
    });

    test('אחרי הכינויים המילוליים, בלי כפילות, ונכנסים למסננת', () {
      final data = withCategoryAliases(
        AcronymCacheData(
          acronymsByBookId: {
            1: ['משניות ברכות', 'ברכות משניות'],
          },
          bookIdsByBigram: const {},
          rowCount: 2,
        ),
        [(id: 1, title: 'משנה ברכות', baseCategory: 'משנה')],
        rules,
      );
      expect(data.acronymsByBookId[1], ['משניות ברכות', 'ברכות משניות']);
      final withNew = withCategoryAliases(
        empty,
        [(id: 7, title: 'משנה כתובות', baseCategory: 'משנה')],
        rules,
      );
      expect(withNew.acronymsByBookId[7], ['משניות כתובות']);
      expect(withNew.candidatesFor('משניות כתו')!.contains(7), isTrue);
      expect(withNew.rowCount, 0);
    });

    test('בלי כללי category — הנתונים כפי שהם', () {
      expect(rules.hasCategoryRules, isTrue);
      final noCategory = BookAliasRules.fromRows([
        (id: 1, kind: 'phrase', pattern: 'תוספות', replacement: 'תוס'),
        (id: 2, kind: 'category', pattern: 'משנה', replacement: ''),
      ]);
      expect(noCategory.hasCategoryRules, isFalse);
      expect(
        identical(
          withCategoryAliases(empty, [
            (id: 1, title: 'משנה ברכות', baseCategory: 'משנה'),
          ], noCategory),
          empty,
        ),
        isTrue,
      );
    });
  });

  group('derivedBookAliasesOfCatalog', () {
    final rules = fixtureAliasRules();

    test('כינוי נגזר ששווה לכינוי מילולי או לכותרת של ספר אחר — נשמט', () {
      final derived = derivedBookAliasesOfCatalog(
        {
          1: 'חידושי רמבן על בבא מציעא',
          2: 'מראית העין על בבא מציעא',
          3: 'ריטבא רה',
          4: 'ריטבא על ראש השנה',
        },
        (id) => id == 2 ? const ['רמבן במ'] : null,
        rules,
      );
      expect(derived[1], ['חידושי רמבן במ']);
      expect(derived[2], ['מראית העין במ']);
      expect(derived.containsKey(4), isFalse);
    });

    test('כינוי מילולי של הספר עצמו אינו התנגשות', () {
      final derived = derivedBookAliasesOfCatalog(
        {1: 'רשבא על בבא קמא'},
        (_) => const ['רשבא על בק'],
        rules,
      );
      expect(derived[1], ['רשבא בק']);
    });

    test('כינוי שנגזר לשני ספרים — דו-משמעי, ונשמט לשניהם', () {
      final derived = derivedBookAliasesOfCatalog(
        {
          1: 'חידושי רבי עקיבא איגר על משנה תורה הלכות ברכות',
          2: 'חידושי רבי עקיבא איגר על מסכת ברכות',
        },
        (_) => null,
        rules,
      );
      final forms = {for (final a in derived[1]!) bookNameAcronymForm(a)};
      expect(forms, isNot(contains('חידושי רעקא ברכות')));
      expect(
        (derived[2] ?? const []).map(bookNameAcronymForm),
        isNot(contains('חידושי רעקא ברכות')),
      );
      expect(forms, contains('חידושי רעקא רמבם ברכות'));
    });

    test('בלי כללים — מפה ריקה', () {
      expect(
        derivedBookAliasesOfCatalog(
          {1: 'רשבא על בבא קמא'},
          (_) => null,
          BookAliasRules.empty,
        ),
        isEmpty,
      );
    });
  });

  group('bookAliasesOf', () {
    final rules = fixtureAliasRules();

    test('בלי כינוי נגזר — הרשימה המילולית עצמה', () {
      final literal = ['רשבא בק'];
      expect(
        identical(bookAliasesOf(literal, 'רשבא על ברכות', rules), literal),
        true,
      );
      expect(bookAliasesOf(null, 'רשבא על ברכות', rules), isNull);
    });

    test('המילוליים קודם, והנגזר שכבר מילולי אינו נוסף שוב', () {
      final aliases = bookAliasesOf(
        const ['פיהמ סוכה', 'רמבם משנה סוכה'],
        'רמבם על משנה סוכה',
        rules,
      )!;
      expect(aliases.take(2), ['פיהמ סוכה', 'רמבם משנה סוכה']);
      expect(aliases.where((a) => a == 'פיהמ סוכה'), hasLength(1));
      expect(aliases, contains('פירוש המשניות סוכה'));
    });

    test('ספר בלי כינויים מילוליים (מסד מצורף בלי הטבלה, ספר אישי)', () {
      expect(
        bookAliasesOf(null, 'רמבם על משנה סוכה', rules),
        contains('פיהמ סוכה'),
      );
    });
  });

  group('קריאת הכינויים המילוליים', () {
    test('מנרמל, מדלג על ריקים וסופר שורות', () {
      final terms = collectBookAliasTerms(const [
        (1, 'רמב"ם'),
        (1, ''),
        (2, 'שו"ע או"ח'),
      ], normalizeForFindRefMatch);
      expect(terms.rowCount, 3);
      expect(terms.aliasesByBookId, {
        1: ['רמבם'],
        2: ['שוע אוח'],
      });
      expect(terms.quotedWordsByBookId[2], {'שוע', 'אוח'});
    });

    test('המסננת היא קבוצת-על של הספרים שכינוים מכיל את השאילתה', () {
      final data = buildAcronymCacheData(const [
        (1, 'רמב"ם'),
        (2, 'רשב"א על בק'),
      ], normalizeForFindRefMatch);
      expect(data.candidatesFor('רשב')!.contains(2), isTrue);
      expect(data.candidatesFor('רשב')!.contains(1), isFalse);
      expect(data.candidatesFor('זזז')!.length, 0);
    });
  });
}
