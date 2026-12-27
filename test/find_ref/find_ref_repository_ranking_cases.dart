part of 'find_ref_repository_test.dart';

void _rankingTests() {
  group('FindRef — קלט שולי', () {
    test('מחרוזת ריקה מחזירה רשימה ריקה ללא קריאה למאגר', () async {
      var searchCalled = false;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          searchCalled = true;
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      expect(await repo.findRefs(''), isEmpty);
      expect(
        searchCalled,
        isFalse,
        reason: 'Empty input must short-circuit before any cache lookup',
      );
    });

    test('רווחים בלבד מחזירים רשימה ריקה', () async {
      var searchCalled = false;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {int limit = 50}) {
          searchCalled = true;
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      expect(await repo.findRefs('   '), isEmpty);
      expect(await repo.findRefs('\t\n'), isEmpty);
      expect(searchCalled, isFalse);
    });

    test('קלט המתנרמל לריק (סימני פיסוק בלבד) מחזיר ריק', () async {
      var searchCalled = false;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {int limit = 50}) {
          searchCalled = true;
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      // "..." → "" אחרי נורמליזציה → אסור להגיע ל-search
      expect(await repo.findRefs('...'), isEmpty);
      expect(searchCalled, isFalse);
    });
  });

  // ─── שאילתת מילה בודדת ──────────────────────────────────────────────────────

  group('FindRef — מילה בודדת', () {
    test('מילה בודדת לעולם לא מפעילה חיפוש TOC', () async {
      var tocCalls = 0;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית') {
            return [_hit(bookId: 1, title: 'בראשית', orderIndex: 1.0)];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
          tocCalls++;
          return const <Map<String, dynamic>>[];
        },
      );

      final results = await repo.findRefs('בראשית');

      expect(
        tocCalls,
        equals(0),
        reason: 'מילה בודדת חייבת לעקוף את שלב ה-TOC',
      );
      expect(results, hasLength(1));
      expect(results.single.reference, equals('בראשית'));
      expect(results.single.segment, equals(0));
    });

    test('מילה בודדת מוגבלת ל-20 תוצאות', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'פירוש') {
            return List.generate(
              25,
              (i) => _hit(
                bookId: 100 + i,
                title: 'פירוש ספר $i',
                matchRank: 1,
                orderIndex: i.toDouble(),
              ),
            );
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      final results = await repo.findRefs('פירוש');
      expect(
        results,
        hasLength(20),
        reason: 'התוצאות חתוכות ל-20 גם כשיש יותר ספרים',
      );
    });

    test(
      'מילה בודדת מוצאת כותרות AltToc קצרות (פרשיות — issue #983)',
      () async {
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'נח') {
              return [_hit(bookId: 5, title: 'נחום', orderIndex: 34.0)];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
          getAllAltTocFlatEntries: () async => const [
            {
              'bookId': 1,
              'bookTitle': 'בראשית',
              'bookOrderIndex': 1.0,
              'reference': 'נח',
              'segment': 30,
              'level': 0,
              'dbLineId': 0,
            },
            {
              'bookId': 1,
              'bookTitle': 'בראשית',
              'bookOrderIndex': 1.0,
              'reference': 'נח עליה ב',
              'segment': 32,
              'level': 1,
              'dbLineId': 0,
            },
            {
              'bookId': 2,
              'bookTitle': 'ספר הזהר',
              'bookOrderIndex': 50.0,
              'reference': 'פרשת נח',
              'segment': 10,
              'level': 0,
              'dbLineId': 0,
            },
          ],
        );

        final results = await repo.findRefs('נח');

        expect(
          results.any((r) => r.isAltToc && r.reference == 'בראשית נח'),
          isTrue,
          reason: 'כותרת AltToc בת מילה אחת חייבת להימצא במילה בודדת',
        );
        expect(
          results.any((r) => r.isAltToc && r.reference == 'ספר הזהר פרשת נח'),
          isTrue,
          reason: 'כותרת בת שתי מילים ("פרשת נח") נכללת גם היא',
        );
        expect(
          results.any((r) => r.reference.contains('עליה')),
          isFalse,
          reason: 'צאצאים עמוקים (3 טוקנים ומעלה) לא נכללים במילה בודדת',
        );
        expect(
          results.any((r) => r.title == 'נחום'),
          isTrue,
          reason: 'התאמות שם-ספר רגילות נשמרות לצד ה-AltToc',
        );
      },
    );

    test('מילה בודדת באות אחת לא מפעילה את ה-fallback הגלובלי', () async {
      var flatCalls = 0;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) =>
            const <ReferenceBookHit>[],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllAltTocFlatEntries: () async {
          flatCalls++;
          return const [
            {
              'bookId': 1,
              'bookTitle': 'בראשית',
              'bookOrderIndex': 1.0,
              'reference': 'ב',
              'segment': 2,
              'level': 0,
              'dbLineId': 0,
            },
          ];
        },
      );

      final results = await repo.findRefs('ב');
      expect(flatCalls, equals(0), reason: 'אות בודדת לא סורקת את הקאש');
      expect(results, isEmpty);
    });
  });

  // ─── הגנת hasExactNextTokenMatch ────────────────────────────────────────────

  group('FindRef — hasExactNextTokenMatch', () {
    test(
      'כשטוקן הבא הוא ספר עצמאי מדויק — TOC לא נשלף עבור הספר החיצוני',
      () async {
        // "תורה" תחילית של "תורה תמימה" ו"אור" ספר עצמאי — אין לסנן את התוכן
        // של ספר שלא נקרא בשמו המדויק לפי "אור".
        var tocCalled = false;

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'תורה אור') {
              return const <ReferenceBookHit>[]; // אין ספר בשם זה במלואו
            }
            if (query == 'תורה') {
              return [
                _hit(
                  bookId: 1,
                  title: 'תורה תמימה',
                  matchRank: 1,
                  orderIndex: 1.0,
                ),
              ];
            }
            if (query == 'אור') {
              // טוקן הבא מתאים בדיוק לספר אחר → matchRank=0
              return [
                _hit(bookId: 2, title: 'אור', matchRank: 0, orderIndex: 2.0),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            if (queryTokens != null && queryTokens.isNotEmpty) {
              tocCalled = true;
            }
            return const <Map<String, dynamic>>[];
          },
        );

        await repo.findRefs('תורה אור');

        expect(
          tocCalled,
          isFalse,
          reason: 'כשהטוקן הבא הוא ספר מדויק, יש לדלג על חיפוש TOC מסונן',
        );
      },
    );

    test('כשהטוקן הבא הוא חלק מכותרת הספר עצמו — TOC כן נשלף', () async {
      // "ברכות" הוא ספר עצמאי (מסכת ברכות, rank=0) אבל גם המילה האחרונה בכותרת
      // "פסקי הרא"ש על ברכות". אסור שהגנת cross-book תחסום את הירידה לכותרת
      // הפנימית "פרק ג הלכה ה" — אחרת לא ניתן להגיע לקטע ספציפי בספר "X על Y".
      List<String>? tocTokens;

      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        getCategoryPath: (_) async => '',
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'פסקי הראש על') {
            return [
              _hit(
                bookId: 2141,
                title: 'פסקי הרא"ש על ברכות',
                normalizedTitle: 'פסקי הראש על ברכות',
                matchRank: 1,
              ),
            ];
          }
          if (query == 'ברכות') {
            return [_hit(bookId: 103, title: 'ברכות', matchRank: 0)];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
          tocTokens = queryTokens;
          return [
            {
              'reference': 'פסקי הרא"ש על ברכות פרק ג הלכה ה',
              'segment': 42,
              'level': 2,
            },
          ];
        },
      );

      final results = await repo.findRefs('פסקי הרא"ש על ברכות ג ה');

      expect(
        tocTokens,
        equals(const ['ג', 'ה']),
        reason: 'TOC נשלף עם טוקני המיקום הפנימי בלבד',
      );
      expect(
        results.map((r) => r.reference),
        contains('פסקי הרא"ש על ברכות פרק ג הלכה ה'),
      );
    });

    test(
      'כתיב מקוצר "ירמיה ג" — שם הספר נבלע וה-TOC מחפש רק את המיקום',
      () async {
        // "ירמיה" תופס את "ירמיהו" כ-prefix (rank 1), אבל אינו שווה לטוקן
        // הכותרת — בלי בליעת-prefix הוא נשאר בטוקני ה-TOC ומפיל את החיפוש.
        List<String>? tocTokens;

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          getCategoryPath: (_) async => '',
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'ירמיה') {
              return [
                _hit(
                  bookId: 13,
                  title: 'ירמיהו',
                  normalizedTitle: 'ירמיהו',
                  matchRank: 1,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            tocTokens = queryTokens;
            return [
              {'reference': 'ירמיהו פרק ג', 'segment': 7, 'level': 1},
            ];
          },
        );

        final results = await repo.findRefs('ירמיה ג');

        expect(
          tocTokens,
          equals(const ['ג']),
          reason: 'טוקן שם-הספר המקוצר נבלע ואינו מגיע לחיפוש ה-TOC',
        );
        expect(results.map((r) => r.reference), contains('ירמיהו פרק ג'));
      },
    );

    test(
      'hit משני שנתפס ב-phrase ארוך — בליעת ה-prefix לפי ה-n שלו עצמו',
      () async {
        // "אור החי" תופס את "פירוש אור החיים" כ-contains (n=2, משני), ואז
        // "אור" תופס ספר ראשי (n=1). בליעת "החי" חייבת את n=2 של ההיט המשני.
        final tocTokensByBook = <int, List<String>?>{};

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          getCategoryPath: (_) async => '',
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'אור החי') {
              return [
                _hit(
                  bookId: 51,
                  title: 'פירוש אור החיים',
                  normalizedTitle: 'פירוש אור החיים',
                  matchRank: 2,
                ),
              ];
            }
            if (query == 'אור') {
              return [
                _hit(
                  bookId: 50,
                  title: 'אור',
                  normalizedTitle: 'אור',
                  matchRank: 0,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            tocTokensByBook[bookId] = queryTokens;
            return const [];
          },
        );

        await repo.findRefs('אור החי ג');

        expect(
          tocTokensByBook[51],
          equals(const ['ג']),
          reason: '"החי" נבלע בכותרת "אור החיים" לפי ה-phrase המשני (n=2)',
        );
      },
    );

    test(
      'טוקן מיקום שאינו חלק מהתאמת שם-הספר לא נבלע כתחילית של מילת כותרת',
      () async {
        // "אברה" (4 אותיות) הוא תחילית של "אברהם" בכותרת, אבל אינו חלק
        // מה-phrase שתפס את הספר ("מגן") — חייב להישאר לחיפוש ה-TOC.
        List<String>? tocTokens;

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          getCategoryPath: (_) async => '',
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'מגן') {
              return [
                _hit(
                  bookId: 77,
                  title: 'מגן אברהם',
                  normalizedTitle: 'מגן אברהם',
                  matchRank: 1,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            tocTokens = queryTokens;
            return const [];
          },
        );

        await repo.findRefs('מגן אברה');

        expect(
          tocTokens,
          equals(const ['אברה']),
          reason: 'בליעת-prefix מוגבלת לטוקני התאמת שם-הספר בלבד',
        );
      },
    );

    test(
      'שאילתה מקוצרת "ראש ברכות ג ה" — ה\' הידיעה לא מפילה את חיפוש ה-TOC',
      () async {
        // "ראש" תופס את "פסקי הרא"ש על ברכות" כ-contains (rank 2), "ברכות" מזוהה
        // כחלק מהכותרת, ו"ראש" חייב להתנקות מהשאריות אף שבכותרת הוא "הראש" —
        // אחרת הוא נשאר בטוקני ה-TOC ומפיל את החיפוש ההיררכי.
        List<String>? tocTokens;
        int? leadingPhraseLimit;

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          getCategoryPath: (_) async => '',
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'ראש') {
              leadingPhraseLimit = limit;
              return [
                _hit(
                  bookId: 2141,
                  title: 'פסקי הרא"ש על ברכות',
                  normalizedTitle: 'פסקי הראש על ברכות',
                  matchRank: 2,
                ),
              ];
            }
            if (query == 'ברכות') {
              return [_hit(bookId: 103, title: 'ברכות', matchRank: 0)];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            tocTokens = queryTokens;
            return [
              {
                'reference': 'פסקי הרא"ש על ברכות פרק ג הלכה ה',
                'segment': 42,
                'level': 2,
              },
            ];
          },
        );

        final results = await repo.findRefs('ראש ברכות ג ה');

        expect(
          tocTokens,
          equals(const ['ג', 'ה']),
          reason: 'ה\' הידיעה הוסרה — נותרו רק טוקני המיקום הפנימי',
        );
        expect(
          results.map((r) => r.reference),
          contains('פסקי הרא"ש על ברכות פרק ג הלכה ה'),
        );
        expect(
          leadingPhraseLimit,
          greaterThan(50),
          reason:
              'בשאילתה רב-מילים אסור לחתוך את הספרים מוקדם (limit גבוה), '
              'אחרת ספר רלוונטי נזרק לפני הסינון לפי שאר הטוקנים',
        );
      },
    );

    test(
      'תקרת קריאות TOC — שאילתה רחבה בלי suppress לא מציפה את ה-DB',
      () async {
        // טוקן ראשון רחב ("ראש") מתאים 60 ספרים, והטוקן הבא ("ב") אינו ספר עצמאי
        // → אין suppress, וכל המועמדים זכאים ל-TOC. התקרה חייבת להגביל ל-50.
        var tocCalls = 0;
        final manyHits = List.generate(
          60,
          (i) => _hit(
            bookId: i + 1,
            title: 'ראש ספר ${i + 1}',
            normalizedTitle: 'ראש ספר ${i + 1}',
            matchRank: 1,
            orderIndex: (i + 1).toDouble(),
          ),
        );

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          getCategoryPath: (_) async => '',
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'ראש') return manyHits;
            return const <ReferenceBookHit>[]; // "ב" אינו ספר → אין suppress
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            tocCalls++;
            return const <Map<String, dynamic>>[];
          },
        );

        await repo.findRefs('ראש ב');

        expect(
          tocCalls,
          equals(50),
          reason: 'התקרה גוזרת את מספר קריאות ה-TOC מ-60 ל-50',
        );
      },
    );

    test(
      'תקרת TOC לא חוסמת ספר רלוונטי מאוחר שהקודמים לו נחסמו ב-suppress',
      () async {
        // 59 ספרים תואמי "ראש" שאינם מכילים "ברכות" → נחסמים ב-suppress ואינם
        // נספרים לתקרה. הספר הרלוונטי (שמכיל "ברכות") מופיע אחרון — וחייב לעבור.
        var tocCalledForTarget = false;
        final hits = [
          ...List.generate(
            59,
            (i) => _hit(
              bookId: i + 1,
              title: 'ראש ספר ${i + 1}',
              normalizedTitle: 'ראש ספר ${i + 1}',
              matchRank: 1,
              orderIndex: (i + 1).toDouble(),
            ),
          ),
          _hit(
            bookId: 2141,
            title: 'פסקי הרא"ש על ברכות',
            normalizedTitle: 'פסקי הראש על ברכות',
            matchRank: 2,
            orderIndex: 999.0,
          ),
        ];

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          getCategoryPath: (_) async => '',
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'ראש') return hits;
            if (query == 'ברכות') {
              return [_hit(bookId: 103, title: 'ברכות', matchRank: 0)];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            if (bookId == 2141) {
              tocCalledForTarget = true;
              return [
                {
                  'reference': 'פסקי הרא"ש על ברכות פרק ג הלכה ה',
                  'segment': 42,
                  'level': 2,
                },
              ];
            }
            return const <Map<String, dynamic>>[];
          },
        );

        final results = await repo.findRefs('ראש ברכות ג ה');

        expect(
          tocCalledForTarget,
          isTrue,
          reason:
              'הספרים שנחסמו ב-suppress אינם נספרים לתקרה, כך שהספר הרלוונטי '
              'המאוחר עדיין עובר חיפוש TOC',
        );
        expect(
          results.map((r) => r.reference),
          contains('פסקי הרא"ש על ברכות פרק ג הלכה ה'),
        );
      },
    );
  });

  // ─── שאריות-ריקות → רק הספר עצמו ────────────────────────────────────────────

  group('FindRef — remainingTokens ריק מחזיר רק את הספר', () {
    test(
      'שאילתה רב-מילים שתואמת לכותרת לחלוטין מחזירה רק את הספר (ללא TOC)',
      () async {
        // התנהגות סימטרית למסלול של מילה אחת: כשהמשתמש הקליד רק את כותרת
        // הספר ושום דבר נוסף — לא נשלפים ערכי TOC, רק הספר עצמו.
        var fetchTocCalled = false;
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'תורה אור') {
              return [
                _hit(
                  bookId: 1,
                  title: 'תורה אור',
                  normalizedTitle: 'תורה אור',
                  matchRank: 0,
                  orderIndex: 1.0,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
            fetchTocCalled = true;
            return const [];
          },
        );

        final results = await repo.findRefs('תורה אור');
        final refs = results.map((r) => r.reference).toList();

        expect(
          refs,
          equals(['תורה אור']),
          reason: 'רק כותרת הספר מוחזרת, ללא ערכי TOC',
        );
        expect(
          fetchTocCalled,
          isFalse,
          reason:
              'אין צורך לקרוא ל-fetchTocEntries כשהשאילתה כיסתה את כל '
              'כותרת הספר — מקביל למסלול של מילה אחת',
        );
      },
    );
  });

  // ─── דירוג ──────────────────────────────────────────────────────────────────

  group('FindRef — דירוג תוצאות', () {
    test('כותרת זהה לשאילתה קודמת לכותרת שמתחילה ב-', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'מגילה') {
            return [
              _hit(
                bookId: 2,
                title: 'מגילת רות',
                matchRank: 1,
                orderIndex: 1.0,
              ),
              _hit(
                bookId: 1,
                title: 'מגילה',
                matchRank: 0,
                orderIndex: 2.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      final results = await repo.findRefs('מגילה');

      expect(
        results.first.title,
        equals('מגילה'),
        reason: 'התאמת כותרת מדויקת ניצחה, גם כשסדר הספרייה מקדים את הספר האחר',
      );
    });

    test('reference קצר יותר מועדף בשובר-תיקו', () async {
      // שאילתה עם remainingTokens שאינם ריקים ("פרקי אבות פרק") — כדי לוודא
      // שהמיון על-פני אורך ה-reference פועל. (כאשר remainingTokens ריק
      // מחזירים רק את הספר עצמו, ראה הטסט של "תורה אור" לעיל.)
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'פרקי אבות') {
            return [
              _hit(
                bookId: 1,
                title: 'פרקי אבות',
                normalizedTitle: 'פרקי אבות',
                matchRank: 0,
                orderIndex: 1.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
          return [
            {
              'reference': 'פרקי אבות פרק חמישי בעניין דברים',
              'segment': 5,
              'level': 2,
            },
            {'reference': 'פרקי אבות פרק א', 'segment': 1, 'level': 2},
          ];
        },
      );

      final results = await repo.findRefs('פרקי אבות פרק');
      final byRef = results.map((r) => r.reference).toList();

      final idxShort = byRef.indexOf('פרקי אבות פרק א');
      final idxLong = byRef.indexOf('פרקי אבות פרק חמישי בעניין דברים');
      expect(idxShort, isNonNegative);
      expect(idxLong, isNonNegative);
      expect(
        idxShort,
        lessThan(idxLong),
        reason: 'reference קצר יותר מופיע לפני ארוך',
      );
    });
  });

  // ─── סולם הביטויים 3→2→1 ────────────────────────────────────────────────────

  group('FindRef — סולם ביטויים (3→2→1 טוקנים)', () {
    test('כש-3 טוקנים לא תופסים, נופלים ל-2 טוקנים', () async {
      var seenQueries = <String>[];

      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          seenQueries.add(query);
          if (query == 'שולחן ערוך אורח') {
            return const <ReferenceBookHit>[]; // 3-טוקן נכשל
          }
          if (query == 'שולחן ערוך') {
            return [
              _hit(
                bookId: 1,
                title: 'שולחן ערוך',
                normalizedTitle: 'שולחן ערוך',
                matchRank: 0,
                orderIndex: 1.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      await repo.findRefs('שולחן ערוך אורח');

      expect(
        seenQueries.first,
        equals('שולחן ערוך אורח'),
        reason: 'הניסיון הראשון הוא 3-טוקן',
      );
      expect(
        seenQueries,
        contains('שולחן ערוך'),
        reason: 'נופלים ל-2 טוקן כשה-3-טוקן ריק',
      );
    });

    test('כש-2 טוקנים גם נכשלים, נופלים ל-1 טוקן', () async {
      var seenQueries = <String>[];

      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          seenQueries.add(query);
          if (query == 'בראשית רבה' || query == 'בראשית רבה א') {
            return const <ReferenceBookHit>[];
          }
          if (query == 'בראשית') {
            return [_hit(bookId: 1, title: 'בראשית', orderIndex: 1.0)];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      await repo.findRefs('בראשית רבה א');

      expect(
        seenQueries,
        containsAllInOrder(['בראשית רבה א', 'בראשית רבה', 'בראשית']),
        reason: 'הסולם פונה מ-3 ל-2 ל-1',
      );
    });
  });

  // ─── דירוג עם הרבה תוצאות (decorate-sort-undecorate) ───────────────────────

  group('FindRef — דירוג עם הרבה תוצאות', () {
    test('ערבוב של exact + startsWith + tiebreaker — סדר נשמר', () async {
      // 5 ספרים שתואמים לשאילתה "רש"י", במצבי matchRank שונים.
      // הסדר הצפוי:
      // 1. כותרת זהה לחלוטין ("רשי") — exact
      // 2. כותרות שמתחילות ב-"רשי" — ממוינות לפי אורך reference (קצר→ארוך)
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'רשי') {
            return [
              _hit(
                bookId: 3,
                title: 'רשי על שמות',
                normalizedTitle: 'רשי על שמות',
                matchRank: 1,
                orderIndex: 5.0, // שווה ל"רשי על התורה" — אורך reference מכריע
              ),
              _hit(
                bookId: 1,
                title: 'רשי',
                normalizedTitle: 'רשי',
                matchRank: 0,
                orderIndex: 1.0,
              ),
              _hit(
                bookId: 2,
                title: 'רשי על התורה',
                normalizedTitle: 'רשי על התורה',
                matchRank: 1,
                orderIndex: 5.0, // שווה ל"רשי על שמות" — אורך reference מכריע
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      final results = await repo.findRefs('רשי');
      final titles = results.map((r) => r.title).toList();

      expect(
        titles.first,
        equals('רשי'),
        reason: 'התאמת כותרת מדויקת חייבת להיות ראשונה',
      );
      // בין שאר ההתאמות (שתיהן startsWith) — הקצר יותר קודם.
      final idxShort = titles.indexOf('רשי על שמות');
      final idxLong = titles.indexOf('רשי על התורה');
      expect(idxShort, isNonNegative);
      expect(idxLong, isNonNegative);
      expect(
        idxShort,
        lessThan(idxLong),
        reason: 'reference קצר יותר קודם בשובר-תיקו',
      );
    });

    test('שאילתה רב-מילים — דירוג לפי מיקום הטוקן השני', () async {
      // בשאילתה "רשי בראשית", שני ספרים תואמים — אחד שהטוקן 2 שלו מתחיל
      // ב-"בראשית", אחר שלא. הראשון אמור להיות לפני השני.
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'רשי בראשית') {
            return [
              _hit(
                bookId: 2,
                title: 'רשי על שמות',
                normalizedTitle: 'רשי על שמות',
                matchRank: 1,
                orderIndex: 2.0,
              ),
              _hit(
                bookId: 1,
                title: 'רשי בראשית',
                normalizedTitle: 'רשי בראשית',
                matchRank: 1,
                orderIndex: 1.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      final results = await repo.findRefs('רשי בראשית');
      final titles = results.map((r) => r.title).toList();

      expect(
        titles.first,
        equals('רשי בראשית'),
        reason: 'הטוקן השני של "רשי בראשית" תואם לשאילתה — קודם',
      );
    });
  });

  // ─── חיפוש היררכי + טרנספוזיציה ────────────────────────────────────────────

  group('FindRef — חיפוש היררכי (שבת עא ב / מב יב ג / מב יב סק ג)', () {
    // ── תמצת TOC לגמרא: דף + עמוד ──────────────────────────────────────────

    List<Map<String, dynamic>> tractateToC(String bookTitle) => [
      // דף לט — שני עמודים
      {'reference': '$bookTitle דף לט', 'segment': 390, 'level': 1},
      {'reference': '$bookTitle דף לט עמוד א', 'segment': 390, 'level': 2},
      {'reference': '$bookTitle דף לט עמוד ב', 'segment': 395, 'level': 2},
      // דף עא — שני עמודים
      {'reference': '$bookTitle דף עא', 'segment': 710, 'level': 1},
      {'reference': '$bookTitle דף עא עמוד א', 'segment': 710, 'level': 2},
      {'reference': '$bookTitle דף עא עמוד ב', 'segment': 715, 'level': 2},
    ];

    // ── תמצת TOC לשו"ע: סימן → סעיף → ס"ק ─────────────────────────────────

    List<Map<String, dynamic>> shulchanToC(String bookTitle) => [
      {'reference': '$bookTitle סימן יב', 'segment': 120, 'level': 1},
      {'reference': '$bookTitle סימן יב סעיף א', 'segment': 120, 'level': 2},
      {'reference': '$bookTitle סימן יב סעיף ב', 'segment': 122, 'level': 2},
      {'reference': '$bookTitle סימן יב סעיף ג', 'segment': 124, 'level': 2},
      // ס"ק תחת סעיף א
      {
        'reference': '$bookTitle סימן יב סעיף א סק א',
        'segment': 120,
        'level': 3,
      },
      {
        'reference': '$bookTitle סימן יב סעיף א סק ב',
        'segment': 121,
        'level': 3,
      },
      {
        'reference': '$bookTitle סימן יב סעיף א סק ג',
        'segment': 121,
        'level': 3,
      },
    ];

    FindRefRepository buildRepo({
      required String bookTitle,
      required int bookId,
      required String acronym,
      required List<Map<String, dynamic>> Function(String) tocBuilder,
      List<Map<String, dynamic>> Function(String)? altTocBuilder,
    }) => FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) {
        if (query == acronym || query == bookTitle) {
          return [
            _hit(
              bookId: bookId,
              title: bookTitle,
              normalizedTitle: bookTitle,
              matchRank: query == bookTitle ? 0 : 3,
              matchedTerm: query,
            ),
          ];
        }
        return const <ReferenceBookHit>[];
      },
      getTocEntriesForReference: (id, title, {queryTokens}) async {
        final all = tocBuilder(title);
        if (queryTokens == null || queryTokens.isEmpty) return all;
        return _filterTocHierarchically(all, queryTokens, title);
      },
      getAltTocEntriesForReference: altTocBuilder == null
          ? null
          : (id, title, {queryTokens}) async {
              if (queryTokens == null || queryTokens.isEmpty) {
                return const [];
              }
              final all = altTocBuilder(title);
              return _filterTocHierarchically(all, queryTokens, title);
            },
      getAllAltTocFlatEntries: altTocBuilder == null
          ? null
          : () async => [
              for (final e in altTocBuilder(bookTitle))
                {
                  'bookId': bookId,
                  'bookTitle': bookTitle,
                  'bookOrderIndex': 0.0,
                  'reference': e['reference'] as String,
                  'segment': e['segment'] as int,
                  'level': e['level'] as int,
                  'dbLineId': e['dbLineId'] as int? ?? 0,
                },
            ],
    );

    test('שבת עא ב — מוצא דף עא עמוד ב', () async {
      final repo = buildRepo(
        bookTitle: 'שבת',
        bookId: 1,
        acronym: 'שבת',
        tocBuilder: tractateToC,
      );

      final results = await repo.findRefs('שבת עא ב');

      expect(
        results.any(
          (r) => r.reference.contains('עמוד ב') && r.reference.contains('עא'),
        ),
        isTrue,
        reason: 'חייב למצוא את עמוד ב של דף עא',
      );
      expect(
        results.any(
          (r) => r.reference.contains('עמוד א') && r.reference.contains('עא'),
        ),
        isFalse,
        reason: 'עמוד א של עא לא אמור להיות בתוצאות',
      );
    });

    test('מב יב ג — מוצא סימן יב סעיף ג', () async {
      final repo = buildRepo(
        bookTitle: 'משנה ברורה',
        bookId: 2,
        acronym: 'מב',
        tocBuilder: shulchanToC,
      );

      final results = await repo.findRefs('מב יב ג');
      final refs = results.map((r) => r.reference).toList();

      expect(
        refs.any((r) => r.contains('סימן יב') && r.contains('סעיף ג')),
        isTrue,
        reason: 'חייב למצוא סימן יב סעיף ג',
      );
      expect(
        refs.any((r) => r.contains('סעיף א') || r.contains('סעיף ב')),
        isFalse,
        reason: 'סעיפים אחרים לא אמורים להופיע',
      );
    });

    test('מב יב סק ג — מוצא ס"ק ג (רמה 3)', () async {
      final repo = buildRepo(
        bookTitle: 'משנה ברורה',
        bookId: 2,
        acronym: 'מב',
        tocBuilder: shulchanToC,
      );

      final results = await repo.findRefs('מב יב סק ג');
      final refs = results.map((r) => r.reference).toList();

      expect(
        refs.any((r) => r.contains('סימן יב') && r.contains('סק ג')),
        isTrue,
        reason: 'חייב למצוא ס"ק ג של סימן יב',
      );
    });

    test('שבת טל ב — טרנספוזיציה: טל=לט, מוצא דף לט עמוד ב', () async {
      final repo = buildRepo(
        bookTitle: 'שבת',
        bookId: 1,
        acronym: 'שבת',
        tocBuilder: tractateToC,
      );

      final results = await repo.findRefs('שבת טל ב');

      expect(
        results.any(
          (r) => r.reference.contains('לט') && r.reference.contains('עמוד ב'),
        ),
        isTrue,
        reason: '"טל" הוא טרנספוזיציה של "לט" — חייב למצוא דף לט עמוד ב',
      );
    });

    // ── AltToc (כותרות-משנה) ──────────────────────────────────────────────────

    group('FindRef — חיפוש בכותרות-משנה (AltToc)', () {
      // AltToc references נשמרים ב-DB יחסיים לספר (ללא שם הספר).
      // ה-repository מצרף את שם הספר ב-prefix כך שהתוצאה הסופית כוללת אותו —
      // ראה qualifyAltTocReference.
      //   רמה 1: "פרשת לך לך"           (segment=100)
      //   רמה 2: "פרשת לך לך עליה א"   (segment=110)
      //          "פרשת לך לך עליה ו"   (segment=160)
      List<Map<String, dynamic>> altToc(String bookTitle) => [
        {'reference': 'פרשת לך לך', 'segment': 100, 'level': 1},
        {'reference': 'פרשת לך לך עליה א', 'segment': 110, 'level': 2},
        {'reference': 'פרשת לך לך עליה ו', 'segment': 160, 'level': 2},
      ];

      // TOC רגיל: פרקים (ללא קשר לעליות)
      List<Map<String, dynamic>> regularToc(String bookTitle) => [
        {'reference': '$bookTitle פרק יב', 'segment': 110, 'level': 1},
        {'reference': '$bookTitle פרק יב פסוק א', 'segment': 110, 'level': 2},
      ];

      test('חיפוש "לך ו" מוצא "עליה ו" דרך AltToc', () async {
        final repo = buildRepo(
          bookTitle: 'בראשית',
          bookId: 1,
          acronym: 'בראשית',
          tocBuilder: regularToc,
          altTocBuilder: altToc,
        );

        final results = await repo.findRefs('בראשית לך ו');
        final altResult = results.where((r) => r.isAltToc).toList();
        expect(
          altResult.any((r) => r.reference.contains('עליה ו')),
          isTrue,
          reason: '"בראשית לך ו" חייב למצוא "עליה ו" דרך AltToc',
        );
        // ה-repository מצרף את שם הספר ב-prefix לתוצאות AltToc, כדי שהתצוגה
        // תזהה לאיזה ספר התוצאה שייכת.
        expect(
          altResult.any((r) => r.reference.startsWith('בראשית ')),
          isTrue,
          reason: 'AltToc reference חייב להתחיל בשם הספר כדי שלא יוצג ללא הקשר',
        );
      });

      test('חיפוש "לך א" מוצא "עליה א" דרך AltToc', () async {
        final repo = buildRepo(
          bookTitle: 'בראשית',
          bookId: 1,
          acronym: 'בראשית',
          tocBuilder: regularToc,
          altTocBuilder: altToc,
        );

        final results = await repo.findRefs('בראשית לך א');
        expect(
          results.any((r) => r.isAltToc && r.reference.contains('עליה א')),
          isTrue,
          reason: '"בראשית לך א" חייב למצוא "עליה א" דרך AltToc',
        );
      });

      test('AltToc מדורג אחרי TOC L2 (ובאותו ספר)', () async {
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'בראשית') {
              return [_hit(bookId: 1, title: 'בראשית')];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (id, title, {queryTokens}) async => [
            {'reference': 'בראשית פרק א', 'segment': 10, 'level': 2},
          ],
          getAltTocEntriesForReference: (id, title, {queryTokens}) async => [
            {'reference': 'פרשת בראשית עליה א', 'segment': 12, 'level': 2},
          ],
        );

        final results = await repo.findRefs('בראשית א');
        final l2Idx = results.indexWhere((r) => !r.isAltToc && r.tocLevel == 2);
        final altIdx = results.indexWhere((r) => r.isAltToc);

        expect(l2Idx, isNonNegative, reason: 'תוצאת TOC L2 חייבת להופיע');
        expect(altIdx, isNonNegative, reason: 'תוצאת AltToc חייבת להופיע');
        expect(l2Idx, lessThan(altIdx), reason: 'TOC רמה 2 חייב להקדים AltToc');
      });

      test('סדר הספציפיות: מקור < TOC L1 < L2 < AltToc < L3+ < חלקי', () {
        int rank({
          bool source = false,
          bool alt = false,
          int level = 1,
          bool partial = false,
        }) => findRefSpecificityRank(
          isSourceLine: source,
          isAltToc: alt,
          tocLevel: level,
          isPartialTocMatch: partial,
        );

        final ordered = [
          rank(source: true),
          rank(level: 1),
          rank(level: 2),
          rank(alt: true, level: 2),
          rank(level: 3),
          rank(level: 4),
          rank(partial: true, level: 1),
          rank(partial: true, alt: true, level: 2),
          rank(partial: true, level: 3),
        ];
        for (var i = 1; i < ordered.length; i++) {
          expect(
            ordered[i - 1],
            lessThan(ordered[i]),
            reason: 'דרגה ${i - 1} חייבת להקדים דרגה $i',
          );
        }
      });

      test('חיפוש "לך ו" ללא שם הספר — global AltToc fallback', () async {
        final repo = buildRepo(
          bookTitle: 'בראשית',
          bookId: 1,
          acronym: 'בראשית',
          tocBuilder: regularToc,
          altTocBuilder: altToc,
        );

        // "לך ו" — ללא "בראשית"; searchReferenceBooks מחזיר ריק עבור "לך".
        // ה-fallback הגלובלי חייב למצוא "עליה ו" דרך AltToc של בראשית.
        final results = await repo.findRefs('לך ו');
        expect(
          results.any((r) => r.isAltToc && r.reference.contains('עליה ו')),
          isTrue,
          reason: '"לך ו" ללא שם הספר חייב למצוא "עליה ו" דרך global AltToc fallback',
        );
      });

      test('ללא altTocBuilder — AltToc לא מחזיר תוצאות', () async {
        final repo = buildRepo(
          bookTitle: 'בראשית',
          bookId: 1,
          acronym: 'בראשית',
          tocBuilder: regularToc,
          // altTocBuilder לא מועבר
        );

        final results = await repo.findRefs('בראשית לך ו');
        expect(
          results.any((r) => r.isAltToc),
          isFalse,
          reason: 'ללא AltToc — אין תוצאות עם isAltToc=true',
        );
      });
    });
  });

  // ─── נקודות רגישות ב-AltToc ────────────────────────────────────────────────
}
