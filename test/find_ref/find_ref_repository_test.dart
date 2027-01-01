import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/search/utils/foundational_book_classifier.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

part 'find_ref_repository_alt_toc_cases.dart';
part 'find_ref_repository_fs_pdf_cases.dart';
part 'find_ref_repository_ranking_cases.dart';

class MockDataRepository extends Mock implements DataRepository {}

/// מסנן TOC בצורה היררכית — מדמה את הלוגיקה של [SeforimRepository._searchTocHierarchically].
/// משמש את המוק ב-buildRepo כדי שיחזיר תוצאות מסוננות כמו ב-production.
List<Map<String, dynamic>> _filterTocHierarchically(
  List<Map<String, dynamic>> entries,
  List<String> queryTokens,
  String bookTitle,
) {
  if (entries.isEmpty || queryTokens.isEmpty) return entries;

  // מחשב את הטקסט העצמי של כל ערך (ללא הורים)
  List<String> ownTokensOf(Map<String, dynamic> entry) {
    final ref = entry['reference'] as String;
    final level = entry['level'] as int;
    String ownPart;
    if (level <= 1) {
      ownPart = ref.startsWith('$bookTitle ')
          ? ref.substring(bookTitle.length + 1)
          : ref;
    } else {
      final parent = entries.firstWhere(
        (e) =>
            (e['level'] as int) == level - 1 &&
            ref.startsWith('${e['reference'] as String} '),
        orElse: () => <String, dynamic>{'reference': bookTitle, 'level': 0},
      );
      final parentRef = parent['reference'] as String;
      ownPart = ref.startsWith('$parentRef ')
          ? ref.substring(parentRef.length + 1)
          : ref;
    }
    return ownPart.split(' ').where((t) => t.isNotEmpty).toList();
  }

  // כל הצאצאים (רקורסיבי)
  List<Map<String, dynamic>> allDescendants(
    List<Map<String, dynamic>> parents,
  ) {
    final result = <Map<String, dynamic>>[];
    for (final parent in parents) {
      final parentRef = parent['reference'] as String;
      final parentLevel = parent['level'] as int;
      final children = entries.where((e) {
        final eRef = e['reference'] as String;
        final eLevel = e['level'] as int;
        return eLevel == parentLevel + 1 && eRef.startsWith('$parentRef ');
      }).toList();
      result.addAll(children);
      result.addAll(allDescendants(children));
    }
    return result;
  }

  // מחזיר את הטוקן + טרנספוזיציה (כמו hebrewTokenAlternatives ב-text_manipulation)
  List<String> alts(String token) {
    if (token.length == 2) {
      final c0 = token.codeUnitAt(0);
      final c1 = token.codeUnitAt(1);
      if (c0 >= 0x05D0 &&
          c0 <= 0x05EA &&
          c1 >= 0x05D0 &&
          c1 <= 0x05EA &&
          c0 != c1) {
        return [token, '${token[1]}${token[0]}'];
      }
    }
    return [token];
  }

  var searchScope = entries.where((e) => (e['level'] as int) == 1).toList();
  var currentMatches = <Map<String, dynamic>>[];

  for (final token in queryTokens) {
    final tokenAlts = alts(token);
    final found = searchScope
        .where((e) => tokenAlts.any((alt) => ownTokensOf(e).contains(alt)))
        .toList();
    if (found.isEmpty) break;

    var minLevel = found.fold(
      (found.first['level'] as int),
      (m, e) => (e['level'] as int) < m ? (e['level'] as int) : m,
    );
    currentMatches = found
        .where((e) => (e['level'] as int) == minLevel)
        .toList();

    final children = currentMatches.expand((m) {
      final mRef = m['reference'] as String;
      final mLevel = m['level'] as int;
      return entries.where((e) {
        final eRef = e['reference'] as String;
        final eLevel = e['level'] as int;
        return eLevel == mLevel + 1 && eRef.startsWith('$mRef ');
      });
    }).toList();

    if (children.isNotEmpty) {
      final includeCurrentLevel = currentMatches.length > 1;
      searchScope = [
        if (includeCurrentLevel) ...currentMatches,
        ...children,
        ...allDescendants(children),
      ];
    } else {
      searchScope = currentMatches;
    }
  }

  return currentMatches;
}

/// בונה [ReferenceBookHit] עם defaults הגיוניים לקיצור הבדיקות.
ReferenceBookHit _hit({
  required int bookId,
  required String title,
  String? normalizedTitle,
  int matchRank = 0,
  String? matchedTerm,
  bool isExactAlias = false,
  double orderIndex = 0.0,
  String fileType = 'txt',
  String filePath = '',
}) => ReferenceBookHit(
  bookId: bookId,
  title: title,
  normalizedTitle: normalizedTitle ?? title,
  filePath: filePath,
  fileType: fileType,
  matchRank: matchRank,
  matchedTerm: matchedTerm,
  isExactAlias: isExactAlias,
  orderIndex: orderIndex,
);

void main() {
  test('כינוי מדויק קודם להתאמות מקורבות גם כשמופעלות תקרות התוצאות', () async {
    final repo = FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => [
        for (var i = 0; i < 25; i++)
          _hit(
            bookId: i + 1,
            title: 'סדר תפילה $i',
            matchRank: ReferenceBooksCache.fuzzyMatchRank,
            orderIndex: i.toDouble(),
          ),
        _hit(
          bookId: 100,
          title: 'ספר הכוונות',
          matchRank: 3,
          matchedTerm: 'תפלה',
          orderIndex: 100,
        ),
      ],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
    );

    final results = await repo.findRefs('תפלה');
    expect(results.first.bookId, 100);
    expect(results.map((result) => result.bookId), contains(100));
  });

  test(
    'issue #2136: שם בשגיאת כתיב מקדים את הספר ששמו זהה, כמו בכתיב הנכון',
    () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) => [
          _hit(
            bookId: 1,
            title: 'משנה עירובין',
            matchRank: ReferenceBooksCache.fuzzyMatchRank,
          ),
          _hit(
            bookId: 2,
            title: 'עירובין',
            matchRank: ReferenceBooksCache.fuzzyMatchRank,
          ),
        ],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getCategoryPathSync: (bookId) =>
            bookId == 1 ? 'משנה, סדר מועד' : 'תלמוד בבלי, סדר מועד',
      );

      final results = await repo.findRefs('עירובים');
      expect(results.first.bookId, 2);
    },
  );

  test('ספרי PDF מהדיסק נשארים נפרדים בדירוג לפי נתיב הקובץ', () async {
    final repo = FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => [
        _hit(
          bookId: -1,
          title: 'סדר תפילה',
          fileType: 'pdf',
          filePath: '/fuzzy.pdf',
          matchRank: ReferenceBooksCache.fuzzyMatchRank,
        ),
        _hit(
          bookId: -1,
          title: 'ספר הכוונות',
          fileType: 'pdf',
          filePath: '/alias.pdf',
          matchRank: 3,
          matchedTerm: 'תפלה',
          orderIndex: 100,
        ),
      ],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
    );

    final results = await repo.findRefs('תפלה');
    expect(results.first.filePath, '/alias.pdf');
  });

  test('כותרת global AltToc אינה יורשת דירוג מקורב משם הספר שלה', () async {
    final repo = FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => query == 'תפלה ב'
          ? [
              _hit(
                bookId: 1,
                title: 'סדר תפילה',
                matchRank: ReferenceBooksCache.fuzzyMatchRank,
              ),
              _hit(
                bookId: 2,
                title: 'ספר הכוונות',
                matchRank: 3,
                matchedTerm: query,
                orderIndex: 100,
              ),
            ]
          : const [],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      searchAltTocFlatEntries:
          (queryTokens, {maxRefTokens, occupied = const []}) async => [
            {
              'bookTitle': 'סדר תפילה',
              'reference': 'תפלה ב',
              'bookId': 1,
              'bookOrderIndex': 0,
              'segment': 4,
              'level': 2,
            },
          ],
    );

    final results = await repo.findRefs('תפלה ב');
    expect(results.first.isAltToc, isTrue);
    expect(results.first.bookId, 1);
  });

  test('תוצאת AltToc גלובלית נושאת את סוג הקובץ והנתיב של הספר', () async {
    BooksCache.instance.setBooksForTesting(const [
      BookCacheEntry(
        id: 1,
        title: 'סדר תפילה',
        filePath: 'אוצריא/סדר תפילה.docx',
        fileType: 'docx',
        categoryId: 7,
        orderIndex: 1,
      ),
    ]);
    addTearDown(BooksCache.instance.clear);

    Map<String, dynamic> row(int bookId) => {
      'bookTitle': 'סדר תפילה',
      'reference': 'תפלה ב',
      'bookId': bookId,
      'bookOrderIndex': 0,
      'segment': bookId,
      'level': 2,
    };
    final repo = FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => const [],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      searchAltTocFlatEntries:
          (queryTokens, {maxRefTokens, occupied = const []}) async => [
            row(1),
            row(2),
          ],
    );

    final results = {
      for (final r in await repo.findRefs('תפלה ב')) r.bookId: r,
    };
    expect(results[1]!.fileType, 'docx');
    expect(results[1]!.filePath, 'אוצריא/סדר תפילה.docx');
    expect(results[2]!.fileType, 'txt');
    expect(results[2]!.filePath, '');
  });

  test(
    'התאמת global AltToc במקטע אפס שורדת הסרת כפילות עם ספר מקורב',
    () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) => query == 'תפלה ב'
            ? [
                _hit(
                  bookId: 1,
                  title: 'סדר תפילה',
                  matchRank: ReferenceBooksCache.fuzzyMatchRank,
                ),
                _hit(
                  bookId: 2,
                  title: 'ספר הכוונות',
                  matchRank: 3,
                  matchedTerm: query,
                  orderIndex: 100,
                ),
              ]
            : const [],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        searchAltTocFlatEntries:
            (queryTokens, {maxRefTokens, occupied = const []}) async => [
              {
                'bookTitle': 'סדר תפילה',
                'reference': 'תפלה ב',
                'bookId': 1,
                'bookOrderIndex': 0,
                'segment': 0,
                'level': 0,
              },
            ],
      );

      final results = await repo.findRefs('תפלה ב');
      expect(results.first.bookId, 1);
    },
  );

  test(
    'שורת מקור אינה יורשת דירוג מקורב אך כינוי מדויק קודם לשם חלקי',
    () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) => query == 'תפלה'
            ? [
                _hit(
                  bookId: 1,
                  title: 'סדר תפילה',
                  matchRank: ReferenceBooksCache.fuzzyMatchRank,
                  orderIndex: 10,
                ),
                _hit(
                  bookId: 2,
                  title: 'ספר הכוונות',
                  matchRank: 3,
                  matchedTerm: query,
                  orderIndex: 100,
                ),
                _hit(
                  bookId: 3,
                  title: 'סדר תפילה אחר',
                  matchRank: ReferenceBooksCache.fuzzyMatchRank,
                ),
              ]
            : const [],
        getTocEntriesForReference: (id, title, {queryTokens}) async =>
            switch (id) {
              2 => [
                {'reference': 'ספר הכוונות לב', 'segment': 10, 'level': 2},
              ],
              3 => [
                {'reference': 'סדר תפילה אחר לב', 'segment': 7, 'level': 2},
              ],
              _ => const [],
            },
        resolveLineRefs: (bookIds, refKey) async => {
          1: (lineIndex: 5, lineId: 6, heRef: 'סדר תפילה לב, יא'),
        },
      );

      final results = await repo.findRefs('תפלה לב יא');
      expect(results.map((result) => result.bookId), [2, 1, 3]);
      expect(results[1].isSourceLine, isTrue);
    },
  );

  test(
    'FindRef: acronym + suffix token searches TOC without the acronym token',
    () async {
      final tocQueryTokensSeen = <List<String>?>[];

      final repository = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'משנב') {
            return [
              ReferenceBookHit(
                bookId: 1,
                title: 'משנה ברורה',
                normalizedTitle: 'משנה ברורה',
                filePath: '',
                fileType: 'txt',
                matchRank: 3, // acronym match
                matchedTerm: 'משנב',
                orderIndex: 0.0,
              ),
            ];
          }

          // Ensure second-word match doesn't short-circuit TOC.
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
          tocQueryTokensSeen.add(queryTokens);

          // Regression: for "משנב ב" we expect TOC queryTokens == ['ב']
          if (bookId == 1 &&
              bookTitle == 'משנה ברורה' &&
              listEquals(queryTokens, const ['ב'])) {
            return [
              {
                'reference': 'משנה ברורה סימן ב',
                'segment': 10,
                'level': 2,
              },
            ];
          }

          return const <Map<String, dynamic>>[];
        },
      );

      final results = await repository.findRefs('משנב ב');

      expect(
        tocQueryTokensSeen.any((t) => listEquals(t, const ['ב'])),
        isTrue,
        reason: 'TOC query should only include the suffix token',
      );
      expect(
        tocQueryTokensSeen.any((t) => (t ?? const []).contains('משנב')),
        isFalse,
        reason: 'Acronym token must not be sent to TOC filtering',
      );

      expect(results.map((r) => r.reference), contains('משנה ברורה סימן ב'));
    },
  );

  test(
    'FindRef: multi-word acronym ("שוע אוח") is matched as a phrase',
    () async {
      final tocQueryTokensSeen = <List<String>?>[];

      final repository = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          // Only the full phrase exists as an acronym in book_acronym.
          if (query == 'שוע אוח') {
            return [
              ReferenceBookHit(
                bookId: 2,
                title: 'שולחן ערוך אורח חיים',
                normalizedTitle: 'שולחן ערוך אורח חיים',
                filePath: '',
                fileType: 'txt',
                matchRank: 3, // acronym match
                matchedTerm: 'שוע אוח',
                orderIndex: 0.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
          tocQueryTokensSeen.add(queryTokens);

          if (bookId == 2 &&
              bookTitle == 'שולחן ערוך אורח חיים' &&
              listEquals(queryTokens, const ['יב'])) {
            return [
              {
                'reference': 'שולחן ערוך אורח חיים סימן יב',
                'segment': 12,
                'level': 2,
              },
            ];
          }

          return const <Map<String, dynamic>>[];
        },
      );

      final results = await repository.findRefs('שוע אוח יב');

      expect(
        tocQueryTokensSeen.any((t) => listEquals(t, const ['יב'])),
        isTrue,
        reason: 'TOC query should include only the suffix token',
      );
      expect(
        results.map((r) => r.reference),
        contains('שולחן ערוך אורח חיים סימן יב'),
      );
    },
  );

  test('FindRef: acronym *prefix* ("טור חושן" ⊂ acronym "טור חושן משפט") must not '
      'swallow the section token – TOC is searched for "חושן"', () async {
    // רגרסיה: "טור חושן" הוא תחילית של ראש-התיבות "טור חושן משפט" של הספר "טור",
    // ולכן הותאם ב-matchRank=4. בעבר הוא התקבל כ"שם הספר המלא" (rank>=3), בלע את
    // שתי המילים, והשאיר remaining ריק → חיפוש ה-TOC על "חושן" לא רץ כלל
    // ("טור חושן" החזיר את הספר ללא הסעיף, בעוד "טור משפט" עבד). כעת rank 4 נדחה,
    // נופלים ל-n=1 ("טור" rank 0), ו-remaining=["חושן"].
    final tocQueryTokensSeen = <List<String>?>[];

    final repository = FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) {
        if (query == 'טור חושן') {
          // התאמת ראש-תיבות *תחילית* בלבד (a.startsWith(q)) — לא ראש-תיבות שלם.
          return [
            _hit(
              bookId: 380,
              title: 'טור',
              normalizedTitle: 'טור',
              matchRank: 4,
              matchedTerm: 'טור חושן משפט',
            ),
          ];
        }
        if (query == 'טור') {
          return [_hit(bookId: 380, title: 'טור', matchRank: 0)];
        }
        // "חושן" — מופיע רק כ-contains בכותרות ארוכות, אף פעם לא rank 0,
        // כך ש-hasExactNextTokenMatch נשאר false.
        return const <ReferenceBookHit>[];
      },
      getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
        tocQueryTokensSeen.add(queryTokens);
        if (bookId == 380 && listEquals(queryTokens, const ['חושן'])) {
          return [
            {'reference': 'טור חושן משפט', 'segment': 5, 'level': 1},
          ];
        }
        return const <Map<String, dynamic>>[];
      },
    );

    final results = await repository.findRefs('טור חושן');

    expect(
      tocQueryTokensSeen.any((t) => listEquals(t, const ['חושן'])),
      isTrue,
      reason: 'TOC must be searched for the section token "חושן"',
    );
    expect(results.map((r) => r.reference), contains('טור חושן משפט'));
  });

  test(
    'FindRef: "בראשית א" finds Genesis first; mid-title commentary appears lower',
    () async {
      // matchRank=2 hits ("contains") הם "secondary" — מתקבלים אבל לא דוחקים
      // את ה-primary hits. ב-phrase n=2 רק "זוהר חי בראשית א" נמצא (matchRank=2)
      // → ה-loop ממשיך ל-n=1 ומוצא את "בראשית" כ-primary. שניהם נכללים בתוצאות
      // כאשר "בראשית" מקודם בדירוג.
      final repository = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית') {
            return [
              ReferenceBookHit(
                bookId: 1,
                title: 'בראשית',
                normalizedTitle: 'בראשית',
                filePath: '',
                fileType: 'txt',
                matchRank: 0, // exact
                orderIndex: 1.0,
              ),
            ];
          }
          if (query == 'בראשית א') {
            // Commentary books: "בראשית" is token 0 but "א" is NOT token 1 in their title.
            return [
              ReferenceBookHit(
                bookId: 99,
                title: 'זוהר חי בראשית א',
                normalizedTitle: 'זוהר חי בראשית א',
                filePath: '',
                fileType: 'txt',
                matchRank: 2, // contains-only
                orderIndex: 99.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
          if (bookId == 1) {
            return [
              {'reference': 'בראשית פרק א', 'segment': 10, 'level': 3},
            ];
          }
          return const <Map<String, dynamic>>[];
        },
      );

      final results = await repository.findRefs('בראשית א');
      final titles = results.map((r) => r.title).toList();

      expect(titles, contains('בראשית'), reason: 'Genesis must appear');
      expect(
        titles,
        contains('זוהר חי בראשית א'),
        reason:
            'mid-title contains hit חייב להופיע (secondary), כי המשתמש ביקש '
            'שיכלל בתוצאות גם אם בדירוג נמוך',
      );
      final genesisIdx = titles.indexOf('בראשית');
      final commentaryIdx = titles.indexOf('זוהר חי בראשית א');
      expect(
        genesisIdx,
        lessThan(commentaryIdx),
        reason: 'Genesis (primary) חייב להקדים את ה-mid-title (secondary)',
      );
    },
  );

  test(
    'FindRef: "בראשית א" finds a book whose second title-token starts with "א"',
    () async {
      // A book titled "בראשית אמר" starts with "בראשית" and its second token
      // "אמר" starts with "א" → the 2-token phrase query should select it.

      final repository = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית א') {
            return [
              ReferenceBookHit(
                bookId: 10,
                title: 'בראשית אמר',
                normalizedTitle: 'בראשית אמר',
                filePath: '',
                fileType: 'txt',
                matchRank: 1, // startsWith "בראשית א"
                orderIndex: 5.0,
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
          if (bookId == 10) {
            return [
              {'reference': 'בראשית אמר פסוק א', 'segment': 10, 'level': 2},
            ];
          }
          return const <Map<String, dynamic>>[];
        },
      );

      final results = await repository.findRefs('בראשית א');

      // "בראשית א" matches phrase "בראשית א" → should find "בראשית אמר" book
      expect(
        results.map((r) => r.title),
        contains('בראשית אמר'),
        reason:
            'Book whose second token starts with the query token must appear',
      );
    },
  );

  // ─── ספרי יסוד (foundational tier) ─────────────────────────────────────────

  group('FoundationalBookClassifier.classify — סיווג ספרי יסוד', () {
    // ה-categoryPath שמוזן ל-classifier הוא הפלט המדויק של
    // `BookDatabaseResolver.buildCategoryPath` — כלומר נתיב הקטגוריות מהשורש
    // ועד ולא כולל הספר עצמו.
    //
    // דוגמאות מ-seforim.db בפרודקשן:
    //   book "בראשית"           → cat 2="תורה"    → cat 1="תנ"ך"    → path = "תנ"ך, תורה"           (אורך 2)
    //   book "משנה שבת"         → cat 7="סדר מועד" → cat 5="משנה"    → path = "משנה, סדר מועד"       (אורך 2)
    //   book "שבת" (בבלי)       → cat 14="סדר מועד" → cat 12="תלמוד בבלי" → path = "תלמוד בבלי, סדר מועד" (אורך 2)
    //   book "משנה תורה, ה' שבת" → cat 48="ספר זמנים" → cat 44="משנה תורה" → cat 43="הלכה"
    //                                                                    → path = "הלכה, משנה תורה, ספר זמנים" (אורך 3)
    //
    // הכותרות והנתיבים בטסטים האלו תואמים בדיוק את מה שמיוצר בעת ריצה.

    test('תנ"ך: תורה/נביאים/כתובים → tier 1', () {
      expect(
        FoundationalBookClassifier.classify('תנ"ך, תורה', 'בראשית'),
        1,
      );
      expect(
        FoundationalBookClassifier.classify('תנ"ך, נביאים', 'יהושע'),
        1,
      );
      expect(
        FoundationalBookClassifier.classify('תנ"ך, כתובים', 'תהילים'),
        1,
      );
    });

    test('תנ״ך בגרשיים עבריים (כתיב ה-DB) → tier 1', () {
      expect(FoundationalBookClassifier.classify('תנ״ך, תורה', 'בראשית'), 1);
    });

    test('תנ"ך עם תת-קטגוריה של מפרשים → null', () {
      // "תנ"ך, ראשונים, רש"י, תורה" — פירוש רש"י, לא ספר יסוד.
      expect(
        FoundationalBookClassifier.classify(
          'תנ"ך, ראשונים, רש"י, תורה',
          'רש"י על בראשית',
        ),
        isNull,
      );
    });

    test('משנה: "סדר X" → tier 2', () {
      expect(
        FoundationalBookClassifier.classify(
          'משנה, סדר מועד',
          'משנה שבת',
        ),
        2,
      );
      expect(
        FoundationalBookClassifier.classify(
          'משנה, סדר זרעים',
          'משנה ברכות',
        ),
        2,
      );
    });

    test('משנה עם פירוש (ברטנורא, תוספות יו"ט) → null', () {
      // "משנה, ראשונים, ברטנורא, סדר מועד" — פירוש על המשנה, לא יסוד.
      expect(
        FoundationalBookClassifier.classify(
          'משנה, ראשונים, ברטנורא, סדר מועד',
          'ברטנורא על משנה שבת',
        ),
        isNull,
      );
      expect(
        FoundationalBookClassifier.classify(
          'משנה, אחרונים, תוספות יום טוב, סדר מועד',
          'תוספות יום טוב על משנה שבת',
        ),
        isNull,
      );
    });

    test('תלמוד בבלי: "סדר X" → tier 3', () {
      expect(
        FoundationalBookClassifier.classify(
          'תלמוד בבלי, סדר מועד',
          'שבת',
        ),
        3,
      );
    });

    test('תלמוד בבלי עם פירוש (רש"י, תוספות) → null', () {
      expect(
        FoundationalBookClassifier.classify(
          'תלמוד בבלי, ראשונים, רש"י, סדר מועד',
          'רש"י על שבת',
        ),
        isNull,
      );
    });

    test('תלמוד ירושלמי → tier 4', () {
      expect(
        FoundationalBookClassifier.classify(
          'תלמוד ירושלמי, סדר מועד',
          'ירושלמי שבת',
        ),
        4,
      );
    });

    test('תלמוד ירושלמי עם פירוש → null', () {
      expect(
        FoundationalBookClassifier.classify(
          'תלמוד ירושלמי, מפרשים, פני משה, סדר מועד',
          'פני משה על ירושלמי שבת',
        ),
        isNull,
      );
    });

    test('מדרשי הלכה: tier 5', () {
      expect(
        FoundationalBookClassifier.classify('מדרש, הלכה', 'ספרא'),
        5,
      );
      expect(
        FoundationalBookClassifier.classify(
          'מדרש, הלכה',
          'מכילתא דרבי ישמעאל',
        ),
        5,
      );
    });

    test('מדרשי אגדה: tier 6', () {
      expect(
        FoundationalBookClassifier.classify('מדרש, אגדה', 'מדרש תנחומא'),
        6,
      );
    });

    test('מדרש עם פירוש בכותרת → null', () {
      // "הערות בובר על מדרש משלי" — title-based filter כי הוא יושב באותה
      // קטגוריה ("מדרש, אגדה") כמו ספרי היסוד.
      expect(
        FoundationalBookClassifier.classify(
          'מדרש, אגדה',
          'הערות בובר על מדרש משלי',
        ),
        isNull,
      );
      expect(
        FoundationalBookClassifier.classify(
          'מדרש, הלכה',
          'הערות שוליים על מכילתא דרבי שמעון בן יוחאי',
        ),
        isNull,
      );
    });

    test('זוהר: ספרי היסוד → tier 7', () {
      expect(
        FoundationalBookClassifier.classify('קבלה, זהר', 'ספר הזהר'),
        7,
      );
      expect(
        FoundationalBookClassifier.classify('קבלה, זהר', 'תקוני הזהר'),
        7,
      );
      expect(
        FoundationalBookClassifier.classify('קבלה, זהר', 'זוהר חדש'),
        7,
      );
    });

    test('זוהר עם פירוש → null (כותרת לא ברשימה)', () {
      expect(
        FoundationalBookClassifier.classify(
          'קבלה, זהר',
          'הסולם על ספר הזהר',
        ),
        isNull,
      );
      expect(
        FoundationalBookClassifier.classify(
          'קבלה, זהר',
          'יהל אור על ספר הזהר',
        ),
        isNull,
      );
    });

    test('רמב"ם (משנה תורה): "ספר X" → tier 8', () {
      expect(
        FoundationalBookClassifier.classify(
          'הלכה, משנה תורה, ספר זמנים',
          'משנה תורה, הלכות שבת',
        ),
        8,
      );
      expect(
        FoundationalBookClassifier.classify(
          'הלכה, משנה תורה, הקדמה',
          'הקדמת הרמב"ם',
        ),
        8,
      );
    });

    test('רמב"ם עם פירוש (מפרשים, ראשונים) → null', () {
      expect(
        FoundationalBookClassifier.classify(
          'הלכה, משנה תורה, מפרשים, אבן האזל',
          'אבן האזל על משנה תורה',
        ),
        isNull,
      );
    });

    test('טור (בלי הסתעפויות) → tier 9', () {
      expect(FoundationalBookClassifier.classify('הלכה, טור', 'טור'), 9);
    });

    test('טור עם מפרשים → null', () {
      expect(
        FoundationalBookClassifier.classify(
          'הלכה, טור, מפרשים',
          'כפי אהרן על טור',
        ),
        isNull,
      );
    });

    test('שולחן ערוך → tier 10', () {
      expect(
        FoundationalBookClassifier.classify(
          'הלכה, שולחן ערוך',
          'שולחן ערוך, אורח חיים',
        ),
        10,
      );
    });

    test('שולחן ערוך הרב (קטגוריה נפרדת) → null (לא תיקני "שו"ע")', () {
      // "שולחן ערוך הרב" יושב תחת קטגוריה נפרדת, לא תחת "שולחן ערוך" עצמו.
      // הוא לא נכלל ב-tier 10.
      expect(
        FoundationalBookClassifier.classify(
          'הלכה, שולחן ערוך הרב',
          'שולחן ערוך הרב',
        ),
        isNull,
      );
    });

    test('שו"ע עם מפרשים (בית מאיר, מגן אברהם) → null', () {
      expect(
        FoundationalBookClassifier.classify(
          'הלכה, שולחן ערוך, מפרשים',
          'בית מאיר על שולחן ערוך',
        ),
        isNull,
      );
    });

    test('categoryPath ריק / null → null', () {
      expect(
        FoundationalBookClassifier.classify(null, 'בראשית'),
        isNull,
      );
      expect(FoundationalBookClassifier.classify('', 'בראשית'), isNull);
    });

    test('קטגוריה לא יסודית (חסידות, שו"ת, וכו\') → null', () {
      expect(
        FoundationalBookClassifier.classify(
          'חסידות, ספר אחר',
          'ספר חסידות כלשהו',
        ),
        isNull,
      );
      expect(
        FoundationalBookClassifier.classify('שו"ת', 'שו"ת כלשהו'),
        isNull,
      );
    });
  });

  // ─── קלט שולי ───────────────────────────────────────────────────────────────

  _rankingTests();

  _altTocTests();

  _fsPdfTests();

  group('FindRef — bookId ו-bookPath', () {
    test('bookId מועבר נכון לתוצאות ממאגר נתונים', () async {
      // ודא ש-bookId=7 של הספר נשמר בתוצאה.
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית') {
            return [_hit(bookId: 7, title: 'בראשית', orderIndex: 1.0)];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => [
          {'reference': 'בראשית פרק א', 'segment': 10, 'level': 2},
        ],
        getCategoryPath: (_) async => '',
      );

      final results = await repo.findRefs('בראשית פרק');
      expect(results, isNotEmpty, reason: 'חייבת להיות תוצאה כדי לבדוק אותה');
      expect(
        results.every((r) => r.bookId == 7),
        isTrue,
        reason: 'כל תוצאה לספר bookId=7 חייבת לשאת bookId=7',
      );
    });

    test('bookPath מולא מ-getCategoryPath בתוצאות DB', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'בראשית') {
            return [
              _hit(bookId: 5, title: 'בראשית', normalizedTitle: 'בראשית'),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (id, title, {queryTokens}) async => [
          {'reference': 'בראשית פרק א', 'segment': 10, 'level': 2},
        ],
        getCategoryPath: (id) async => id == 5 ? 'תנך, תורה, בראשית' : '',
      );

      final results = await repo.findRefs('בראשית פרק');
      expect(results, isNotEmpty, reason: 'חייבת להיות תוצאה כדי לבדוק אותה');
      expect(
        results.every((r) => r.bookPath == 'תנך, תורה, בראשית'),
        isTrue,
        reason: 'bookPath חייב להיות מולא מ-getCategoryPath',
      );
    });

    test('bookId מועבר לתוצאות AltToc של global fallback', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {int limit = 50}) =>
            const <ReferenceBookHit>[],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAltTocEntriesForReference: (id, title, {queryTokens}) async => [
          {'reference': 'נח עליה ב', 'segment': 200, 'level': 2},
        ],
        getAllAltTocFlatEntries: () async => const [
          {
            'bookId': 42,
            'bookTitle': 'בראשית',
            'bookOrderIndex': 0.0,
            'reference': 'נח עליה ב',
            'segment': 200,
            'level': 2,
            'dbLineId': 0,
          },
        ],
        getCategoryPath: (id) async => id == 42 ? 'תנך, תורה' : '',
      );

      final results = await repo.findRefs('נח עליה ב');
      final altResult = results.where((r) => r.isAltToc).toList();

      expect(
        altResult,
        isNotEmpty,
        reason: 'global fallback חייב להחזיר תוצאת AltToc',
      );
      expect(
        altResult.every((r) => r.bookId == 42),
        isTrue,
        reason: 'bookId חייב להיות 42 (מ-getAllAltTocFlatEntries)',
      );
      expect(
        altResult.every((r) => r.bookPath == 'תנך, תורה'),
        isTrue,
        reason: 'bookPath חייב להיות מולא מ-getCategoryPath',
      );
    });

    test('FS PDF (bookId=-1) — bookPath נשאר ריק', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'אטלס') {
            return [
              _hit(
                bookId: -1,
                title: 'אטלס',
                fileType: 'pdf',
                filePath: '/books/atlas.pdf',
              ),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getCategoryPath: (_) async => 'לא אמור להיקרא',
      );

      final results = await repo.findRefs('אטלס');
      expect(results, hasLength(1), reason: 'חייבת להיות תוצאה כדי לבדוק אותה');
      expect(
        results.every((r) => r.bookPath.isEmpty),
        isTrue,
        reason: 'FS PDF עם bookId=-1 לא יכול לקבל bookPath',
      );

      // עם מיקום אחרי השם נפתח ה-outline של הקובץ; קובץ שאינו קיים בדיסק אינו
      // מניב ערכים ואינו שובר את האיתור.
      expect(await repo.findRefs('אטלס מפה'), isEmpty);
    });

    test('bookPath ריק כשספר לא נמצא (getCategoryPath מחזיר ריק)', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'ספר') {
            return [_hit(bookId: 99, title: 'ספר', orderIndex: 1.0)];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => [
          {'reference': 'ספר פרק א', 'segment': 1, 'level': 2},
        ],
        getCategoryPath: (_) async => '',
      );

      final results = await repo.findRefs('ספר פרק');
      expect(results, isNotEmpty, reason: 'חייבת להיות תוצאה כדי לבדוק אותה');
      expect(
        results.every((r) => r.bookPath.isEmpty),
        isTrue,
        reason: 'כשהנתיב ריק, bookPath חייב להישאר ריק',
      );
    });

    test('bookId מועבר בשאילתת מילה בודדת', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'שמות') {
            return [_hit(bookId: 11, title: 'שמות', orderIndex: 2.0)];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getCategoryPath: (id) async => id == 11 ? 'תנך, תורה, שמות' : '',
      );

      final results = await repo.findRefs('שמות');
      expect(results, hasLength(1));
      expect(
        results.single.bookId,
        equals(11),
        reason: 'שאילתת מילה בודדת חייבת לשמור bookId',
      );
      expect(
        results.single.bookPath,
        equals('תנך, תורה, שמות'),
        reason: 'שאילתת מילה בודדת חייבת לקבל bookPath',
      );
    });
  });

  // ─── ספרים אישיים (includePersonalBooks) ─────────────────────────────────────

  final personalBook = (
    id: 99,
    title: 'ספר פרטי',
    filePath: null,
    fileType: 'txt',
    orderIndex: 1.0,
    folderTitles: const <String>[],
  );

  FindRefRepository buildPersonalRepo({
    List<Map<String, dynamic>> userToc = const [],
  }) => FindRefRepository(
    dataRepository: MockDataRepository(),
    isReferenceBooksCacheLoaded: () => true,
    warmUpReferenceBooksCache: () async {},
    searchReferenceBooks: (_, {limit = 50}) => const [],
    getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
    getAllUserBooks: () async => [personalBook],
    getUserBookTocEntries: (_, _, {queryTokens}) async => userToc,
  );

  group('FindRef — התאמת שם התיקייה בספרים אישיים (issue #956)', () {
    // 'חלק א' בתוך התיקייה 'שות פלוני' — שם הספר יושב על התיקייה.
    final folderBook = (
      id: 7,
      title: 'חלק א',
      filePath: null,
      fileType: 'txt',
      orderIndex: 1.0,
      folderTitles: const ['ספרים אישיים', 'שות פלוני'],
    );

    FindRefRepository buildRepo({
      List<Map<String, dynamic>> userToc = const [],
    }) => FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (_, {limit = 50}) => const [],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      getAllUserBooks: () async => [folderBook],
      getUserBookTocEntries: (_, _, {queryTokens}) async => userToc,
    );

    test('שאילתת שם התיקייה מוצאת את הקובץ שבתוכה', () async {
      final results = await buildRepo().findRefs(
        'שות פלוני',
        includePersonalBooks: true,
      );
      expect(results.map((r) => r.title), contains('חלק א'));
    });

    test('bookPath של תוצאה מציג את נתיב התיקיות בפועל', () async {
      final results = await buildRepo().findRefs(
        'שות פלוני',
        includePersonalBooks: true,
      );
      final hit = results.firstWhere((r) => r.title == 'חלק א');
      expect(hit.bookPath, 'ספרים אישיים, שות פלוני');
    });

    test('תיקייה + מיקום ממשיכים ל-TOC עם הטוקנים הנותרים', () async {
      List<String>? received;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {limit = 50}) => const [],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllUserBooks: () async => [folderBook],
        getUserBookTocEntries: (_, _, {queryTokens}) async {
          received = queryTokens;
          return [
            {'reference': 'חלק א, דף ד', 'segment': 3, 'level': 2},
          ];
        },
      );

      final results = await repo.findRefs(
        'שות פלוני חלק א ד',
        includePersonalBooks: true,
      );
      expect(received, equals(['ד']));
      expect(results.map((r) => r.reference), contains('חלק א, דף ד'));
    });

    test('מילה אחת מהתיקייה לבדה אינה גוררת את כל תוכן התיקייה', () async {
      final results = await buildRepo().findRefs(
        'שות',
        includePersonalBooks: true,
      );
      expect(results.where((r) => r.title == 'חלק א'), isEmpty);
    });

    test('כתיב חלקי של שם התיקייה עדיין מתאים', () async {
      final results = await buildRepo().findRefs(
        'שות פלו',
        includePersonalBooks: true,
      );
      expect(results.map((r) => r.title), contains('חלק א'));
    });

    test('התאמת כותרת ישירה אינה נפגעת מהתיקייה', () async {
      final results = await buildRepo().findRefs(
        'חלק א',
        includePersonalBooks: true,
      );
      expect(results.map((r) => r.title), contains('חלק א'));
    });
  });

  group('FindRef — ספרים אישיים (includePersonalBooks)', () {
    test('כשהסוויצ כבוי — ספרים אישיים לא מוחזרים', () async {
      final repo = buildPersonalRepo();
      final results = await repo.findRefs('ספר פרטי');
      expect(results.where((r) => r.bookPath == 'ספרים אישיים'), isEmpty);
    });

    test(
      'שאילתת מילה בודדת — מחזיר כותרת ספר עם bookPath=ספרים אישיים',
      () async {
        final repo = buildPersonalRepo();
        final results = await repo.findRefs('ספר', includePersonalBooks: true);
        final personal = results.where((r) => r.bookPath == 'ספרים אישיים');
        expect(personal, isNotEmpty);
        expect(personal.first.title, equals('ספר פרטי'));
        expect(personal.first.segment, equals(0));
      },
    );

    test('שאילתת שתי מילים ו-remainingTokens ריק — רק כותרת הספר', () async {
      // סימטרי למסלול הראשי ולמסלול של מילה אחת: שאילתה שכל הטוקנים בה
      // נצרכים ע"י כותרת הספר מחזירה רק את הספר עצמו.
      final repo = buildPersonalRepo(
        userToc: [
          {'reference': 'ספר פרטי פרק א', 'segment': 10, 'level': 2},
          {'reference': 'ספר פרטי פרק ב', 'segment': 20, 'level': 2},
        ],
      );
      final results = await repo.findRefs(
        'ספר פרטי',
        includePersonalBooks: true,
      );
      final refs = results
          .where((r) => r.bookPath == 'ספרים אישיים')
          .map((r) => r.reference)
          .toList();
      expect(
        refs,
        equals(['ספר פרטי']),
        reason: 'רק כותרת הספר האישי, ללא ערכי TOC',
      );
    });

    test('שאילתה עם remainingTokens — מחזיר רק TOC תואם', () async {
      final repo = buildPersonalRepo(
        userToc: [
          {'reference': 'ספר פרטי פרק א', 'segment': 10, 'level': 2},
        ],
      );
      final results = await repo.findRefs(
        'ספר פרטי פרק',
        includePersonalBooks: true,
      );
      final personal = results
          .where((r) => r.bookPath == 'ספרים אישיים')
          .toList();
      expect(personal, hasLength(1));
      expect(personal.first.reference, equals('ספר פרטי פרק א'));
    });

    test('ספר שלא מתאים לשאילתה — לא מוחזר', () async {
      final repo = buildPersonalRepo();
      final results = await repo.findRefs('בראשית', includePersonalBooks: true);
      expect(results.where((r) => r.bookPath == 'ספרים אישיים'), isEmpty);
    });

    test('bookPath של ספר אישי לא נדרס ע"י getCategoryPath', () async {
      // ספר אישי עם id=42 לא צריך לקבל את הנתיב של הספר הרשמי 42
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {limit = 50}) => const [],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllUserBooks: () async => [
          (
            id: 42,
            title: 'ספר אישי',
            filePath: null,
            fileType: 'txt',
            orderIndex: 1.0,
            folderTitles: const <String>[],
          ),
        ],
        getUserBookTocEntries: (_, _, {queryTokens}) async => const [],
        getCategoryPath: (_) async => 'נתיב רשמי שגוי',
      );
      final results = await repo.findRefs(
        'ספר אישי',
        includePersonalBooks: true,
      );
      final personal = results.where((r) => r.title == 'ספר אישי').toList();
      expect(personal, isNotEmpty);
      expect(
        personal.first.bookPath,
        equals('ספרים אישיים'),
        reason: 'bookPath של ספר אישי לא צריך להידרס ע"י getCategoryPath',
      );
    });

    test('רשימת ספרים אישיים ריקה — אין קריסה', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {limit = 50}) => const [],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllUserBooks: () async => [],
        getUserBookTocEntries: (_, _, {queryTokens}) async => const [],
      );
      final results = await repo.findRefs('ספר', includePersonalBooks: true);
      expect(results.where((r) => r.bookPath == 'ספרים אישיים'), isEmpty);
    });

    test('רשימת הספרים האישיים נטענת פעם אחת ונשמרת בקאש', () async {
      var loadCount = 0;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {limit = 50}) => const [],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllUserBooks: () async {
          loadCount++;
          return [personalBook];
        },
        getUserBookTocEntries: (_, _, {queryTokens}) async => const [],
      );

      await repo.findRefs('ספר', includePersonalBooks: true);
      await repo.findRefs('ספר פרטי', includePersonalBooks: true);
      await repo.findRefs('ספר', includePersonalBooks: true);

      expect(
        loadCount,
        equals(1),
        reason: 'getAllUserBooks חייב להיקרא פעם אחת בלבד הודות לקאש',
      );
    });

    test('clearCaches מאלץ טעינה מחדש של הספרים האישיים', () async {
      var loadCount = 0;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (_, {limit = 50}) => const [],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllUserBooks: () async {
          loadCount++;
          return [personalBook];
        },
        getUserBookTocEntries: (_, _, {queryTokens}) async => const [],
      );

      await repo.findRefs('ספר', includePersonalBooks: true);
      repo.clearCaches();
      await repo.findRefs('ספר', includePersonalBooks: true);

      expect(
        loadCount,
        equals(2),
        reason: 'אחרי clearCaches הרשימה חייבת להיטען מחדש מה-DB',
      );
    });
  });

  // ─── מצב "דור + נושא" (era) ──────────────────────────────────────────────

  group('FindRef — מצב era (דור + נושא)', () {
    /// בונה repository למצב era עם injection של חיפוש ה-era.
    FindRefRepository buildEraRepo({
      required List<ReferenceBookHit> Function(
        CommentaryEra era,
        List<String> topic,
      )
      eraSearch,
      List<ReferenceBookHit> Function(String query, {int limit})? normalSearch,
      Future<List<Map<String, dynamic>>> Function(
        int,
        String, {
        List<String>? queryTokens,
      })?
      tocFetch,
    }) {
      return FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks:
            normalSearch ?? (query, {int limit = 50}) => const [],
        getTocEntriesForReference:
            tocFetch ?? (_, _, {queryTokens}) async => const [],
        getCategoryPathSync: (_) => null,
        getCategoryPath: (_) async => '',
        searchByEraAndTopic: (era, topic, {int limit = 200}) =>
            eraSearch(era, topic),
      );
    }

    test('"ראשונים סנהדרין" ו-"סנהדרין ראשונים" — אותו דור ונושא', () async {
      CommentaryEra? seenEra;
      List<String>? seenTopic;
      final repo = buildEraRepo(
        eraSearch: (era, topic) {
          seenEra = era;
          seenTopic = topic;
          return [
            _hit(bookId: 1, title: 'חידושי רמב"ן על סנהדרין', orderIndex: 999),
            _hit(bookId: 2, title: 'רש"י על סנהדרין', orderIndex: 999),
          ];
        },
      );

      final r1 = await repo.findRefs('ראשונים סנהדרין');
      expect(seenEra, CommentaryEra.rishonim);
      expect(seenTopic, ['סנהדרין']);
      expect(
        r1.map((r) => r.title),
        containsAll(['חידושי רמב"ן על סנהדרין', 'רש"י על סנהדרין']),
      );

      final r2 = await repo.findRefs('סנהדרין ראשונים');
      expect(seenEra, CommentaryEra.rishonim);
      expect(seenTopic, [
        'סנהדרין',
      ], reason: 'מילת-הדור מזוהה בכל מיקום; הנושא זהה בשני הסדרים');
      expect(r2, hasLength(2));
    });

    test('"גאונים אמונות" ו-"אמונות גאונים" מזהים את הדור החדש', () async {
      CommentaryEra? seenEra;
      List<String>? seenTopic;
      final repo = buildEraRepo(
        eraSearch: (era, topic) {
          seenEra = era;
          seenTopic = topic;
          return [_hit(bookId: 31, title: 'האמונות והדעות')];
        },
      );
      for (final query in ['גאונים אמונות', 'אמונות גאונים']) {
        final results = await repo.findRefs(query);
        expect(seenEra, CommentaryEra.geonim);
        expect(seenTopic, ['אמונות']);
        expect(results.map((result) => result.title), ['האמונות והדעות']);
      }
    });

    test('גאונים ללא נושא נשאר במסלול הכותרת הרגיל', () async {
      var eraCalled = false;
      final repo = buildEraRepo(
        eraSearch: (era, topic) {
          eraCalled = true;
          return const [];
        },
      );
      await repo.findRefs('גאונים');
      expect(eraCalled, isFalse);
    });

    test('"מחברי זמננו" (שני טוקנים) מזוהה כדור modern', () async {
      CommentaryEra? seenEra;
      List<String>? seenTopic;
      final repo = buildEraRepo(
        eraSearch: (era, topic) {
          seenEra = era;
          seenTopic = topic;
          return [_hit(bookId: 1, title: 'רשימות שיעורים על סנהדרין')];
        },
      );

      await repo.findRefs('מחברי זמננו סנהדרין');
      expect(seenEra, CommentaryEra.modern);
      expect(seenTopic, ['סנהדרין']);
    });

    test('מילת-דור בלבד אינה מפעילה את מצב era', () async {
      var eraCalled = false;
      final repo = buildEraRepo(
        eraSearch: (era, topic) {
          eraCalled = true;
          return const [];
        },
      );

      await repo.findRefs('ראשונים');
      expect(
        eraCalled,
        isFalse,
        reason: 'אין טוקן-נושא — חייבים ליפול למסלול הרגיל',
      );
    });

    test(
      'טוקן-מיקום קצר ("ראשונים סנהדרין ב") אינו נכנס לחיפוש הנושא',
      () async {
        List<String>? seenTopic;
        final repo = buildEraRepo(
          eraSearch: (era, topic) {
            seenTopic = topic;
            return [_hit(bookId: 1, title: 'רש"י על סנהדרין')];
          },
        );

        await repo.findRefs('ראשונים סנהדרין ב');
        expect(seenTopic, [
          'סנהדרין',
        ], reason: 'ה-"ב" הוא מציין מיקום ומסונן מטוקני-הנושא');
      },
    );

    test('טוקן-נושא של אות בודדת ("ראשונים ב") אינו מפעיל מצב era', () async {
      var eraCalled = false;
      final repo = buildEraRepo(
        eraSearch: (era, topic) {
          eraCalled = true;
          return const [];
        },
      );

      await repo.findRefs('ראשונים ב');
      expect(eraCalled, isFalse);
    });

    test('כשמצב era ריק — נפילה למסלול הרגיל', () async {
      var eraCalled = false;
      final repo = buildEraRepo(
        eraSearch: (era, topic) {
          eraCalled = true;
          return const []; // ריק → fallback
        },
        normalSearch: (query, {int limit = 50}) {
          if (query == 'ראשונים') {
            return [_hit(bookId: 9, title: 'ראשונים', orderIndex: 1.0)];
          }
          return const [];
        },
        tocFetch: (bookId, title, {queryTokens}) async {
          if (bookId == 9 && listEquals(queryTokens, const ['סנהדרין'])) {
            return [
              {'reference': 'ראשונים סנהדרין', 'segment': 5, 'level': 2},
            ];
          }
          return const [];
        },
      );

      final results = await repo.findRefs('ראשונים סנהדרין');
      expect(eraCalled, isTrue, reason: 'מצב era נוסה תחילה');
      expect(
        results.map((r) => r.reference),
        contains('ראשונים סנהדרין'),
        reason: 'התוצאה הגיעה מהמסלול הרגיל אחרי שמצב era החזיר ריק',
      );
    });

    test(
      'cap מודע-רלוונטיות: תוצאות era שווֹת-רלוונטיות אינן נחתכות ב-20',
      () async {
        final repo = buildEraRepo(
          eraSearch: (era, topic) => List.generate(
            25,
            (i) =>
                _hit(bookId: 100 + i, title: 'ספר ראשון $i', orderIndex: 999),
          ),
        );

        final results = await repo.findRefs('ראשונים סנהדרין');
        expect(
          results,
          hasLength(25),
          reason: 'כל 25 שווי-רלוונטיות (אותו tier ו-orderIndex) → כולם מוצגים',
        );
      },
    );
  });

  // ─── cap מודע-רלוונטיות במסלול הרגיל (גלובלי) ──────────────────────────────

  group('FindRef — cap מודע-רלוונטיות גלובלי', () {
    test('תוצאות TOC שווֹת-רלוונטיות מאותו ספר אינן נחתכות ב-20', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        getCategoryPathSync: (_) => null,
        getCategoryPath: (_) async => '',
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'ברכות') {
            return [_hit(bookId: 1, title: 'ברכות', orderIndex: 0.0)];
          }
          return const [];
        },
        getTocEntriesForReference: (bookId, title, {queryTokens}) async {
          if (bookId == 1) {
            // 25 ערכי TOC רמה-2 — זהים בכל מפתחות-הרלוונטיות, נבדלים רק בטקסט.
            return List.generate(
              25,
              (i) => {
                'reference': 'ברכות פרק ${20 + i}',
                'segment': i,
                'level': 2,
              },
            );
          }
          return const [];
        },
      );

      final results = await repo.findRefs('ברכות פרק');
      expect(
        results.length,
        greaterThan(20),
        reason: 'הכלל הגלובלי מציג את כל שווי-הרלוונטיות, לא רק 20',
      );
    });
  });

  group('FindRef — מסלול ה-worker לקאש ה-AltToc הגלובלי', () {
    test(
      'כשמוזרק searchAltTocFlatEntries — הסינון עובר אליו עם maxRefTokens',
      () async {
        final calls = <(List<String>, int?)>[];
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) =>
              const <ReferenceBookHit>[],
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
          getAllAltTocFlatEntries: () async =>
              throw StateError('המסלול המקומי לא אמור לרוץ כשיש hook'),
          searchAltTocFlatEntries: (request) async {
            calls.add((request.queryTokens, request.maxRefTokens));
            return const [
              {
                'bookId': 1,
                'bookTitle': 'בראשית',
                'bookOrderIndex': 1.0,
                'reference': 'נח',
                'segment': 30,
                'level': 0,
                'dbLineId': 7,
              },
            ];
          },
        );

        final single = await repo.findRefs('נח');
        expect(calls.single.$1, equals(['נח']));
        expect(
          calls.single.$2,
          equals(2),
          reason: 'מילה בודדת מגבילה לערכים קצרים',
        );
        final hit = single.singleWhere((r) => r.isAltToc);
        expect(hit.reference, equals('בראשית נח'));
        expect(hit.sourceLineId, equals(7));

        calls.clear();
        await repo.findRefs('נח עליה ב');
        expect(calls.single.$1, equals(['נח', 'עליה', 'ב']));
        expect(calls.single.$2, isNull, reason: 'רב-מילים — ללא הגבלת אורך');
      },
    );

    test('prewarmGlobalAltToc קורא ל-hook החימום ואינו זורק בכשל', () async {
      var prewarmCalls = 0;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        prewarmAltTocFlatEntries: () async {
          prewarmCalls++;
          if (prewarmCalls == 2) throw StateError('כשל מדומה');
        },
      );
      await repo.prewarmGlobalAltToc();
      expect(prewarmCalls, equals(1));
      await repo.prewarmGlobalAltToc(); // הכשל נבלע — best effort
      expect(prewarmCalls, equals(2));
    });
  });

  group('FindRef — דילוג AltToc לספרים ללא מבנה חלופי', () {
    test(
      'fetchAltTocEntries נקראת רק לספרים שב-getAltStructureBookIds',
      () async {
        final altCalls = <int>[];
        var idsFetches = 0;
        final repo = FindRefRepository(
          dataRepository: MockDataRepository(),
          isReferenceBooksCacheLoaded: () => true,
          warmUpReferenceBooksCache: () async {},
          searchReferenceBooks: (query, {int limit = 50}) {
            if (query == 'שער') {
              return [
                _hit(bookId: 1, title: 'שער הכוונות', orderIndex: 1.0),
                _hit(bookId: 2, title: 'שער הגלגולים', orderIndex: 2.0),
              ];
            }
            return const <ReferenceBookHit>[];
          },
          getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
          getAltTocEntriesForReference: (bookId, _, {queryTokens}) async {
            altCalls.add(bookId);
            return const [];
          },
          getAllAltTocFlatEntries: () async => const [],
          getAltStructureBookIds: () async {
            idsFetches++;
            return [2];
          },
        );

        await repo.findRefs('שער הקדמה');
        expect(altCalls, equals([2]), reason: 'ספר 1 חסר AltToc — מדולג');

        await repo.findRefs('שער הקדמה שניה');
        expect(
          idsFetches,
          equals(1),
          reason: 'סט המזהים נטען פעם אחת ונשמר בקאש',
        );
      },
    );

    test('כשל פתיחה זמני אינו נשמר כרשימת AltToc ריקה', () async {
      final altCalls = <int>[];
      var idsFetches = 0;
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) => query == 'שער'
            ? [
                _hit(bookId: 1, title: 'שער הכוונות', orderIndex: 1.0),
                _hit(bookId: 2, title: 'שער הגלגולים', orderIndex: 2.0),
              ]
            : const <ReferenceBookHit>[],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAltTocEntriesForReference: (bookId, _, {queryTokens}) async {
          altCalls.add(bookId);
          return const [];
        },
        getAllAltTocFlatEntries: () async => const [],
        getAltStructureBookIds: () async {
          idsFetches++;
          return idsFetches == 1 ? null : [2];
        },
      );

      await repo.findRefs('שער הקדמה');
      await repo.findRefs('שער הקדמה שניה');

      expect(idsFetches, equals(2));
      expect(altCalls, equals([1, 2, 2]));
    });

    test('כשה-hook חסר — אין דילוג (התנהגות קודמת)', () async {
      final altCalls = <int>[];
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {int limit = 50}) {
          if (query == 'שער') {
            return [
              _hit(bookId: 1, title: 'שער הכוונות', orderIndex: 1.0),
              _hit(bookId: 2, title: 'שער הגלגולים', orderIndex: 2.0),
            ];
          }
          return const <ReferenceBookHit>[];
        },
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAltTocEntriesForReference: (bookId, _, {queryTokens}) async {
          altCalls.add(bookId);
          return const [];
        },
        getAllAltTocFlatEntries: () async => const [],
      );

      await repo.findRefs('שער הקדמה');
      expect(altCalls, equals([1, 2]));
    });
  });
}
