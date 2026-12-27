part of 'find_ref_repository_test.dart';

void _altTocTests() {
  group('FindRef — AltToc נקודות רגישות', () {
    test(
      'global fallback מופעל כשספר אחר נמצא אבל AltToc שלו לא מתאים',
      () async {
        // "תולדות עליה ב": "תולדות יצחק" נמצא כספר (bookHits לא ריק),
        // אבל AltToc שלו לא מחזיר תוצאות. ה-fallback חייב לרוץ ולמצוא בבראשית.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'תולדות') {
              return [
                _hit(
                  bookId: 1,
                  title: 'תולדות יצחק',
                  normalizedTitle: 'תולדות יצחק',
                ),
              ];
            }
            if (query == 'בראשית') {
              return [
                _hit(bookId: 2, title: 'בראשית', normalizedTitle: 'בראשית'),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (id, title, {queryTokens}) async =>
              const [],
          getAltTocEntriesForReference: (id, title, {queryTokens}) async {
            if (title == 'בראשית') {
              return [
                {'reference': 'תולדות עליה ב', 'segment': 100, 'level': 2},
              ];
            }
            return const [];
          },
          getAllAltTocFlatEntries: () async => const [
            {
              'bookId': 2,
              'bookTitle': 'בראשית',
              'bookOrderIndex': 0.0,
              'reference': 'תולדות עליה ב',
              'segment': 100,
              'level': 2,
              'dbLineId': 0,
            },
          ],
        );

        final results = await repo.findRefs('תולדות עליה ב');
        expect(
          results.any((r) => r.isAltToc && r.reference.contains('עליה ב')),
          isTrue,
          reason: 'global fallback חייב לרוץ ולמצוא AltToc של בראשית',
        );
      },
    );

    test(
      'L3 entries מודחקים כש-L2 parent matches (סינון "אם לא צריך לרדת לרמה 3")',
      () async {
        // התרחיש: שאילתה "בבא קמא" מתאימה גם ל-L2 "פסקי בבא קמא" וגם
        // ל-L3 שתחתיה ("סימן א", "סימן ב", ...). ה-L3 רק מרחיבים את ה-L2
        // ולכן מציפים את 20 התוצאות בפירוט שאותו המשתמש לא ביקש.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'בבא') {
              return [
                _hit(
                  bookId: 1,
                  title: 'אור זרוע',
                  normalizedTitle: 'אור זרוע',
                  matchRank: 1,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (id, title, {queryTokens}) async => [
            {'reference': 'אור זרוע פסקי בבא קמא', 'segment': 100, 'level': 2},
            {
              'reference': 'אור זרוע פסקי בבא קמא סימן א',
              'segment': 101,
              'level': 3,
            },
            {
              'reference': 'אור זרוע פסקי בבא קמא סימן ב',
              'segment': 102,
              'level': 3,
            },
            {
              'reference': 'אור זרוע פסקי בבא קמא סימן ג',
              'segment': 103,
              'level': 3,
            },
          ],
        );

        final results = await repo.findRefs('בבא קמא');
        final refs = results.map((r) => r.reference).toList();

        expect(
          refs,
          contains('אור זרוע פסקי בבא קמא'),
          reason: 'ערך L2 ה-parent חייב להישאר',
        );
        expect(
          refs.any((r) => r.contains('סימן')),
          isFalse,
          reason:
              'ערכי L3 שמרחיבים את ה-parent (סימן א/ב/ג) מודחקים — ה-L2 כבר '
              'עונה על השאילתה',
        );
      },
    );

    test(
      'global AltToc fallback: ילדי L1 של entry L0 ש-matches — מודחקים',
      () async {
        // התרחיש המדויק מהמשתמש: שאילתה "בבא קמא" → bookHits מחזיר רק את
        // התלמוד "בבא קמא" (שכל הטוקנים נצרכים בכותרת → ערך הספר בלבד, ללא
        // TOC). perBookHasSpecificMatch=false → ה-fallback הגלובלי רץ.
        // ב-DB, "אור זרוע" מכיל AltToc:
        //   level 0: "פסקי בבא קמא"
        //   level 1: "סימן א", "סימן ב", ... (parents=L0)
        // ה-flat cache הגלובלי בודק רק אם כל הטוקנים בנתיב המלא, ולכן L1
        // (refTokens=["פסקי","בבא","קמא","סימן","ב"]) עוברים — וצריך להדחיק.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'בבא קמא') {
              return [
                _hit(
                  bookId: 1,
                  title: 'בבא קמא',
                  normalizedTitle: 'בבא קמא',
                  matchRank: 0,
                  orderIndex: 100.0,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
          getAllAltTocFlatEntries: () async => const [
            {
              'bookId': 3720,
              'bookTitle': 'אור זרוע',
              'bookOrderIndex': 5000.0,
              'reference': 'פסקי בבא קמא',
              'segment': 100,
              'level': 0,
              'dbLineId': 1,
            },
            {
              'bookId': 3720,
              'bookTitle': 'אור זרוע',
              'bookOrderIndex': 5000.0,
              'reference': 'פסקי בבא קמא סימן א',
              'segment': 101,
              'level': 1,
              'dbLineId': 2,
            },
            {
              'bookId': 3720,
              'bookTitle': 'אור זרוע',
              'bookOrderIndex': 5000.0,
              'reference': 'פסקי בבא קמא סימן ב',
              'segment': 102,
              'level': 1,
              'dbLineId': 3,
            },
            {
              'bookId': 3720,
              'bookTitle': 'אור זרוע',
              'bookOrderIndex': 5000.0,
              'reference': 'פסקי בבא קמא סימן ג',
              'segment': 103,
              'level': 1,
              'dbLineId': 4,
            },
          ],
        );

        final results = await repo.findRefs('בבא קמא');
        final refs = results.map((r) => r.reference).toList();

        expect(
          refs,
          contains('אור זרוע פסקי בבא קמא'),
          reason: 'ערך L0 ה-parent חייב להישאר (עם prefix של שם הספר)',
        );
        expect(
          refs.where((r) => r.contains('סימן')).toList(),
          isEmpty,
          reason:
              'ערכי L1 של "סימן X" שמרחיבים את ה-parent מודחקים — אסור '
              'שיוצפו 20 התוצאות בפירוט פנימי שלא נדרש',
        );
      },
    );

    test(
      'L3 entries לא מודחקים כשהשאילתה דורשת אותם (L2 parent לא matches)',
      () async {
        // אם המשתמש כתב "בבא קמא סימן ב", רק L3 הספציפי מתאים — אסור להדחיק
        // אותו (אין L2 parent שתואם את כל הטוקנים).
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'בבא') {
              return [
                _hit(
                  bookId: 1,
                  title: 'אור זרוע',
                  normalizedTitle: 'אור זרוע',
                  matchRank: 1,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          // ב-production ה-DB מסנן לפי queryTokens ומחזיר רק L3 התואם.
          getTocEntriesForReference: (id, title, {queryTokens}) async => [
            {
              'reference': 'אור זרוע פסקי בבא קמא סימן ב',
              'segment': 102,
              'level': 3,
            },
          ],
        );

        final results = await repo.findRefs('בבא קמא סימן ב');
        final refs = results.map((r) => r.reference).toList();

        expect(
          refs,
          contains('אור זרוע פסקי בבא קמא סימן ב'),
          reason: 'L3 חייב להישאר כשאין parent matching',
        );
      },
    );

    test('dedup: TOC ו-AltToc לאותו segment מחזירים תוצאה אחת', () async {
      // TOC מחזיר "ספר פרשת א" ו-AltToc מחזיר "פרשת א" — שניהם segment=50.
      // dedup לפי (title, segment) חייב להשאיר תוצאה אחת בלבד.
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'ספר') {
            return [_hit(bookId: 1, title: 'ספר', normalizedTitle: 'ספר')];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async => [
          {'reference': 'ספר פרשת א', 'segment': 50, 'level': 2},
        ],
        getAltTocEntriesForReference: (id, title, {queryTokens}) async => [
          {'reference': 'פרשת א', 'segment': 50, 'level': 1},
        ],
      );

      final results = await repo.findRefs('ספר א');
      final withSegment50 = results.where((r) => r.segment == 50).toList();
      expect(
        withSegment50.length,
        1,
        reason: 'TOC ו-AltToc לאותו segment חייבים להתמזג לתוצאה אחת',
      );
    });

    test(
      'dedup: TOC ו-AltToc באותו טקסט אך segment שונה — תוצאה אחת (issue #1249)',
      () async {
        // ש"ך על שו"ע: כותרת "סעיף ג" ב-TOC מצביעה לשורת הכותרת (4105), ועלה
        // "סעיף ג" במבנה הסעיפים המסונתז מצביע לשורת התוכן (4106). למשתמש
        // שתי השורות זהות — נשמרת רק תוצאת ה-TOC.
        const title = 'שפתי כהן על שולחן ערוך יורה דעה';
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'שך') {
              return [
                _hit(
                  bookId: 3855,
                  title: title,
                  normalizedTitle: title,
                  matchRank: 3,
                  matchedTerm: 'שך',
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (id, t, {queryTokens}) async => [
            {
              'reference': '$title סימן קי סעיף ג',
              'segment': 4105,
              'level': 2,
              'dbLineId': 2977006,
            },
          ],
          getAltTocEntriesForReference: (id, t, {queryTokens}) async => [
            {
              'reference': 'סימן קי סעיף ג',
              'segment': 4106,
              'level': 1,
              'dbLineId': 2977007,
            },
          ],
        );

        final results = await repo.findRefs('שך קי ג');
        final sameText = results
            .where((r) => r.reference == '$title סימן קי סעיף ג')
            .toList();
        expect(sameText.length, 1);
        expect(sameText.single.isAltToc, isFalse);
        expect(sameText.single.segment, 4105);
      },
    );

    group('dedup: עלה AltToc בשורת התוכן שמתחת לכותרת TOC', () {
      // ערוך השולחן: כותרת "סימן א" בשורה 50, ועלה "סימן א" תחת Topic
      // ("הלכות השכמת הבוקר") מעוגן בשורת התוכן הראשונה שאחריה.
      const title = 'ערוך השולחן';
      const leaf = 'אורח חיים הלכות השכמת הבוקר סימן א';
      FindRefRepository buildRepo({
        List<(String, int)> alts = const [],
        String tocReference = '$title אורח חיים סימן א',
      }) => FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) => [
          if (query == title) _hit(bookId: 3779, title: title),
        ],
        getTocEntriesForReference: (id, t, {queryTokens}) async => [
          {
            'reference': tocReference,
            'segment': 50,
            'level': 2,
            'dbLineId': 9050,
          },
        ],
        getAltTocEntriesForReference: (id, t, {queryTokens}) async => [
          for (final (reference, segment) in alts)
            {
              'reference': reference,
              'segment': segment,
              'level': 2,
              'dbLineId': 9000 + segment,
            },
        ],
      );

      test('שורה מיד אחרי הכותרת — תוצאה אחת, של ה-TOC', () async {
        final results = await buildRepo(
          alts: [(leaf, 51)],
        ).findRefs('ערוך השולחן סימן א');

        expect(results.map((r) => (r.isAltToc, r.segment)), [(false, 50)]);
      });

      test('"[סימן כה] שם הסימן" מתחת לכותרת "סימן כה" — מתמזג', () async {
        final results = await buildRepo(
          tocReference: '$title סימן כה',
          alts: [('[סימן כה] דיני הנחת תפילין', 51)],
        ).findRefs('ערוך השולחן סימן כה');

        expect(results.map((r) => (r.isAltToc, r.segment)), [(false, 50)]);
      });

      test('עלה שממוזג לכותרת עדיין חוסם עלה נוסף באותה כתובת', () async {
        final results = await buildRepo(
          alts: [(leaf, 51), (leaf, 80)],
        ).findRefs('ערוך השולחן סימן א');

        expect(results.map((r) => (r.isAltToc, r.segment)), [(false, 50)]);
      });

      test('עלה שמתאים ליותר מהשאילתה מהכותרת — נשאר', () async {
        final results = await buildRepo(
          alts: [('אורח חיים סימן א סעיף ד', 51)],
        ).findRefs('ערוך השולחן סימן א סעיף ד');

        expect(
          results.map((r) => (r.isAltToc, r.segment)),
          contains((true, 51)),
        );
      });

      test('שורת תוכן מפרידה ביניהם — שתי התוצאות נשארות', () async {
        final results = await buildRepo(
          alts: [(leaf, 52)],
        ).findRefs('ערוך השולחן סימן א');

        expect(
          results.map((r) => (r.isAltToc, r.segment)).toSet(),
          {(false, 50), (true, 52)},
        );
      });
    });

    test('פילטר AltToc פר-ספר — מאצ\' חלקי של ספר רפוי נחסם', () async {
      // "נחל שורק" נמצא עבור "נח" כי "נחל".startsWith("נח").
      // AltToc שלו מחזיר "הפטרת נח" שמתאים רק לטוקן "נח" ולא ל-"עליה" ו-"ב".
      // הפילטר remainingTokens חייב לחסום את התוצאה.
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'נח') {
            return [
              _hit(
                bookId: 1,
                title: 'נחל שורק',
                normalizedTitle: 'נחל שורק',
                matchRank: 1,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async => const [],
        getAltTocEntriesForReference: (id, title, {queryTokens}) async => [
          {'reference': 'הפטרת נח', 'segment': 10, 'level': 1},
        ],
        getAllAltTocFlatEntries: () async => const [],
      );

      final results = await repo.findRefs('נח עליה ב');
      expect(
        results.any((r) => r.isAltToc),
        isFalse,
        reason: '"הפטרת נח" אינו מכיל "עליה" ו-"ב" — חייב להיחסם על-ידי הפילטר',
      );
    });

    test(
      'global fallback — מאצ\' חלקי ב-AltToc נחסם על-ידי token filter',
      () async {
        // bookHits ריק; הקאש הגלובלי כולל ערך "הפטרת נח" של "נחל שורק".
        // queryTokens filter חייב לחסום — "עליה" ו-"ב" לא ב-reference.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) =>
              const <ReferenceBookHit>[],
          getTocEntriesForReference: (id, title, {queryTokens}) async =>
              const [],
          getAllAltTocFlatEntries: () async => const [
            {
              'bookId': 99,
              'bookTitle': 'נחל שורק',
              'bookOrderIndex': 0.0,
              'reference': 'הפטרת נח',
              'segment': 10,
              'level': 1,
              'dbLineId': 0,
            },
          ],
        );

        final results = await repo.findRefs('נח עליה ב');
        expect(
          results.any((r) => r.isAltToc),
          isFalse,
          reason: 'global fallback — "הפטרת נח" חסר "עליה" ו-"ב" ונחסם',
        );
      },
    );

    test(
      'per-book מצא TOC L2+ — global fallback מדולג (רגרסיה: "ברכות ב" עם PDF)',
      () async {
        // הבאג ההיסטורי: ה-fallback רץ גם כש-per-book החזיר תוצאות פנימיות,
        // והוסיף false-positives שדחפו החוצה את ה-PDF של ברכות מתוך 20 התוצאות
        // הראשונות (כי `orderIndex` נבדק לפני `tocLevel`).
        // התיקון: התנאי החדש בודק `tocLevel >= 2 || isAltToc` — אם המסלול
        // ה-per-book כבר החזיר משהו ספציפי, הגלובלי לא רץ.
        var flatCacheCalled = false;
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'ברכות') {
              return [
                _hit(
                  bookId: 1,
                  title: 'ברכות',
                  normalizedTitle: 'ברכות',
                  fileType: 'pdf',
                  filePath: '/books/brachot.pdf',
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (id, title, {queryTokens}) async => [
            // התאמת TOC L2: "ברכות דף ב" — מהווה תוצאה ספציפית.
            {'reference': 'ברכות דף ב', 'segment': 2, 'level': 2},
          ],
          getAllAltTocFlatEntries: () async {
            flatCacheCalled = true;
            // לו ה-fallback היה רץ, ערך כזה היה עשוי להידחק קודם בגלל
            // orderIndex=0 נמוך.
            return const [
              {
                'bookId': 99,
                'bookTitle': 'בראשית',
                'bookOrderIndex': 0.0,
                'reference': 'פרק ה ברכות',
                'segment': 100,
                'level': 2,
                'dbLineId': 0,
              },
            ];
          },
        );

        final results = await repo.findRefs('ברכות ב');

        expect(
          flatCacheCalled,
          isFalse,
          reason: 'per-book החזיר TOC L2 → הגלובלי חייב להידלג',
        );
        expect(
          results.any((r) => r.isPdf && r.title == 'ברכות'),
          isTrue,
          reason: 'PDF של ברכות נשאר ב-20 התוצאות הראשונות',
        );
      },
    );

    test('per-book מצא AltToc — global fallback מדולג', () async {
      // אם ה-per-book כבר מצא AltToc (תוצאה ספציפית), הגלובלי מיותר.
      var flatCacheCalled = false;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית') {
            return [
              _hit(bookId: 1, title: 'בראשית', normalizedTitle: 'בראשית'),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAltTocEntriesForReference: (_, _, {queryTokens}) async => [
          {'reference': 'פרשת לך לך עליה ב', 'segment': 50, 'level': 2},
        ],
        getAllAltTocFlatEntries: () async {
          flatCacheCalled = true;
          return const [];
        },
      );

      await repo.findRefs('בראשית לך לך עליה ב');
      expect(
        flatCacheCalled,
        isFalse,
        reason: 'AltToc נמצא ב-per-book → global מדולג',
      );
    });

    test('global flat cache: lazy, נבנה רק פעם אחת בכל ה-session', () async {
      // כמה שאילתות עוקבות שמפעילות את ה-fallback (per-book ריק) חייבות
      // לבנות את הקאש פעם אחת בלבד. כל קריאה לאחר מכן יושבת על קאש in-memory.
      var buildCount = 0;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {int limit = 50}) =>
            const <ReferenceBookHit>[],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllAltTocFlatEntries: () async {
          buildCount++;
          return const [];
        },
      );

      await repo.findRefs('נח עליה ב');
      await repo.findRefs('שמות פרק ה');
      await repo.findRefs('דברים פסוק יג');

      expect(
        buildCount,
        1,
        reason: 'הקאש השטוח נבנה lazy, רק בקריאה הראשונה ל-fallback',
      );
    });

    test(
      'global flat cache: כשל זמני בבנייה אינו "קופא" — שאילתה מאוחרת מנסה שוב',
      () async {
        // עם try/catch על בניית הקאש, חשוב שלא נקבע את הקאש לריק בכשל —
        // אחרת תקלה זמנית אחת תהרוס את ה-fallback לכל ה-session.
        var attempts = 0;
        var shouldFail = true;
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (_, {int limit = 50}) =>
              const <ReferenceBookHit>[],
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
          getAllAltTocFlatEntries: () async {
            attempts++;
            if (shouldFail) throw Exception('DB error');
            return const [
              {
                'bookId': 1,
                'bookTitle': 'בראשית',
                'bookOrderIndex': 0.0,
                'reference': 'פרשת נח עליה ב',
                'segment': 50,
                'level': 2,
                'dbLineId': 0,
              },
            ];
          },
        );

        // כשל ראשון: התוצאה ריקה, אבל החריגה לא מתפשטת.
        final r1 = await repo.findRefs('נח עליה ב');
        expect(r1, isEmpty);
        expect(attempts, 1);

        // כשל שני: אם היינו "מקפיאים" את הקאש לריק, attempts היה נשאר 1.
        // התנהגות נכונה: ניסיון חוזר.
        final r2 = await repo.findRefs('נח עליה ב');
        expect(r2, isEmpty);
        expect(
          attempts,
          2,
          reason: 'תקלה זמנית — שאילתה הבאה חייבת לנסות לבנות שוב',
        );

        // הבעיה נפתרה: הניסיון הבא מצליח ומאכלס את הקאש.
        shouldFail = false;
        final r3 = await repo.findRefs('נח עליה ב');
        expect(
          r3.any((r) => r.isAltToc),
          isTrue,
          reason: 'אחרי שה-DB חוזרת לאיתנה — ה-fallback פועל',
        );
        expect(attempts, 3);

        // אחרי הצלחה — הקאש נשמר ולא נבנה שוב.
        await repo.findRefs('שמות פרק ה');
        expect(attempts, 3, reason: 'אחרי הצלחה ראשונה הקאש in-memory');
      },
    );

    test('TOC L2 בספר "שגוי" → global מדולג גם אם AltToc נכון בספר אחר '
        '(תיעוד trade-off)', () async {
      // שאילתה אמביוולנטית: "תולדות עליה ב" — שתי פרשנויות אפשריות:
      //   (a) הפניה פנימית בספר "תולדות יצחק" (התאמת ספר מובילה לפי שם).
      //   (b) פרשת תולדות → עליה ב (AltToc גלובלי, בספר "בראשית").
      //
      // התנאי `perBookHasSpecificMatch` מדלג על ה-fallback ברגע ש-(a)
      // החזיר TOC L2+, כך ש-(b) לא יופיע. זה compromise מודע: חוסם
      // את ה-displacement של תוצאות PDF נכונות ע"י false-positives של
      // AltToc גלובלי (ראו "ברכות ב" למעלה), אבל מאבד פרשנות AltToc
      // לגיטימית במקרים אמביוולנטיים.
      //
      // אם הסמנטיקה הזו תרגיש כואבת — אפשר להחליף לתיקון מבוסס-דירוג
      // (`tocLevel` לפני `orderIndex` ב-`_rankResults`), שירוץ את ה-fallback
      // ויסמוך על המיון שלא ידחק תוצאות נכונות.
      var flatCacheCalled = false;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'תולדות') {
            return [
              _hit(
                bookId: 1,
                title: 'תולדות יצחק',
                normalizedTitle: 'תולדות יצחק',
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [
          // התאמת TOC L2 בספר "השגוי" — מספיקה כדי לדלג על הגלובלי.
          {'reference': 'תולדות יצחק פרק עליה ב', 'segment': 5, 'level': 2},
        ],
        getAltTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllAltTocFlatEntries: () async {
          flatCacheCalled = true;
          return const [
            {
              'bookId': 99,
              'bookTitle': 'בראשית',
              'bookOrderIndex': 0.0,
              'reference': 'פרשת תולדות עליה ב',
              'segment': 100,
              'level': 2,
              'dbLineId': 0,
            },
          ];
        },
      );

      final results = await repo.findRefs('תולדות עליה ב');

      expect(
        flatCacheCalled,
        isFalse,
        reason: 'TOC L2 ב-per-book → הגלובלי מדולג ע"י perBookHasSpecificMatch',
      );
      expect(
        results.any((r) => r.isAltToc),
        isFalse,
        reason: 'AltToc הגלובלי של "בראשית" לא מופיע — trade-off מודע של ההחלטה הזו',
      );
    });

    test(
      'global flat cache: ערכי NULL בשדות אופציונליים — לא קורסים',
      () async {
        // ה-cast ב-`_getAltTocFlatCache` חייב להיות סלחני: `bookOrderIndex` /
        // `segment` / `level` / `dbLineId` יכולים להיות null מ-DB ישן/חלקי
        // ולא להפיל את כל המסלול.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (_, {int limit = 50}) =>
              const <ReferenceBookHit>[],
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
          getAllAltTocFlatEntries: () async => const [
            {
              'bookId': 5,
              'bookTitle': 'בראשית',
              // bookOrderIndex / segment / level / dbLineId — חסרים בכוונה.
              'reference': 'פרשת נח עליה ב',
            },
          ],
        );

        final results = await repo.findRefs('נח עליה ב');
        // לא נזרקה חריגה, וה-fallback הצליח להתאים את ה-entry.
        final alt = results.where((r) => r.isAltToc).toList();
        expect(alt, hasLength(1));
        expect(alt.single.bookId, 5);
        expect(
          alt.single.orderIndex,
          999.0,
          reason: 'fallback ל-`bookOrderIndex` הוא 999 (סוף הספרייה)',
        );
        expect(alt.single.segment, 0);
        expect(alt.single.tocLevel, 0);
        expect(alt.single.sourceLineId, 0);
      },
    );
  });

  // ─── מיון לפי דורות + סגנון ציון ──────────────────────────────────────────

  group('FindRef — מיון לפי orderIndex וסגנון ציון', () {
    // בונה repo עם שני ספרים: גמרא (orderIndex גבוה) ומשנה (orderIndex נמוך)
    FindRefRepository buildTwoBookRepo({
      required List<Map<String, dynamic>> Function(String) talmudToc,
      required List<Map<String, dynamic>> Function(String) mishnaToc,
    }) {
      return FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'שבת' || query == 'מסכת שבת') {
            return [
              _hit(
                bookId: 10,
                title: 'מסכת שבת',
                normalizedTitle: 'מסכת שבת',
                matchRank: 0,
                orderIndex: 3000.0, // תלמוד בבלי — מאוחר יותר בספרייה
              ),
              _hit(
                bookId: 20,
                title: 'משנה מסכת שבת',
                normalizedTitle: 'משנה מסכת שבת',
                matchRank: 1,
                orderIndex: 1500.0, // משנה — קדומה יותר בספרייה
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async {
          final all = id == 10 ? talmudToc(title) : mishnaToc(title);
          if (queryTokens == null || queryTokens.isEmpty) return all;
          return _filterTocHierarchically(all, queryTokens, title);
        },
      );
    }

    List<Map<String, dynamic>> talmudShabbatToc(String title) => [
      {'reference': '$title דף עא', 'segment': 710, 'level': 1},
      {'reference': '$title דף עא עמוד א', 'segment': 710, 'level': 2},
      {'reference': '$title דף עא עמוד ב', 'segment': 715, 'level': 2},
    ];

    List<Map<String, dynamic>> mishnaShabbatToc(String title) => [
      {'reference': '$title פרק א', 'segment': 1, 'level': 1},
      {'reference': '$title פרק א משנה א', 'segment': 1, 'level': 2},
      {'reference': '$title פרק א משנה ב', 'segment': 2, 'level': 2},
    ];

    test('שבת בלבד — משנה (orderIndex נמוך) עולה לפני גמרא', () async {
      final repo = buildTwoBookRepo(
        talmudToc: talmudShabbatToc,
        mishnaToc: mishnaShabbatToc,
      );

      final results = await repo.findRefs('שבת');
      expect(results, isNotEmpty);

      final mishnaIdx = results.indexWhere((r) => r.title.contains('משנה'));
      final talmudIdx = results.indexWhere((r) => !r.title.contains('משנה'));

      expect(mishnaIdx, isNot(-1), reason: 'משנה חייבת להופיע');
      expect(talmudIdx, isNot(-1), reason: 'גמרא חייבת להופיע');
      expect(
        mishnaIdx,
        lessThan(talmudIdx),
        reason: '"שבת" בלבד: משנה (orderIndex נמוך) לפני גמרא',
      );
    });

    test('שבת עא ב — גמרא (יש "דף") עולה לפני משנה', () async {
      final repo = buildTwoBookRepo(
        talmudToc: talmudShabbatToc,
        mishnaToc: mishnaShabbatToc,
      );

      final results = await repo.findRefs('שבת עא ב');
      expect(results, isNotEmpty);

      // הגמרא מחזירה "דף עא עמוד ב"; המשנה לא מחזירה תוצאה עבור "עא ב"
      // → הגמרא חייבת להיות ראשונה
      final first = results.first;
      expect(
        first.reference.contains('דף'),
        isTrue,
        reason: '"שבת עא ב" — ציון גמרא: התוצאה הראשונה חייבת להכיל "דף"',
      );
    });

    test('"בראשית א ב" — לא מזוהה כגמרא (penultimate תו בודד)', () async {
      // הוריסטיקה: penultimate = "א" (1 תו) → לא ציון גמרא → citationMatch ניטרלי
      // → "תנ"ך" עם orderIndex נמוך יותר צריך לעלות ראשון
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית') {
            return [
              _hit(
                bookId: 1,
                title: 'ספר בראשית',
                normalizedTitle: 'ספר בראשית',
                matchRank: 1,
                orderIndex: 100.0, // תנ"ך — קדום
              ),
              _hit(
                bookId: 2,
                title: 'בראשית רבה',
                normalizedTitle: 'בראשית רבה',
                matchRank: 1,
                orderIndex: 5000.0, // מדרש — מאוחר יותר
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async {
          if (id == 1) {
            final all = <Map<String, dynamic>>[
              {'reference': '$title פרק א', 'segment': 0, 'level': 1},
              {'reference': '$title פרק א פסוק א', 'segment': 0, 'level': 2},
              {'reference': '$title פרק א פסוק ב', 'segment': 1, 'level': 2},
            ];
            if (queryTokens == null || queryTokens.isEmpty) return all;
            return _filterTocHierarchically(all, queryTokens, title);
          }
          // לכתובת במדרש יש "דף": אילו "א ב" זוהה כציון גמרא, היא הייתה עוקפת
          // את התנ"ך שאין בו "דף" בכתובת.
          final all = <Map<String, dynamic>>[
            {'reference': '$title פרשה א', 'segment': 0, 'level': 1},
            {'reference': '$title פרשה א דף ב', 'segment': 1, 'level': 2},
          ];
          if (queryTokens == null || queryTokens.isEmpty) return all;
          return _filterTocHierarchically(all, queryTokens, title);
        },
      );

      final results = await repo.findRefs('בראשית א ב');
      expect(results, isNotEmpty);
      // ללא ציון גמרא — citationMatch ניטרלי לכל → orderIndex מכריע
      // ספר בראשית (100) לפני בראשית רבה (5000)
      final tanachIdx = results.indexWhere((r) => r.title == 'ספר בראשית');
      final midrashIdx = results.indexWhere((r) => r.title == 'בראשית רבה');
      expect(tanachIdx, isNonNegative, reason: 'תוצאת התנ"ך חייבת להופיע');
      expect(midrashIdx, isNonNegative, reason: 'תוצאת המדרש חייבת להופיע');
      expect(
        tanachIdx,
        lessThan(midrashIdx),
        reason: '"בראשית א ב" לא מוכר כגמרא — תנ"ך (orderIndex 100) לפני מדרש (5000)',
      );
    });

    test('orderIndex מבטיח סדר דורות כש-citationMatch שווה', () async {
      // שני ספרים ל"שבת", שניהם ללא TOC match (remainingTokens ריק)
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'שבת') {
            return [
              _hit(
                bookId: 1,
                title: 'אחרונים שבת',
                normalizedTitle: 'אחרונים שבת',
                matchRank: 1,
                orderIndex: 8000.0,
              ),
              _hit(
                bookId: 2,
                title: 'ראשונים שבת',
                normalizedTitle: 'ראשונים שבת',
                matchRank: 1,
                orderIndex: 4000.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      final results = await repo.findRefs('שבת');
      final titles = results.map((r) => r.title).toList();

      final rishonimIdx = titles.indexWhere((t) => t.contains('ראשונים'));
      final acharonimIdx = titles.indexWhere((t) => t.contains('אחרונים'));

      expect(
        rishonimIdx,
        lessThan(acharonimIdx),
        reason: 'ראשונים (orderIndex 4000) לפני אחרונים (orderIndex 8000)',
      );
    });

    test(
      'ספרי יסוד עולים מעל מפרשים גם כש-orderIndex של מפרש נמוך יותר',
      () async {
        // התרחיש: שאילתה "שבת יג". בספרייה יש:
        //   - "משנה שבת" (tier 2 — יסוד), orderIndex גבוה (יחסית).
        //   - "פירוש המגן על שבת" (מפרש, tier=null), orderIndex נמוך.
        // לפני התיקון של "ספרי יסוד" — המפרש היה דוחק את המשנה כי orderIndex
        // נבדק לפני tocLevel. עכשיו — tier 2 מנצח כל מי שאינו יסוד, ללא תלות
        // ב-orderIndex.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'שבת') {
              return [
                _hit(
                  bookId: 1,
                  title: 'משנה שבת',
                  normalizedTitle: 'משנה שבת',
                  matchRank: 1,
                  orderIndex: 5000.0, // אחרי המפרש בספרייה
                ),
                _hit(
                  bookId: 2,
                  title: 'פירוש המגן על שבת',
                  normalizedTitle: 'פירוש המגן על שבת',
                  matchRank: 1,
                  orderIndex: 1000.0, // לפני המשנה בספרייה
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (id, title, {queryTokens}) async => [
            {'reference': '$title פרק יג', 'segment': 13, 'level': 2},
          ],
          getCategoryPathSync: (bookId) {
            if (bookId == 1) return 'משנה, סדר מועד'; // tier 2
            if (bookId == 2) {
              return 'תלמוד בבלי, ראשונים, המגן, סדר מועד'; // null
            }
            return null;
          },
        );

        final results = await repo.findRefs('שבת יג');
        expect(results, isNotEmpty);

        final mishnaIdx = results.indexWhere((r) => r.title == 'משנה שבת');
        final commentaryIdx = results.indexWhere(
          (r) => r.title == 'פירוש המגן על שבת',
        );

        expect(mishnaIdx, isNot(-1), reason: 'משנה שבת חייבת להופיע');
        expect(commentaryIdx, isNot(-1), reason: 'הפירוש חייב להופיע');
        expect(
          mishnaIdx,
          lessThan(commentaryIdx),
          reason:
              'tier 2 (משנה) קודם ל-tier=null (פירוש), ללא תלות ב-orderIndex',
        );
      },
    );

    test(
      '"שבת יג" — סדר ה-tiers: בבלי (3) → משנה (2) → ירושלמי (4) → רמב"ם (8)',
      () async {
        // מספר בודד אחרי שם מסכת הוא לרוב דף (#3229), לכן הבבלי לפני המשנה.
        // ה-orderIndex לכולם זהה (5000) כדי לוודא שה-tier הוא המכריע ולא ה-sort.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'שבת') {
              return [
                _hit(
                  bookId: 1,
                  title: 'משנה שבת',
                  normalizedTitle: 'משנה שבת',
                  matchRank: 1,
                  orderIndex: 5000.0,
                ),
                _hit(
                  bookId: 2,
                  title: 'שבת',
                  normalizedTitle: 'שבת',
                  matchRank: 0,
                  orderIndex: 5000.0,
                ),
                _hit(
                  bookId: 3,
                  title: 'ירושלמי שבת',
                  normalizedTitle: 'ירושלמי שבת',
                  matchRank: 1,
                  orderIndex: 5000.0,
                ),
                _hit(
                  bookId: 4,
                  title: 'משנה תורה, הלכות שבת',
                  normalizedTitle: 'משנה תורה, הלכות שבת',
                  matchRank: 1,
                  orderIndex: 5000.0,
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (id, title, {queryTokens}) async => [
            {
              'reference': id == 2 ? '$title דף יג.' : '$title פרק יג',
              'segment': 13,
              'level': 2,
            },
          ],
          getCategoryPathSync: (bookId) {
            switch (bookId) {
              case 1:
                return 'משנה, סדר מועד'; // tier 2
              case 2:
                return 'תלמוד בבלי, סדר מועד'; // tier 3
              case 3:
                return 'תלמוד ירושלמי, סדר מועד'; // tier 4
              case 4:
                return 'הלכה, משנה תורה, ספר זמנים'; // tier 8
              default:
                return null;
            }
          },
        );

        final results = await repo.findRefs('שבת יג');

        // איתור המופע הראשון של כל ספר. בכל בודק ש-tier קודם בא לפני tier
        // מאוחר יותר.
        final mishnaIdx = results.indexWhere((r) => r.title == 'משנה שבת');
        final bavliIdx = results.indexWhere((r) => r.title == 'שבת');
        final yerushalmiIdx = results.indexWhere(
          (r) => r.title == 'ירושלמי שבת',
        );
        final rambamIdx = results.indexWhere(
          (r) => r.title == 'משנה תורה, הלכות שבת',
        );

        expect(
          [mishnaIdx, bavliIdx, yerushalmiIdx, rambamIdx],
          everyElement(isNot(-1)),
          reason: 'כל ארבעת הספרים חייבים להופיע ב-20 התוצאות הראשונות',
        );
        expect(
          bavliIdx,
          lessThan(mishnaIdx),
          reason: 'מספר בודד: tier 3 (בבלי) לפני tier 2 (משנה)',
        );
        expect(
          mishnaIdx,
          lessThan(yerushalmiIdx),
          reason: 'tier 2 (משנה) לפני tier 4 (ירושלמי)',
        );
        expect(
          yerushalmiIdx,
          lessThan(rambamIdx),
          reason: 'tier 4 (ירושלמי) לפני tier 8 (רמב"ם)',
        );
      },
    );

    test('מפרשים ממוינים בסדר הדורות גם כש-orderIndex הפוך', () async {
      // אחרון עם orderIndex נמוך מול ראשון עם orderIndex גבוה — הדור מנצח.
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'שבת') {
            return [
              _hit(
                bookId: 1,
                title: 'פני יהושע על שבת',
                normalizedTitle: 'פני יהושע על שבת',
                matchRank: 2,
                orderIndex: 1000.0,
              ),
              _hit(
                bookId: 2,
                title: 'חידושי הרמב"ן על שבת',
                normalizedTitle: 'חידושי הרמבן על שבת',
                matchRank: 2,
                orderIndex: 8000.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async => [
          {'reference': '$title דף יג', 'segment': 13, 'level': 2},
        ],
        getCategoryPathSync: (bookId) {
          if (bookId == 1) return 'תלמוד בבלי, מפרשים, אחרונים, סדר מועד';
          if (bookId == 2) return 'תלמוד בבלי, מפרשים, ראשונים, סדר מועד';
          return null;
        },
      );

      final results = await repo.findRefs('שבת יג');
      final rishonIdx = results.indexWhere((r) => r.title.contains('הרמב"ן'));
      final acharonIdx = results.indexWhere(
        (r) => r.title.contains('פני יהושע'),
      );

      expect(rishonIdx, isNot(-1), reason: 'הראשון חייב להופיע');
      expect(acharonIdx, isNot(-1), reason: 'האחרון חייב להופיע');
      expect(
        rishonIdx,
        lessThan(acharonIdx),
        reason: 'ראשונים לפני אחרונים גם כשה-orderIndex שלהם גבוה יותר',
      );
    });

    test('ספר אישי עם bookId מתנגש אינו יורש דור של ספר רשמי', () async {
      // bookId=1 הוא "ראשונים" ב-DB הרשמי; לספר האישי אותו מזהה ב-namespace
      // נפרד — אסור שיסווג כראשונים ויקדים את המפרש האחרון הרשמי.
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'שבת') {
            return [
              _hit(
                bookId: 2,
                title: 'שבת אחרונים',
                normalizedTitle: 'שבת אחרונים',
                matchRank: 1,
                orderIndex: 5000.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async => const [],
        getAllUserBooks: () async => [
          (
            id: 1,
            title: 'שבת אישית',
            filePath: 'c:/books/personal.txt',
            fileType: 'txt',
            orderIndex: 1.0,
            folderTitles: const <String>[],
          ),
        ],
        getCategoryPathSync: (bookId) {
          if (bookId == 1) return 'תלמוד בבלי, מפרשים, ראשונים, סדר מועד';
          if (bookId == 2) return 'תלמוד בבלי, מפרשים, אחרונים, סדר מועד';
          return null;
        },
      );

      final results = await repo.findRefs('שבת', includePersonalBooks: true);
      final officialIdx = results.indexWhere((r) => r.title == 'שבת אחרונים');
      final personalIdx = results.indexWhere((r) => r.title == 'שבת אישית');

      expect(officialIdx, isNot(-1), reason: 'הספר הרשמי חייב להופיע');
      expect(personalIdx, isNot(-1), reason: 'הספר האישי חייב להופיע');
      expect(
        officialIdx,
        lessThan(personalIdx),
        reason: 'הספר האישי (ללא דור) אחרי האחרון הרשמי — לא יורש "ראשונים"',
      );
    });

    test('עמוד א ("כג.") לפני עמוד ב ("כג:") גם כשה-DB מחזיר הפוך', () async {
      // שני העמודים חולקים מפתח-רלוונטיות ואורך reference זהים — בלי שובר-שוויון
      // לפי segment, המיון הלא-יציב עלול להציג "כג:" לפני "כג.".
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'שבת') {
            return [
              _hit(
                bookId: 10,
                title: 'שבת',
                normalizedTitle: 'שבת',
                matchRank: 0,
                orderIndex: 3000.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async => [
          {'reference': '$title דף כג:', 'segment': 235, 'level': 2},
          {'reference': '$title דף כג.', 'segment': 230, 'level': 2},
        ],
      );

      final results = await repo.findRefs('שבת כג');
      final alefIdx = results.indexWhere((r) => r.reference.endsWith('כג.'));
      final betIdx = results.indexWhere((r) => r.reference.endsWith('כג:'));

      expect(alefIdx, isNot(-1), reason: 'עמוד א חייב להופיע');
      expect(betIdx, isNot(-1), reason: 'עמוד ב חייב להופיע');
      expect(
        alefIdx,
        lessThan(betIdx),
        reason: 'עמוד א (segment נמוך) לפני עמוד ב, ללא תלות בסדר מה-DB',
      );
    });
  });

  // ─── contains-only לרב-מילים — מקובל כ-secondary ─────────────────────────────

  group('FindRef — contains-only לרב-מילים מתקבל כ-secondary', () {
    test(
      'hit עם matchRank=2 שטוקני השאילתה רצופים בכותרת — מתקבל ומופיע',
      () async {
        // התרחיש המקורי שהבעיה תוקנה אליו: "פני יהושע על בבא קמא" כשמחפשים
        // "בבא קמא". טוקני "בבא קמא" מופיעים רצופים בכותרת (במיקום פנימי) →
        // צריך להופיע בתוצאות גם אם הוא היחיד הזמין.
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'אור החיים') {
              return [
                _hit(
                  bookId: 1,
                  title: 'ספר אור החיים על התורה',
                  normalizedTitle: 'ספר אור החיים על התורה',
                  matchRank: 2,
                  orderIndex: 5.0,
                ),
              ];
            }
            if (query == 'אור') {
              return [_hit(bookId: 2, title: 'אור', orderIndex: 1.0)];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        );

        final results = await repo.findRefs('אור החיים');

        // הטוקנים "אור" ו"החיים" רצופים בכותרת "ספר אור החיים על התורה" (במיקום 1-2)
        // → ה-hit מתקבל כ-secondary. המשתמש ביקש שלפחות יופיע, גם אם לא ראשון.
        expect(
          results.any((r) => r.title == 'ספר אור החיים על התורה'),
          isTrue,
          reason: 'matchRank=2 עם טוקנים רצופים בכותרת חייב להופיע',
        );
      },
    );

    test('hit עם matchRank=2 שטוקני השאילתה לא רצופים — נדחה', () async {
      // הגנה: "בראשית פסוק א" שמחפשים "בראשית א" — אם הטוקנים לא רצופים
      // בכותרת המנורמלת, נדחה גם אם t.contains(q) ב-DB (לדוגמה אם בעתיד
      // נורמליזציה תוסיף רווחים שונים).
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית א') {
            return [
              _hit(
                bookId: 1,
                title: 'בראשית פסוק א',
                normalizedTitle: 'בראשית פסוק א',
                matchRank: 2,
                orderIndex: 5.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      );

      final results = await repo.findRefs('בראשית א');

      expect(
        results.any((r) => r.title == 'בראשית פסוק א'),
        isFalse,
        reason: '"בראשית" ו"א" לא רצופים בכותרת ("פסוק" באמצע) → נדחה',
      );
    });
  });

  // ─── FS PDF (bookId=-1) ──────────────────────────────────────────────────────
}
