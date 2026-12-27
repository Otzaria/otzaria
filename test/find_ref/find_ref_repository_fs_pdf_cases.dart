part of 'find_ref_repository_test.dart';

void _fsPdfTests() {
  group('FindRef — FS PDF (bookId=-1)', () {
    // ספר PDF עם כותרת דו-מילית "ספר אטלס" כדי שניתן לקבל remainingTokens ריק.
    // שאילתה "ספר אטלס" → שתי המילים נצרכות ע"י הכותרת → remainingTokens=[].
    // שאילתה "ספר אטלס פרק" → remainingTokens=['פרק'].

    // outline entries: (normalizedTitle, originalTitle, pageNumber)
    final outline = [
      ('פרק א', 'פרק א', 10),
      ('פרק ב', 'פרק ב', 20),
      ('פרק ג', 'פרק ג', 30),
    ];

    FindRefRepository buildPdfRepo({
      List<(String, String, int)> Function(String)? outlineBuilder,
    }) => FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) {
        if (query == 'ספר אטלס') {
          return [
            _hit(
              bookId: -1,
              title: 'ספר אטלס',
              normalizedTitle: 'ספר אטלס',
              fileType: 'pdf',
              filePath: '/books/atlas.pdf',
            ),
          ];
        }
        return const <ReferenceBookHit>[];
      },
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      getPdfOutlineEntries: outlineBuilder == null
          ? null
          : (path) async => outlineBuilder(path),
      getCategoryPath: (_) async => '',
    );

    test(
      'remainingTokens ריק — מחזיר רק כותרת הספר (ללא ערכי outline)',
      () async {
        // כשהמשתמש הקליד רק את שם הספר אנו לא רוצים להציף את התוצאות בערכי
        // outline (בעיקר ב-PDFs של גמרא ששומרים entry לכל דף). סימטרי למסלול
        // של מילה אחת.
        var outlineBuilderCalled = false;
        final repo = buildPdfRepo(
          outlineBuilder: (_) {
            outlineBuilderCalled = true;
            return outline;
          },
        );

        // "ספר אטלס" → שתי המילים ב-title → remainingTokens=[]
        final results = await repo.findRefs('ספר אטלס');
        final refs = results.map((r) => r.reference).toList();

        expect(
          refs,
          equals(['ספר אטלס']),
          reason: 'רק כותרת ה-PDF, ללא דפים/פרקים מה-outline',
        );
        expect(
          outlineBuilderCalled,
          isFalse,
          reason:
              'אין צורך לטעון את ה-outline כשהשאילתה כיסתה את כל '
              'כותרת הספר',
        );
      },
    );

    test('remainingTokens לא ריק — מסנן פרקים לא תואמים', () async {
      // "ספר אטלס ב" → remainingTokens=['ב'] → רק "פרק ב" תואם
      final repo = buildPdfRepo(outlineBuilder: (_) => outline);

      final results = await repo.findRefs('ספר אטלס ב');
      final refs = results.map((r) => r.reference).toList();

      expect(
        refs,
        contains('ספר אטלס פרק ב'),
        reason: '"פרק ב" תואם ל-remainingToken "ב"',
      );
      expect(
        refs.any((r) => r.contains('פרק א') || r.contains('פרק ג')),
        isFalse,
        reason: 'פרק א ו-פרק ג לא מכילים את הטוקן "ב"',
      );
    });

    test('שם פרק סודר ב-PDF תואם לכותרת שהוקלדה', () async {
      final repo = buildPdfRepo(
        outlineBuilder: (_) => [
          ('פרק ב', 'פרק ב', 20),
          ('פרק שני', 'פרק שני', 35),
        ],
      );

      final refs = (await repo.findRefs('ספר אטלס פרק שני')).map(
        (r) => r.reference,
      );
      expect(refs, ['ספר אטלס פרק שני']);
    });

    test('outline ריק + remainingTokens ריק — מחזיר כותרת בלבד', () async {
      final repo = buildPdfRepo(outlineBuilder: (_) => []);

      final results = await repo.findRefs('ספר אטלס');
      expect(results, hasLength(1));
      expect(results.single.reference, equals('ספר אטלס'));
    });

    test(
      'PDF גמרא: "כריתות ב" מחזיר רק דף ב — לא את צד ע"ב של כל דף',
      () async {
        // outline של מסכת ב-PDF: כל דף מסומן ב-"." (ע"א) / ":" (ע"ב). הרכיב
        // הראשון מנורמל בדיוק כמו בייצור (getPdfOutlineEntries).
        const rawDapim = ['דף ב.', 'דף ב:', 'דף ג:', 'דף י:', 'דף כ:'];
        final dafOutline = [
          for (var i = 0; i < rawDapim.length; i++)
            (normalizeForFindRefMatch(rawDapim[i]), rawDapim[i], (i + 2) * 2),
        ];

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'כריתות') {
              return [
                _hit(
                  bookId: -1,
                  title: 'כריתות',
                  fileType: 'pdf',
                  filePath: '/books/keritot.pdf',
                ),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
          getPdfOutlineEntries: (_) async => dafOutline,
          getCategoryPath: (_) async => '',
        );

        final refs = (await repo.findRefs('כריתות ב')).map((r) => r.reference);

        expect(refs, containsAll(['כריתות דף ב.', 'כריתות דף ב:']));
        expect(
          refs.any((r) => r.contains('דף ג') || r.contains('דף י')),
          isFalse,
          reason: 'סימון צד ע"ב (":") של דפים אחרים לא נחשב התאמה ל-"ב"',
        );
      },
    );

    test(
      'טוקן ראשון רחב: הספר המכוון עמוק ברשימה נכנס לתוך תקרת ה-TOC',
      () async {
        // "ראש בבא בתרא" אינו אקרוניום → נפילה לטוקן "ראש" שתופס הרבה ספרים.
        // הספר הנכון (מכיל "בבא בתרא") מודגם במקום 55 — מעבר לתקרת 50 החיפושים.
        // מיון-העדיפות לפי כיסוי-כותרת מעלה אותו לראש כדי שייבדק בכלל.
        final hits = <ReferenceBookHit>[
          for (var i = 0; i < 60; i++)
            if (i == 55)
              _hit(
                bookId: 2047,
                title: 'פסקי הרא"ש על בבא בתרא',
                normalizedTitle: 'פסקי הראש על בבא בתרא',
                matchRank: 2,
              )
            else
              _hit(
                bookId: 3000 + i,
                title: 'ראש דוד $i',
                normalizedTitle: 'ראש דוד $i',
                matchRank: 2,
              ),
        ];

        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) =>
              query == 'ראש' ? hits : const <ReferenceBookHit>[],
          getTocEntriesForReference: (bookId, title, {queryTokens}) async =>
              bookId == 2047
              ? [
                  {
                    'reference': 'פסקי הרא"ש על בבא בתרא פרק ה הלכה ג',
                    'segment': 100,
                    'level': 2,
                    'dbLineId': 1,
                  },
                ]
              : const <Map<String, dynamic>>[],
          getCategoryPath: (_) async => '',
          getCategoryPathSync: (_) => null,
        );

        final refs = (await repo.findRefs(
          'ראש בבא בתרא ה ג',
        )).map((r) => r.reference);

        expect(
          refs,
          contains('פסקי הרא"ש על בבא בתרא פרק ה הלכה ג'),
          reason: 'ללא מיון-העדיפות הספר במקום 55 נחתך ע"י תקרת maxTocLookups',
        );
      },
    );

    group('מכסת תוכן עניינים בחיבורים רבי כרכים', () {
      const requestedBook = 5807;
      var works = <int, CollectiveWork>{};
      setUp(() => works = {});

      FindRefRepository repository(
        List<ReferenceBookHit> hits, {
        required String titleQuery,
        required List<int> requests,
        Future<Map<int, CollectiveWork>> Function()? loadWorks,
      }) {
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          loadCollectiveWorks: loadWorks ?? () async => works,
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) =>
              query == titleQuery ? hits : const <ReferenceBookHit>[],
          getTocEntriesForReference: (bookId, title, {queryTokens}) async {
            requests.add(bookId);
            final withAmud = listEquals(queryTokens, ['קל', 'א']);
            return [
              if (bookId == requestedBook || (withAmud && bookId == 3000))
                {
                  'reference': '$title סימן קל',
                  'segment': 100,
                  'level': 1,
                  'dbLineId': 1,
                  if (withAmud) 'partialMatch': true,
                },
            ];
          },
          getCategoryPath: (_) async => '',
          getCategoryPathSync: (_) => null,
        );
        addTearDown(repo.dispose);
        return repo;
      }

      void seedWorks(
        List<ReferenceBookHit> hits, {
        required String collective,
        required String requestedCollective,
        String requestedAuthor = 'רבי עקיבא איגר',
        int requestedSource = 1,
      }) {
        works = {
          for (final hit in hits)
            if (hit.bookId != requestedBook || requestedCollective.isNotEmpty)
              hit.bookId: hit.bookId == requestedBook
                  ? (
                      title: requestedCollective,
                      authorIds: requestedAuthor,
                      sourceId: requestedSource,
                    )
                  : (
                      title: collective,
                      authorIds: 'רבי עקיבא איגר',
                      sourceId: 1,
                    ),
        };
      }

      test('משאיר מקום לתשובות בלי להגדיל את המכסה (#6733)', () async {
        final hits = [
          for (var i = 0; i < 60; i++)
            _hit(
              bookId: 3000 + i,
              title: 'חידושי רבי עקיבא איגר על מסכת $i',
              matchRank: 2,
            ),
          _hit(
            bookId: requestedBook,
            title: 'תשובות רבי עקיבא איגר',
            matchRank: 2,
          ),
        ];
        seedWorks(
          hits,
          collective: 'חידושי רבי עקיבא איגר',
          requestedCollective: '',
        );
        final requests = <int>[];
        final repo = repository(
          hits,
          titleQuery: 'עקיבא איגר',
          requests: requests,
        );
        final refs = await repo.findRefs('עקיבא איגר קל');

        expect(
          refs.map((r) => r.reference),
          contains('תשובות רבי עקיבא איגר סימן קל'),
        );
        expect(requests, hasLength(50));
        expect(requests.where((id) => id >= 3050 && id < 3060), isEmpty);

        requests.clear();
        await repo.findRefs('עקיבא איגר דף קל');
        expect(requests, hasLength(50));
        expect(requests, isNot(contains(requestedBook)));

        requests.clear();
        final partialRefs = await repo.findRefs('עקיבא איגר קל א');
        expect(requests, hasLength(50));
        expect(requests, contains(requestedBook));
        expect(partialRefs.map((r) => r.bookId), [3000]);
        expect(partialRefs.single.isPartialTocMatch, isTrue);
      });

      for (final (collective, author, source) in [
        ('ביאור קצר', 'רבי עקיבא איגר', 1),
        ('ביאור', 'מחבר אחר', 1),
        ('ביאור', 'רבי עקיבא איגר', 2),
      ]) {
        test(
          'מבדיל בין חיבורים בעלי תחילית זהה עם $collective מאת $author, מקור $source',
          () async {
            final hits = [
              for (var i = 0; i < 50; i++)
                _hit(bookId: 3000 + i, title: 'ביאור על ספר $i', matchRank: 1),
              _hit(
                bookId: requestedBook,
                title: 'ביאור על ספר נוסף',
                matchRank: 1,
              ),
            ];
            seedWorks(
              hits,
              collective: 'ביאור',
              requestedCollective: collective,
              requestedAuthor: author,
              requestedSource: source,
            );
            final requests = <int>[];
            final repo = repository(
              hits,
              titleQuery: 'ביאור',
              requests: requests,
            );

            expect(await repo.findRefs('ביאור קל'), isNotEmpty);
            expect(requests, hasLength(50));
            expect(requests, contains(requestedBook));
          },
        );
      }

      test('מילה אחת משם החיבור משאירה מקום לתשובות (#7037)', () async {
        final hits = [
          for (var i = 0; i < 60; i++)
            _hit(
              bookId: 3000 + i,
              title: 'תוספות רבי עקיבא איגר על משנה $i',
              matchRank: 2,
            ),
          _hit(
            bookId: requestedBook,
            title: 'תשובות רבי עקיבא איגר',
            matchRank: 2,
          ),
        ];
        seedWorks(
          hits,
          collective: 'תוספות רבי עקיבא איגר',
          requestedCollective: '',
        );
        final requests = <int>[];
        final repo = repository(hits, titleQuery: 'איגר', requests: requests);

        final refs = await repo.findRefs('איגר קל');
        expect(
          refs.map((r) => r.reference),
          contains('תשובות רבי עקיבא איגר סימן קל'),
        );
        expect(requests, hasLength(50));
      });

      test('חיבור רב כרכים מפנה מקום לכל החיבורים שממתינים (#7495)', () async {
        const secondBook = 5801;
        const aliasBook = 7808;
        final hits = [
          for (var i = 0; i < 60; i++)
            _hit(
              bookId: 3000 + i,
              title: 'תוספות רבי עקיבא איגר על משנה $i',
              matchRank: 2,
            ),
          _hit(
            bookId: requestedBook,
            title: 'תשובות רבי עקיבא איגר',
            matchRank: 2,
          ),
          _hit(
            bookId: secondBook,
            title: 'תשובות רבי עקיבא איגר תניינא',
            matchRank: 2,
          ),
          _hit(
            bookId: aliasBook,
            title: 'חדושי רעא על תלמוד בבלי',
            matchRank: 5,
            matchedTerm: 'חידושי רבי עקיבא איגר על השס',
          ),
        ];
        seedWorks(
          hits,
          collective: 'תוספות רבי עקיבא איגר',
          requestedCollective: '',
        );
        works
          ..remove(secondBook)
          ..remove(aliasBook);
        final requests = <int>[];
        final repo = repository(hits, titleQuery: 'עקיבא', requests: requests);

        await repo.findRefs('עקיבא איגר קל');
        expect(requests, hasLength(50));
        expect(requests, containsAll([requestedBook, secondBook, aliasBook]));
      });

      test('מילה שממשיכה את שם הספר בכינוי אינה נשלחת לתוכן העניינים '
          '(#7495)', () async {
        final tocQueries = <int, List<String>?>{};
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          loadCollectiveWorks: () async => const {},
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) => [
            if (query == 'עקיבא')
              _hit(
                bookId: 7808,
                title: 'חדושי רעא על תלמוד בבלי',
                matchRank: 5,
                matchedTerm: 'חידושי רבי עקיבא איגר על השס',
              ),
          ],
          getTocEntriesForReference: (bookId, title, {queryTokens}) async {
            tocQueries[bookId] = queryTokens;
            return [
              if (listEquals(queryTokens, ['קל']))
                {
                  'reference': '$title חולין דף קל.',
                  'segment': 100,
                  'level': 2,
                  'dbLineId': 1,
                },
            ];
          },
          getCategoryPath: (_) async => '',
          getCategoryPathSync: (_) => null,
        );
        addTearDown(repo.dispose);

        final refs = await repo.findRefs('עקיבא איגר קל');
        expect(tocQueries[7808], ['קל']);
        expect(
          refs.map((r) => r.reference),
          contains('חדושי רעא על תלמוד בבלי חולין דף קל.'),
        );
      });

      test('מילת שם אחת מקבלת משבצת אחת מכל חיבור רב כרכים (#7495)', () async {
        const secondBook = 5801;
        final hits = [
          for (var i = 0; i < 50; i++)
            _hit(
              bookId: 3000 + i,
              title: 'תוספות רבי עקיבא איגר על משנה $i',
              matchRank: 2,
            ),
          _hit(
            bookId: requestedBook,
            title: 'תשובות רבי עקיבא איגר',
            matchRank: 2,
          ),
          _hit(
            bookId: secondBook,
            title: 'תשובות רבי עקיבא איגר תניינא',
            matchRank: 2,
          ),
        ];
        seedWorks(
          hits,
          collective: 'תוספות רבי עקיבא איגר',
          requestedCollective: '',
        );
        works.remove(secondBook);
        final requests = <int>[];
        final repo = repository(hits, titleQuery: 'רבי', requests: requests);

        await repo.findRefs('רבי קל');

        expect(requests, hasLength(50));
        expect(requests, containsAll([3048, requestedBook]));
        expect(requests, isNot(contains(secondBook)));
      });

      test(
        'כינוי מדויק קודם להכלה בכינוי גם בכיסוי של שתי מילים (#7495)',
        () async {
          final hits = [
            for (var i = 0; i < 50; i++)
              _hit(
                bookId: 3000 + i,
                title: 'תוספות רבי עקיבא איגר על משנה $i',
                matchRank: 2,
                isExactAlias: true,
              ),
            _hit(
              bookId: requestedBook,
              title: 'חדושי רעא על תלמוד בבלי',
              matchRank: 5,
              matchedTerm: 'חידושי רבי עקיבא איגר על השס',
            ),
          ];
          seedWorks(
            hits,
            collective: 'תוספות רבי עקיבא איגר',
            requestedCollective: '',
          );
          final requests = <int>[];
          final repo = repository(
            hits,
            titleQuery: 'עקיבא',
            requests: requests,
          );

          await repo.findRefs('עקיבא איגר קל');

          expect(requests, hasLength(50));
          expect(requests, isNot(contains(requestedBook)));
        },
      );

      test('מילה מחלקו של הכרך בלבד אינה מפנה מקום מכרכי החיבור', () async {
        final hits = [
          for (var i = 0; i < 60; i++)
            _hit(
              bookId: 3000 + i,
              title: 'חידושי פלוני על שבת חלק $i',
              matchRank: 2,
            ),
          _hit(bookId: requestedBook, title: 'שבת הארץ', matchRank: 2),
        ];
        seedWorks(hits, collective: 'חידושי פלוני', requestedCollective: '');
        final requests = <int>[];
        final repo = repository(hits, titleQuery: 'שבת', requests: requests);

        await repo.findRefs('שבת קל');
        expect(requests, hasLength(50));
        expect(requests, isNot(contains(requestedBook)));
      });

      test('כינוי מדויק משמר את עדיפותו על הכלה בתכנון TOC', () async {
        final hits = [
          for (var i = 0; i < 50; i++)
            _hit(
              bookId: 3000 + i,
              title: 'חידושי איגר על מסכת $i',
              matchRank: 2,
            ),
          _hit(
            bookId: requestedBook,
            title: 'תשובות פלוני',
            matchRank: 3,
            matchedTerm: 'איגר',
          ),
        ];
        seedWorks(hits, collective: 'איגר', requestedCollective: '');
        final requests = <int>[];
        final repo = repository(hits, titleQuery: 'איגר', requests: requests);

        final refs = await repo.findRefs('איגר קל');
        expect(refs.map((r) => r.reference), contains('תשובות פלוני סימן קל'));
        expect(requests, hasLength(50));
      });

      test('שגיאת קריאת זהויות החיבורים מתפשטת למנגנון השגיאות', () async {
        final failure = StateError('collective works load failed');
        final repo = repository(
          [
            for (var i = 0; i < 51; i++)
              _hit(bookId: i + 1, title: 'ספר חלק $i', matchRank: 1),
          ],
          titleQuery: 'ספר',
          requests: [],
          loadWorks: () async => throw failure,
        );

        await expectLater(repo.findRefs('ספר קל'), throwsA(same(failure)));
      });

      test('כמה זיהויים עם אותה בקשת TOC חולקים את התגובה', () async {
        final hit = _hit(
          bookId: requestedBook,
          title: 'תשובות פלוני',
          matchRank: 2,
        );
        final requests = <int>[];
        final repo = repository(
          [hit, hit],
          titleQuery: 'פלוני',
          requests: requests,
        );

        expect(await repo.findRefs('פלוני קל'), hasLength(1));
        expect(requests, [requestedBook]);
      });
    });

    test(
      'outline ריק + remainingTokens לא ריק — מחזיר ריק (כמו ספר DB ללא TOC match)',
      () async {
        final repo = buildPdfRepo(outlineBuilder: (_) => []);

        final results = await repo.findRefs('ספר אטלס פרק');
        expect(
          results,
          isEmpty,
          reason:
              'outline ריק ללא התאמה — כמו ספר DB שה-TOC שלו לא מחזיר תוצאות',
        );
      },
    );

    test('outline entries מקבלים tocLevel=2', () async {
      final repo = buildPdfRepo(outlineBuilder: (_) => outline);

      final results = await repo.findRefs('ספר אטלס פרק');
      final chapterResults = results
          .where((r) => r.reference != 'ספר אטלס')
          .toList();

      expect(chapterResults, hasLength(3), reason: 'שלושת פרקי ה-outline');
      expect(
        chapterResults.every((r) => r.tocLevel == 2),
        isTrue,
        reason: 'פרקי outline מטופלים כ-TOC רמה 2',
      );
    });

    test('שני FS PDFs בעלי אותה כותרת אך filePath שונה — שניהם שורדים '
        'את ה-dedupe (P2 רגרסיה)', () async {
      // לכל FS PDF יש bookId == -1. שני קבצים שונים מהדיסק יכולים לחלוק
      // כותרת (גרסאות שונות של אותו ספר), וההבדל היחיד ביניהם הוא ה-filePath.
      // dedupe ללא filePath היה מאחד אותם משרירותיות; ב-Dedupe הנוכחי
      // filePath נכלל למפתח רק כש-bookId == -1, כדי לשמור על האיחוד הנכון
      // של תוצאות DB עם filePath ידוע/ריק.
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'ספר אטלס') {
            return [
              _hit(
                bookId: -1,
                title: 'ספר אטלס',
                normalizedTitle: 'ספר אטלס',
                fileType: 'pdf',
                filePath: '/books/atlas-v1.pdf',
              ),
              _hit(
                bookId: -1,
                title: 'ספר אטלס',
                normalizedTitle: 'ספר אטלס',
                fileType: 'pdf',
                filePath: '/books/atlas-v2.pdf',
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        // outline ריק לשני הקבצים — נשארת רק תוצאה אחת לכל קובץ (הכותרת).
        getPdfOutlineEntries: (_) async => const [],
        getCategoryPath: (_) async => '',
      );

      final results = await repo.findRefs('ספר אטלס');

      // שתי תוצאות — אחת לכל קובץ — שתיהן עם אותו title אך filePath שונה.
      expect(
        results,
        hasLength(2),
        reason: 'שני קבצי PDF שונים לא יכולים להתאחד ע"י dedupe',
      );
      final filePaths = results.map((r) => r.filePath).toSet();
      expect(filePaths, equals({'/books/atlas-v1.pdf', '/books/atlas-v2.pdf'}));
    });
  });

  // ─── bookId ו-bookPath ───────────────────────────────────────────────────────
}
