import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';

import '../book_aliases/support/alias_rules_fixture.dart';
import 'support/seeded_reference_library.dart';

/// כינויי ספרים שנגזרים מכללי `book_alias_rule` באיתור מקורות: שם קיבוצי של סט,
/// הכותרת בלי מילות קישור, וקדימות לכינוי מילולי (#5599). הכותרות, הכינויים
/// והכללים מנתוני הספרייה (seforim.db / SeforimAcronymizer).

const _rambamSukka = (
  id: 521,
  title: 'רמב"ם על משנה סוכה',
  acronyms: ['רמבם משנה סוכה'],
);

const _rambamBerakhot = (
  id: 556,
  title: 'רמב"ם על משנה ברכות',
  acronyms: [
    'פירוש הרמבם למשנה ברכות',
    'רמבם ברכות',
    'רמבם משנה ברכות',
    'רמבם ע"מ ברכות',
    'רמבם על משנה',
    'פרוש המשניות להרמבם ברכות',
  ],
);

const _rambamTaanit = (
  id: 522,
  title: 'רמב"ם על משנה תענית',
  acronyms: [
    'משנה תורה תענית',
    'משנתורה תענית',
    'רמב"ם תענית',
    'רמבם משנה תורה תענית',
  ],
);

const _kesefMishnehTaaniyot = (
  id: 3134,
  title: 'כסף משנה על משנה תורה, הלכות תעניות',
  acronyms: ['כסף משנה תעניות'],
);

const _rashbaBavaKamma = (
  id: 5739,
  title: 'רשב"א על בבא קמא',
  acronyms: ['רשבא בבא קמא', 'רשב"א', 'רשבא על בק'],
);

const _rashbaBavaBatra = (
  id: 5738,
  title: 'רשב"א על בבא בתרא',
  acronyms: ['רשב"א', 'רשבא על בב', 'רשבא ב"ב'],
);

const _mishnehTorahShevuot = (
  id: 329,
  title: 'משנה תורה, הלכות שבועות',
  acronyms: ['משנה תורה שבועות', 'רמב"ם הלכות שבועות', 'רמב"ם שבועות'],
);

void main() {
  setUp(() => seededAliasRules = fixtureAliasRules());
  tearDown(resetSeededLibrary);

  Future<List<String>> titlesFor(String query, List<SeedBook> books) async {
    seedLibrary(books);
    return [for (final r in await buildFindRefRepo().findRefs(query)) r.title];
  }

  ReferenceBookHit? hitFor(String query, int bookId) => ReferenceBooksCache
      .instance
      .search(query)
      .where((h) => h.bookId == bookId)
      .firstOrNull;

  group('שם קיבוצי של סט', () {
    for (final query in [
      'פיה"מ סוכה',
      'פירוש המשניות סוכה',
      'פרוש המשניות לרמב"ם סוכה',
    ]) {
      test('"$query" — "רמב"ם על משנה סוכה", שאין לו כינוי כזה', () async {
        final titles = await titlesFor(query, const [
          _rambamBerakhot,
          _rambamSukka,
        ]);

        expect(hitFor(query, _rambamSukka.id)?.namesBookExactly, isTrue);
        expect(titles.first, _rambamSukka.title);
      });
    }

    test('"פירוש המשניות" לבדו מחזיר את כל ספרי הסט', () {
      seedLibrary(const [_rambamBerakhot, _rambamSukka]);

      for (final book in [_rambamBerakhot, _rambamSukka]) {
        final hit = hitFor('פירוש המשניות', book.id);
        expect(hit?.matchRank, 4, reason: book.title);
        expect(hit!.acronymTailIsTitleWords, isTrue, reason: book.title);
      }
    });
  });

  test('הכותרת בלי מילות קישור היא כינוי', () async {
    final titles = await titlesFor('רמב"ם משנה תענית', const [
      _kesefMishnehTaaniyot,
      _rambamBerakhot,
      _rambamTaanit,
    ]);

    expect(
      hitFor('רמב"ם משנה תענית', _rambamTaanit.id)?.namesBookExactly,
      true,
    );
    expect(titles.first, _rambamTaanit.title);
  });

  group('מקרי השרשור (#5599)', () {
    test('"רשב"א בק" — רשב"א על בבא קמא', () async {
      final titles = await titlesFor('רשב"א בק', const [
        _rashbaBavaBatra,
        _rashbaBavaKamma,
      ]);
      expect(titles.first, _rashbaBavaKamma.title);
    });

    test('"רשב"א בב" — רשב"א על בבא בתרא', () async {
      final titles = await titlesFor('רשב"א בב', const [
        _rashbaBavaKamma,
        _rashbaBavaBatra,
      ]);
      expect(titles.first, _rashbaBavaBatra.title);
    });
  });

  test('כותרת מדויקת בלי "על" קודמת לכתיב חלופי של ספר אחר (#5710)', () async {
    const kilayim = (
      id: 557,
      title: 'רמב"ם על משנה כלאים',
      acronyms: ['רמב"ם משנה כלאים'],
    );
    const kelim = (
      id: 558,
      title: 'רמב"ם על משנה כלים',
      acronyms: ['ספר רמבם כלים', 'כלים לרמבם'],
    );
    final titles = await titlesFor('רמבם משנה כלים', const [kilayim, kelim]);

    expect(titles.first, kelim.title);
  });

  group('מילה אחרונה קטועה בהקלדה (#5721)', () {
    const nimukeiBavaKamma = (
      id: 2379,
      title: 'נימוקי יוסף על בבא קמא',
      acronyms: ['נימוקי יוסף בבא קמא', 'נימוקי יוסף על בק'],
    );
    const nimukeiBavaBatra = (
      id: 2382,
      title: 'נימוקי יוסף על בבא בתרא',
      acronyms: ['נימוקי יוסף בבא בתרא', 'נימוקי יוסף על בב'],
    );
    for (final query in [
      'נימוקי יוסף בבא ק',
      'נימוקי יוסף בבא קמ',
      'נימוקי יוסף על בבא ק',
    ]) {
      test('"$query" — נימוקי יוסף על בבא קמא', () async {
        final titles = await titlesFor(query, const [
          nimukeiBavaBatra,
          nimukeiBavaKamma,
        ]);
        expect(titles, [nimukeiBavaKamma.title]);
      });
    }

    test('נימוקי יוסף בב מציע את בבא קמא אחרי הכינוי המדויק', () async {
      final titles = await titlesFor('נימוקי יוסף בב', const [
        nimukeiBavaKamma,
        nimukeiBavaBatra,
      ]);

      expect(titles, [nimukeiBavaBatra.title, nimukeiBavaKamma.title]);
    });

    test('מיקום אחרי הכינוי המדויק נשאר הפניה לספר שבו נמצא', () async {
      seedLibrary(const [nimukeiBavaKamma, nimukeiBavaBatra]);
      final reference = '${nimukeiBavaBatra.title} דף ג';
      final results = await buildFindRefRepo(
        tocEntries: {
          nimukeiBavaBatra.id: [
            {'reference': reference, 'segment': 7, 'level': 1},
          ],
        },
      ).findRefs('נימוקי יוסף בב ג');

      expect(results.map((r) => r.reference), [reference]);
    });

    test('דף שאינו קיים אינו מחזיר ספר ששמו אינו מכיל את המילה', () async {
      final titles = await titlesFor('נימוקי יוסף בבא ש', const [
        nimukeiBavaBatra,
        nimukeiBavaKamma,
      ]);
      expect(titles, isEmpty);
    });
  });

  group('ראשי התיבות של מסכת (#6412)', () {
    const ramban = [
      (
        id: 3628,
        title: 'רמב"ן על בראשית',
        acronyms: ['פירוש רמבן לבראשית', 'רמבן-בראשית'],
      ),
      (
        id: 1963,
        title: 'חידושי רמב"ן על שבת',
        acronyms: ['חידושי רמבן שבת', 'רמב"ן שבת'],
      ),
      (id: 3626, title: 'רמב"ן על במדבר', acronyms: ['רמבן במדבר']),
      (
        id: 1982,
        title: 'חידושי רמב"ן על בבא מציעא',
        acronyms: [
          'חידושי רמב"ן בבא מציעא',
          'חידושי רמבן על במ',
          'רמב"ן בבא מציעא',
        ],
      ),
    ];
    const toc = {
      3628: [
        {'reference': 'רמב"ן על בראשית פרק מב', 'segment': 40, 'level': 1},
      ],
      1963: [
        {'reference': 'חידושי רמב"ן על שבת דף מב.', 'segment': 80, 'level': 1},
      ],
      1982: [
        {
          'reference': 'חידושי רמב"ן על בבא מציעא דף מב.',
          'segment': 90,
          'level': 1,
        },
      ],
    };

    Future<List<String>> referencesFor(String query) async {
      seedLibrary(ramban);
      return [
        for (final r in await buildFindRefRepo(tocEntries: toc).findRefs(query))
          r.reference,
      ];
    }

    for (final query in ['רמבן במ', 'רמבן ב"מ', 'חידושי רמבן על במ']) {
      test('"$query" — חידושי רמב"ן על בבא מציעא', () async {
        expect((await referencesFor(query)).first, 'חידושי רמב"ן על בבא מציעא');
      });
    }

    for (final (query, expected) in [
      ('רמבן במ מב', 'חידושי רמב"ן על בבא מציעא דף מב.'),
      ('רמבן בראשית מב', 'רמב"ן על בראשית פרק מב'),
      ('רמבן במדבר', 'רמב"ן על במדבר'),
      ('רמבן מב', 'רמב"ן על בראשית פרק מב'),
    ]) {
      test('"$query" — $expected', () async {
        expect((await referencesFor(query)).first, expected);
      });
    }

    test('"שיטה מקובצת במ" — הספר, לא "שיטה" ודף מב בספרי הסט', () async {
      seedLibrary(const [
        (
          id: 2823,
          title: 'שיטה מקובצת על ברכות',
          acronyms: ['שיטה מקובצת ברכות'],
        ),
        (
          id: 2822,
          title: 'שיטה מקובצת על בבא מציעא',
          acronyms: ['שיטה מקובצת בבא מציעא', 'שיטה מקובצת על במ'],
        ),
      ]);
      final results = await buildFindRefRepo(
        tocEntries: {
          2823: [
            {
              'reference': 'שיטה מקובצת על ברכות דף מב.',
              'segment': 50,
              'level': 1,
            },
          ],
        },
      ).findRefs('שיטה מקובצת במ');

      expect(results.first.reference, 'שיטה מקובצת על בבא מציעא');
    });
  });

  group('"ברכי יוסף או"ח" — ברכי יוסף על אורח חיים', () {
    const books = [
      (id: 8459, title: 'ברכי יוסף על אורח חיים', acronyms: <String>[]),
      (id: 8460, title: 'ברכי יוסף על יורה דעה', acronyms: <String>[]),
    ];

    test('שם הספר לבד', () async {
      expect(
        (await titlesFor('ברכי יוסף או"ח', books)).first,
        books.first.title,
      );
    });

    test('עם סימן', () async {
      seedLibrary(books);
      final results = await buildFindRefRepo(
        tocEntries: {
          8459: [
            {
              'reference': 'ברכי יוסף על אורח חיים א',
              'segment': 10,
              'level': 1,
            },
          ],
        },
      ).findRefs('ברכי יוסף או"ח א');
      expect(results.first.reference, 'ברכי יוסף על אורח חיים א');
    });
  });

  test('קיצור של שם כרך אינו מוסיף סימן לציטוט', () async {
    const title = 'ברכי יוסף על יורה דעה';
    const id = 8460;
    seedLibrary(const [(id: id, title: title, acronyms: <String>[])]);
    final seen = <List<String>?>[];
    await buildFindRefRepo(tocQueryTokensSeen: seen)
        .findRefs('ברכי יוסף יו"ד א');

    expect(seen, [
      ['א'],
    ]);
  });

  test('כינוי מפורש עדיין יכול להצביע על חלק פנימי בספר', () async {
    seedLibrary(const [
      (id: 380, title: 'טור', acronyms: ['טור חושן משפט']),
    ]);
    final seen = <List<String>?>[];
    await buildFindRefRepo(tocQueryTokensSeen: seen)
        .findRefs('טור חושן משפט א');

    expect(seen.first, ['חושן', 'משפט', 'א']);
  });

  test('חיפוש לפי חלק של הטור שומר את שם החלק בציון (#7495)', () async {
    seedLibrary(const [
      (id: 380, title: 'טור', acronyms: ['טור יורה דעה']),
    ]);
    final seen = <List<String>?>[];
    await buildFindRefRepo(tocQueryTokensSeen: seen).findRefs('יורה דעה שט ג');

    expect(seen.single, ['דעה', 'שט', 'ג']);
  });

  group('פירוש המשניות לרמב"ם (#6460)', () {
    const books = [
      (
        id: 309,
        title: 'משנה תורה, הלכות עירובין',
        acronyms: [
          'יד החזקה הלכות עירובין',
          'רמב"ם הלכות עירובין',
          'רמב"ם עירובין',
        ],
      ),
      (
        id: 6025,
        title: 'דבש תמר - ב (פירוש המשניות להרמב״ם)',
        acronyms: <String>[],
      ),
      (
        id: 518,
        title: 'רמב"ם על משנה עירובין',
        acronyms: [
          'פרוש המשניות להרמבם עירובין',
          'רמב"ם משנה עירובין',
          'רמב"ם עירוב-עירובין',
        ],
      ),
    ];
    for (final query in [
      'פירוש המשניות עירובין',
      'פירוש המשניות לרמב"ם עירובין',
      'פירוש המשניות לרמב"ם על עירובין',
      'פיהמ"ש עירובין',
    ]) {
      test('"$query" — רמב"ם על משנה עירובין', () async {
        expect((await titlesFor(query, books)).first, 'רמב"ם על משנה עירובין');
      });
    }

    test('"רמב"ם עירובין" — משנה תורה, הלכות עירובין', () async {
      expect(
        (await titlesFor('רמב"ם עירובין', books)).first,
        'משנה תורה, הלכות עירובין',
      );
    });
  });

  test('כינוי מילולי של ספר קודם לכותרת בלי מילת קישור של ספר אחר', () async {
    final titles = await titlesFor('רמב"ם שבועות', const [
      (id: 540, title: 'רמב"ם על שבועות', acronyms: <String>[]),
      _mishnehTorahShevuot,
    ]);

    expect(titles.first, _mishnehTorahShevuot.title);
  });

  group('צירופים בתוך הכותרת', () {
    test('"כס"מ תעניות" — כסף משנה על משנה תורה, הלכות תעניות', () async {
      final titles = await titlesFor('כס"מ תעניות', const [
        _rambamTaanit,
        (
          id: 312,
          title: 'משנה תורה, הלכות תעניות',
          acronyms: ['רמב"ם הלכות תעניות', 'רמב"ם תעניות'],
        ),
        (
          id: 4047,
          title: 'לחם משנה על משנה תורה, הלכות תעניות',
          acronyms: ['לחם משנה תעניות'],
        ),
        _kesefMishnehTaaniyot,
      ]);
      expect(titles.first, _kesefMishnehTaaniyot.title);
    });

    test('"תוס\' רעק"א ברכות" — תוספות רבי עקיבא איגר על משנה ברכות', () async {
      final titles = await titlesFor('תוס\' רעק"א ברכות', const [
        (
          id: 2681,
          title: 'חידושי רבי עקיבא איגר על מסכת ברכות',
          acronyms: ['חידושי רבי עקיבא איגר ברכות', 'רעקא ברכות'],
        ),
        (
          id: 864,
          title: 'תוספות רבי עקיבא איגר על משנה ברכות',
          acronyms: ['תוספות רבי עקיבא איגר ברכות'],
        ),
      ]);
      expect(titles.first, 'תוספות רבי עקיבא איגר על משנה ברכות');
    });
  });

  test('טוקן שהצירוף הקצר מזהה בלעדיו את הספר נשאר מיקום', () async {
    // "כסף משנה שבת." מנורמל ל"כסף משנה שבת א" — כינוי שבלע את מספר הפרק.
    seedLibrary(const [
      (
        id: 4274,
        title: 'כסף משנה על משנה תורה, הלכות שבת',
        acronyms: ['כסף משנה שבת', 'כסף משנה שבת.'],
      ),
    ]);
    final seen = <List<String>?>[];
    final results = await buildFindRefRepo(
      tocQueryTokensSeen: seen,
      tocEntries: {
        4274: [
          {
            'reference': 'כסף משנה על משנה תורה, הלכות שבת פרק א',
            'segment': 3,
            'level': 1,
          },
        ],
      },
    ).findRefs('כסף משנה שבת א');

    expect(seen.single, ['א']);
    expect(results.first.reference, 'כסף משנה על משנה תורה, הלכות שבת פרק א');
  });

  for (final (query, title, alias, otherVolume) in [
    (
      'בלבבי משכן אבנה א',
      'בלבבי משכן אבנה - א',
      'בלבבי משכן אבנה',
      'בלבבי משכן אבנה - ב',
    ),
    (
      'באר משה דנשבסקי ב',
      'באר משה (דנשבסקי) ב',
      'באר משה דנשבסקי',
      'באר משה (דנשבסקי) א',
    ),
    (
      'רבינו יהונתן מלוניל עז',
      'רבינו יהונתן מלוניל על עבודה זרה',
      'רבינו יהונתן מלוניל',
      'רבינו יהונתן מלוניל על ברכות',
    ),
  ]) {
    test('המספר נשאר חלק מכותרת מדויקת או מכינוי נגזר: $query', () async {
      seedLibrary([
        (id: 1, title: title, acronyms: [alias]),
        (id: 2, title: otherVolume, acronyms: []),
      ]);
      final seen = <List<String>?>[];
      final results = await buildFindRefRepo(
        tocQueryTokensSeen: seen,
      ).findRefs(query);

      expect(results.map((result) => result.title), [title]);
      expect(seen, isEmpty);
    });
  }

  test('ספרייה ישנה שומרת את כינויי פירוש המשניות', () async {
    seededAliasRules = BookAliasRules.empty;
    const query = 'פיה"מ להרמב"ם סוכה';
    final titles = await titlesFor(query, const [
      _rambamBerakhot,
      _rambamSukka,
    ]);

    expect(hitFor(query, _rambamSukka.id)?.namesBookExactly, isTrue);
    expect(titles.first, _rambamSukka.title);
  });

  test('חיפוש קבוצתי שומר כינוי נגזר מלא אחרי תת-מחרוזת', () {
    const book = (
      id: 1,
      title: 'כסף משנה על בבא מציעא',
      acronyms: <String>[],
    );
    seedLibrary(const [book]);
    final cache = ReferenceBooksCache.instance;
    const query = 'כסמ במ';
    expect(cache.search(query).single.bookId, book.id);
    final batch = cache.searchBatch(['במ', query], limit: 20);
    expect(batch.hitsFor(query, limit: 20)!.single.bookId, book.id);
  });

  test('חיפוש קבוצתי במסד מצורף עם מזהה SQLite רחב', () {
    const id = 4294967297;
    final index = BookTitleIndex(
      books: const [
        BookCacheEntry(
          id: id,
          title: 'פירוש על קורבן תודה',
          filePath: '',
          fileType: 'txt',
          categoryId: 0,
          orderIndex: 0,
        ),
      ],
      normalizedTitles: const {id: 'פירוש על קורבן תודה'},
    );
    const query = 'פירוש קורבן תודה';
    final book = index
        .searchBatch(['פירוש', query], limit: 20)
        .hitsFor(query, limit: 20)!
        .single;
    expect(book.bookId, id);
    expect(book.namesBookExactly, isTrue);
  });
}
