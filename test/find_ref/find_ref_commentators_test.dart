import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/db_commentator_entry.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/services/commentary_service.dart';

// המבחנים בודקים את ההתנהגות האמיתית של
// [FindRefRepository.getCommentatorsForResult] — לא שכפול מקומי.
// אנחנו מזריקים את שורות המפרשים הגולמיות דרך ה-constructor
// (`fetchCommentatorRows` / `getBookEras`) ובודקים שהקוד האמיתי מנקה כפילויות,
// ממיין לפי דורות, מוסיף ל-cache, ומכבד את התנאים של PDF / bookId<=0 /
// isUserBook, ובונה את ה-`targetSegment` מ-`targetLineIndex`.
//
// חישוב **טווח** הקטע (כותרת עד הכותרת הבאה / כל הספר כשאין כותרות פנימיות)
// אינו באחריות ה-repository הזה אלא של [SeforimRepository.getCommentatorsForReference]
// — ולכן הוא נבדק בנפרד מול DB אמיתי, לא כאן.
//
// במבחנים ללא [getBookEras] אנו מסתמכים על fallback ל-CommentaryService.getBookEra:
// בסביבת טסט SqliteDataProvider אינו מאותחל ולכן הוא מחזיר CommentaryEra.other
// לכל המפרשים — מה שגורר מיון אלפביתי על פי `String.compareTo`.

DbReferenceResult _ref({
  int bookId = 10,
  int sourceLineId = 1,
  int segment = 1,
  int tocLevel = 1,
  bool isAltToc = false,
  bool isPdf = false,
  bool isSourceLine = false,
  BookSource source = BookSource.official,
}) => DbReferenceResult(
  title: 'בראשית',
  reference: 'בראשית פרק א',
  segment: segment,
  bookId: bookId,
  sourceLineId: sourceLineId,
  tocLevel: tocLevel,
  isAltToc: isAltToc,
  isPdf: isPdf,
  isSourceLine: isSourceLine,
  source: source,
);

FindRefRepository _repoWith({
  Future<List<Map<String, dynamic>>> Function(DbReferenceResult)? fetch,
  Future<CommentaryEra> Function(String)? era,
  int? Function(int bookId)? cachedEraOrder,
  void Function(List<String> titles)? onEraBatch,
}) => FindRefRepository(
  fetchCommentatorRows: fetch,
  cachedEraOrder: cachedEraOrder,
  getBookEras: era == null
      ? null
      : (titles) {
          onEraBatch?.call(titles);
          return Future.wait(titles.map(era));
        },
);

List<String> _titles(List<DbCommentatorEntry> entries) => [
  for (final e in entries) e.title,
];

void main() {
  group('FindRefRepository.getCommentatorsForResult — קוד היצור', () {
    test('PDF — מחזיר רשימה ריקה בלי קריאה ל-loader', () async {
      var calls = 0;
      final repo = _repoWith(
        fetch: (ref) async {
          calls++;
          return const [];
        },
      );

      // bookId תקין: רק הסימון isPdf צריך לעצור את הקריאה.
      final result = await repo.getCommentatorsForResult(_ref(isPdf: true));

      expect(result, isEmpty);
      expect(calls, 0);
    });

    test('bookId ≤ 0 — מחזיר רשימה ריקה בלי קריאה ל-loader', () async {
      var calls = 0;
      final repo = _repoWith(
        fetch: (ref) async {
          calls++;
          return const [];
        },
      );

      for (final bookId in [-1, 0]) {
        final result = await repo.getCommentatorsForResult(
          _ref(bookId: bookId),
        );

        expect(result, isEmpty, reason: 'bookId=$bookId');
      }
      expect(calls, 0);
    });

    test('isUserBook — לא קורא ל-loader (namespace collision)', () async {
      var calls = 0;
      final repo = _repoWith(
        fetch: (ref) async {
          calls++;
          return [
            {'targetBookTitle': 'מפרש מספר אחר'},
          ];
        },
      );

      final result = await repo.getCommentatorsForResult(
        _ref(source: BookSource.user, bookId: 5, sourceLineId: 42),
      );

      expect(result, isEmpty);
      expect(calls, 0);
    });

    test('`targetSegment` נלקח מ-`targetLineIndex`', () async {
      final repo = _repoWith(
        fetch: (ref) async => [
          {'targetBookTitle': 'רש"י', 'targetLineIndex': 100},
          {'targetBookTitle': 'אבן עזרא', 'targetLineIndex': 250},
        ],
      );

      final result = await repo.getCommentatorsForResult(
        _ref(sourceLineId: 42, segment: 7),
      );

      final segmentByTitle = {for (final e in result) e.title: e.targetSegment};
      expect(segmentByTitle['רש"י'], 100);
      expect(segmentByTitle['אבן עזרא'], 250);
    });

    test('row בלי `targetLineIndex` — targetSegment=null', () async {
      // הגנה: אם ה-row אינו מכיל targetLineIndex (row חריג), `targetSegment`
      // יישאר null. הצרכן (הדיאלוג) יפתח את ספר המפרש בתחילתו.
      final repo = _repoWith(
        fetch: (ref) async => [
          {'targetBookTitle': 'רש"י'}, // אין targetLineIndex
        ],
      );

      final result = await repo.getCommentatorsForResult(
        _ref(sourceLineId: 42, segment: 17),
      );

      expect(result.single.title, 'רש"י');
      expect(result.single.targetSegment, isNull);
    });

    test('מיון לפי דורות: עם injection של [getBookEras]', () async {
      // ה-loader מחזיר 4 מפרשים בסדר שרירותי. ה-`era` ממפה כל אחד לדור
      // אחר. אנו מאמתים שהמיון הוא: chazal → rishonim → acharonim → modern.
      // השמות לא ממוינים אלפביתית — לכן אם המיון נשבר, הסדר ישתנה.
      final repo = _repoWith(
        fetch: (ref) async => [
          {'targetBookTitle': 'מחבר מודרני'},
          {'targetBookTitle': 'משנה'},
          {'targetBookTitle': 'רמב"ם'},
          {'targetBookTitle': 'חתם סופר'},
        ],
        era: (title) async {
          switch (title) {
            case 'משנה':
              return CommentaryEra.chazal;
            case 'רמב"ם':
              return CommentaryEra.rishonim;
            case 'חתם סופר':
              return CommentaryEra.acharonim;
            case 'מחבר מודרני':
              return CommentaryEra.modern;
            default:
              return CommentaryEra.other;
          }
        },
      );

      final result = await repo.getCommentatorsForResult(_ref());

      expect(_titles(result), ['משנה', 'רמב"ם', 'חתם סופר', 'מחבר מודרני']);
    });

    test('מיון אלפביתי בתוך אותו דור', () async {
      // כל המפרשים באותו דור (rishonim) → סדר אלפביתי גובר.
      final repo = _repoWith(
        fetch: (ref) async => [
          {'targetBookTitle': 'רש"י'},
          {'targetBookTitle': 'אבן עזרא'},
          {'targetBookTitle': 'רמב"ן'},
        ],
        era: (title) async => CommentaryEra.rishonim,
      );

      final result = await repo.getCommentatorsForResult(_ref());

      // אלפביתי עברי: 'אבן עזרא' (א) < 'רמב"ן' (ר+מ) < 'רש"י' (ר+ש).
      expect(_titles(result), ['אבן עזרא', 'רמב"ן', 'רש"י']);
    });

    test(
      'מסיר כפילויות לפי (targetBookTitle, targetBookId) — שומר על הראשון',
      () async {
        // אם אותו (title, bookId) מופיע פעמיים, אנחנו שומרים על ה-row הראשון
        // (כולל ה-targetLineIndex שלו). שני קישורים שונים לאותו מפרש שונים זה
        // מזה רק ב-targetLineIndex, אנחנו רוצים את הראשון (המוקדם בקטע).
        final repo = _repoWith(
          fetch: (ref) async => [
            {
              'targetBookTitle': 'רש"י',
              'targetBookId': 50,
              'targetLineIndex': 100,
            },
            {
              'targetBookTitle': 'רש"י',
              'targetBookId': 50,
              'targetLineIndex': 999,
            },
            {
              'targetBookTitle': 'אבן עזרא',
              'targetBookId': 60,
              'targetLineIndex': 50,
            },
          ],
        );

        final result = await repo.getCommentatorsForResult(
          _ref(sourceLineId: 1),
        );

        expect(_titles(result), ['אבן עזרא', 'רש"י']);
        final segmentByTitle = {
          for (final e in result) e.title: e.targetSegment,
        };
        expect(segmentByTitle['רש"י'], 100); // ראשון, לא 999
        expect(segmentByTitle['אבן עזרא'], 50);
      },
    );

    test('שני מפרשים בעלי אותה כותרת ו-targetBookId שונה — שניהם נשמרים '
        '(P1 רגרסיה)', () async {
      // המקרה שהדיפף נועד לתקן: book table יכול להכיל שני book records נפרדים
      // עם אותה כותרת (למשל "רש"י" על תורה ועל בבלי). dedupe לפי title בלבד
      // היה זורק אחד. כעת dedupe לפי (title, bookId) שומר את שניהם.
      final repo = _repoWith(
        fetch: (ref) async => [
          {
            'targetBookTitle': 'רש"י',
            'targetBookId': 100,
            'targetLineIndex': 10,
          },
          {
            'targetBookTitle': 'רש"י',
            'targetBookId': 200,
            'targetLineIndex': 20,
          },
        ],
      );

      final result = await repo.getCommentatorsForResult(_ref(sourceLineId: 1));

      expect(
        result,
        hasLength(2),
        reason: 'שני מפרשים בעלי targetBookId שונה לא יכולים להתאחד',
      );
      final byBookId = {for (final e in result) e.bookId: e};
      expect(byBookId[100], isNotNull);
      expect(byBookId[100]!.targetSegment, 10);
      expect(byBookId[200], isNotNull);
      expect(byBookId[200]!.targetSegment, 20);
      expect(result.every((e) => e.title == 'רש"י'), isTrue);
    });

    test('rows ללא targetBookId — נחשבים אותו "ספר" ומתאחדים '
        '(תאימות לאחור)', () async {
      // אם DB ישן לא מחזיר targetBookId, כל ה-rows באותו title חולקים מפתח
      // dedupe (title, null) — והשני מסונן.
      final repo = _repoWith(
        fetch: (ref) async => [
          {'targetBookTitle': 'רש"י', 'targetLineIndex': 11},
          {'targetBookTitle': 'רש"י', 'targetLineIndex': 22},
        ],
      );

      final result = await repo.getCommentatorsForResult(_ref(sourceLineId: 1));

      expect(result, hasLength(1));
      expect(result.single.bookId, isNull);
      expect(result.single.targetSegment, 11);
    });

    test('targetBookTitle ריק/null — מדלג', () async {
      final repo = _repoWith(
        fetch: (ref) async => [
          {'targetBookTitle': null},
          {'targetBookTitle': ''},
          {'targetBookTitle': 'רש"י'},
        ],
      );

      final result = await repo.getCommentatorsForResult(_ref());

      expect(_titles(result), ['רש"י']);
    });

    test('cache — קריאה שנייה לא קוראת ל-loader שוב', () async {
      var calls = 0;
      final repo = _repoWith(
        fetch: (ref) async {
          calls++;
          return [
            {'targetBookTitle': 'רש"י'},
          ];
        },
      );

      final first = await repo.getCommentatorsForResult(_ref());
      final second = await repo.getCommentatorsForResult(_ref());

      expect(_titles(first), ['רש"י']);
      expect(_titles(second), ['רש"י']);
      expect(calls, 1);
      // אותה רשימה מהקאש (זהות אובייקטים).
      expect(identical(first, second), isTrue);
    });

    test('cache — מפרידים לפי (bookId, sourceLineId)', () async {
      var calls = 0;
      final repo = _repoWith(
        fetch: (ref) async {
          calls++;
          return [
            {'targetBookTitle': 'מפרש ל-${ref.sourceLineId}'},
          ];
        },
      );

      final r1 = await repo.getCommentatorsForResult(_ref(sourceLineId: 42));
      final r2 = await repo.getCommentatorsForResult(_ref(sourceLineId: 7));

      expect(_titles(r1), ['מפרש ל-42']);
      expect(_titles(r2), ['מפרש ל-7']);
      expect(calls, 2);
    });

    test(
      'cache — TOC רגיל ו-AltToc על אותה שורה לא מתערבבים (P1 רגרסיה)',
      () async {
        // שני refs יכולים לחלוק את אותו (bookId, sourceLineId) — לדוגמה
        // "בראשית פרק א" (TOC) ו"פרשת בראשית" (AltToc), שתחילתם באותה line.id —
        // אבל הטווח המחושב להם שונה (boundary מ-TOC vs alt_toc_entry). אם המפתח
        // לא כולל את isAltToc/level/segment, ה-loader נקרא פעם אחת והרשומה
        // השנייה תקבל מפרשים שגויים מהקאש של הראשונה.
        var calls = 0;
        final repo = _repoWith(
          fetch: (ref) async {
            calls++;
            return [
              {'targetBookTitle': ref.isAltToc ? 'מפרש-AltToc' : 'מפרש-TOC'},
            ];
          },
        );

        final tocRef = _ref(sourceLineId: 100, tocLevel: 2, isAltToc: false);
        final altRef = _ref(sourceLineId: 100, tocLevel: 1, isAltToc: true);

        final tocResult = await repo.getCommentatorsForResult(tocRef);
        final altResult = await repo.getCommentatorsForResult(altRef);

        expect(_titles(tocResult), ['מפרש-TOC']);
        expect(_titles(altResult), ['מפרש-AltToc']);
        expect(
          calls,
          2,
          reason:
              'שני refs עם אותו sourceLineId אך isAltToc שונה דורשים '
              'fetch נפרד — אסור להם לחלוק cache',
        );
      },
    );

    test('cache — שורת מקור וכותרת על אותה שורה לא מתערבבות', () async {
      // לשורת מקור נטענים מפרשי השורה בלבד, ולכותרת — כל הקטע.
      final repo = _repoWith(
        fetch: (ref) async => [
          {'targetBookTitle': ref.isSourceLine ? 'מפרש-שורה' : 'מפרש-קטע'},
        ],
      );

      final tocResult = await repo.getCommentatorsForResult(
        _ref(sourceLineId: 100, tocLevel: 3),
      );
      final lineResult = await repo.getCommentatorsForResult(
        _ref(sourceLineId: 100, tocLevel: 3, isSourceLine: true),
      );

      expect(_titles(tocResult), ['מפרש-קטע']);
      expect(_titles(lineResult), ['מפרש-שורה']);
    });

    test('ספרים שונים — לא מערבבים cache', () async {
      var calls = 0;
      final repo = _repoWith(
        fetch: (ref) async {
          calls++;
          return [
            {'targetBookTitle': 'מפרש לספר ${ref.bookId}'},
          ];
        },
      );

      final r1 = await repo.getCommentatorsForResult(_ref(bookId: 10));
      final r2 = await repo.getCommentatorsForResult(_ref(bookId: 20));

      expect(_titles(r1), ['מפרש לספר 10']);
      expect(_titles(r2), ['מפרש לספר 20']);
      expect(calls, 2);
    });

    test('cache — חסום ל-500 רשומות, והנקראת לאחרונה נשמרת', () async {
      final fetched = <int>[];
      final repo = _repoWith(
        fetch: (ref) async {
          fetched.add(ref.sourceLineId);
          return [
            {'targetBookTitle': 'רש"י', 'targetBookId': 1},
          ];
        },
      );

      for (var line = 1; line <= 500; line++) {
        await repo.getCommentatorsForResult(_ref(sourceLineId: line));
      }
      // שורה 1 נקראת שוב, ולכן 2 היא הישנה ביותר כשנכנסת 501.
      await repo.getCommentatorsForResult(_ref(sourceLineId: 1));
      await repo.getCommentatorsForResult(_ref(sourceLineId: 501));
      fetched.clear();

      await repo.getCommentatorsForResult(_ref(sourceLineId: 1));
      await repo.getCommentatorsForResult(_ref(sourceLineId: 3));
      expect(fetched, isEmpty);
      await repo.getCommentatorsForResult(_ref(sourceLineId: 2));
      expect(fetched, [2]);
    });

    test('בלי injection ובלי DB — מחזיר ריק בלי לזרוק', () async {
      // ה-repository ייפול ל-`SqliteDataProvider.instance.repository` שמחזיר
      // null כאשר ה-DB לא מאותחל (כמו בסביבת טסט). המתודה אמורה להחזיר ריק
      // ולא לזרוק.
      final repo = FindRefRepository();
      final result = await repo.getCommentatorsForResult(_ref());
      expect(result, isEmpty);
    });
  });

  group('דורות המפרשים — בלי בקשה לכל מפרש', () {
    const eraByTitle = {
      'משנה': CommentaryEra.chazal,
      'רמב"ם': CommentaryEra.rishonim,
      'חתם סופר': CommentaryEra.acharonim,
      'מחבר מודרני': CommentaryEra.modern,
      'ספר בלי דור': CommentaryEra.other,
    };
    final rows = [
      for (final (i, title) in eraByTitle.keys.indexed)
        {'targetBookTitle': title, 'targetBookId': 100 + i},
    ];
    int? orderById(int bookId) =>
        eraByTitle.values.elementAt(bookId - 100).order;
    const expected = [
      'משנה',
      'רמב"ם',
      'חתם סופר',
      'מחבר מודרני',
      'ספר בלי דור',
    ];

    test('N מפרשים בלי קאש — בקשת דורות אחת לכולם', () async {
      final batches = <List<String>>[];
      final repo = _repoWith(
        fetch: (_) async => rows,
        era: (title) async => eraByTitle[title]!,
        onEraBatch: batches.add,
      );

      final result = await repo.getCommentatorsForResult(_ref());

      expect(batches, hasLength(1));
      expect(batches.single, unorderedEquals(eraByTitle.keys));
      expect(_titles(result), expected);
    });

    test('קאש הדורות חם — אין בקשה, ואותו סדר כמו בפתרון לפי שם', () async {
      final batches = <List<String>>[];
      final repo = _repoWith(
        fetch: (_) async => rows,
        era: (title) async => eraByTitle[title]!,
        cachedEraOrder: orderById,
        onEraBatch: batches.add,
      );

      final result = await repo.getCommentatorsForResult(_ref());

      expect(batches, isEmpty);
      expect(_titles(result), expected);
    });

    test('מפרש בלי מזהה נפתר לפי שם, והשאר מהקאש', () async {
      final batches = <List<String>>[];
      final repo = _repoWith(
        fetch: (_) async => [
          ...rows.skip(1),
          {'targetBookTitle': 'משנה'},
        ],
        era: (title) async => eraByTitle[title]!,
        cachedEraOrder: orderById,
        onEraBatch: batches.add,
      );

      final result = await repo.getCommentatorsForResult(_ref());

      expect(batches, [
        ['משנה'],
      ]);
      expect(_titles(result), expected);
    });
  });
}
