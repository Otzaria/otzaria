import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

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
    test('"רמב"ם על משנה X" — שמות הסט, גם עם ייחוס', () {
      final aliases = derivedBookAliases(
        normalizeForFindRefMatch('רמב"ם על משנה סוכה'),
      );
      expect(
        aliases,
        containsAll([
          'פירוש המשניות סוכה',
          'פרוש המשניות סוכה',
          'פיהמ סוכה',
          'פיהמש סוכה',
          'פירוש המשניות לרמבם סוכה',
          'פירוש המשניות להרמבם סוכה',
        ]),
      );
    });

    test('בדיקה זולה לפני נרמול — גם בכותרת מנוקדת', () {
      expect(mayHaveDerivedBookAliases('רַמְבַּ"ם עַל מִשְׁנָה סוכה'), isTrue);
      expect(mayHaveDerivedBookAliases('רמב"ם על משנה סוכה'), isTrue);
      expect(mayHaveDerivedBookAliases('רשב"א על בבא קמא'), isTrue);
      expect(mayHaveDerivedBookAliases('רשב"א על ברכות'), isFalse);
    });

    test('ספר שאינו בסט — בלי כינויים נגזרים', () {
      expect(derivedBookAliases('רשבא על ברכות'), isEmpty);
      expect(derivedBookAliases('רמבם על משנה'), isEmpty);
      expect(derivedBookAliases('בבא מציעא'), isEmpty);
      expect(derivedBookAliases('ברטנורא על משנה בבא קמא'), isEmpty);
      expect(derivedBookAliases('תלמוד ירושלמי בבא קמא'), isEmpty);
    });

    test('"משנה תורה, הלכות X" — "יד החזקה" ו"רמב"ם"', () {
      expect(
        derivedBookAliases(normalizeForFindRefMatch('משנה תורה, הלכות שבת')),
        ['יד החזקה הלכות שבת', 'רמבם הלכות שבת'],
      );
    });

    test('"X על <מסכת>" — ראשי התיבות של המסכת, ובלי "חידושי" (#6412)', () {
      expect(
        derivedBookAliases(
          normalizeForFindRefMatch('חידושי רמב"ן על בבא מציעא'),
        ),
        ['חידושי רמבן במ', 'רמבן במ'],
      );
      expect(derivedBookAliases('ריטבא על ראש השנה'), ['ריטבא רה']);
      expect(derivedBookAliases('חדושי הרן על עבודה זרה'), [
        'חדושי הרן עז',
        'הרן עז',
      ]);
      expect(derivedBookAliases('חידושי רבי עקיבא איגר על מסכת מועד קטן'), [
        'חידושי רבי עקיבא איגר מוק',
        'רבי עקיבא איגר מוק',
      ]);
    });

    test('"X על אורח חיים" — ראשי התיבות של חלק הטור/שו"ע', () {
      expect(derivedBookAliases('ברכי יוסף על אורח חיים'), ['ברכי יוסף אוח']);
      expect(derivedBookAliases('בית יעקב על חושן משפט'), ['בית יעקב חומ']);
      expect(derivedBookAliases('משנה ברורה על שולחן ערוך אורח חיים'), isEmpty);
    });
  });

  group('derivedBookAliasesOfCatalog', () {
    test('כינוי נגזר ששווה לכינוי מילולי או לכותרת של ספר אחר — נשמט', () {
      final derived = derivedBookAliasesOfCatalog({
        1: 'חידושי רמבן על בבא מציעא',
        2: 'מראית העין על בבא מציעא',
        3: 'ריטבא רה',
        4: 'ריטבא על ראש השנה',
      }, (id) => id == 2 ? const ['רמבן במ'] : null);
      expect(derived[1], ['חידושי רמבן במ']);
      expect(derived[2], ['מראית העין במ']);
      expect(derived.containsKey(4), isFalse);
    });

    test('כינוי מילולי של הספר עצמו אינו התנגשות', () {
      final derived = derivedBookAliasesOfCatalog({
        1: 'רשבא על בבא קמא',
      }, (_) => const ['רשבא על בק']);
      expect(derived[1], ['רשבא בק']);
    });
  });

  group('bookAliasesOf', () {
    test('בלי כינוי נגזר — הרשימה המילולית עצמה', () {
      final literal = ['רשבא בק'];
      expect(
        identical(bookAliasesOf(literal, 'רשבא על בבא קמא'), literal),
        true,
      );
      expect(bookAliasesOf(null, 'רשבא על ברכות'), isNull);
    });

    test('המילוליים קודם, והנגזר שכבר מילולי אינו נוסף שוב', () {
      final aliases = bookAliasesOf(const [
        'פיהמ סוכה',
        'רמבם משנה סוכה',
      ], 'רמבם על משנה סוכה')!;
      expect(aliases.take(2), ['פיהמ סוכה', 'רמבם משנה סוכה']);
      expect(aliases.where((a) => a == 'פיהמ סוכה'), hasLength(1));
      expect(aliases, contains('פירוש המשניות סוכה'));
    });

    test('ספר בלי כינויים מילוליים (מסד מצורף בלי הטבלה, ספר אישי)', () {
      expect(bookAliasesOf(null, 'רמבם על משנה סוכה'), contains('פיהמ סוכה'));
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
