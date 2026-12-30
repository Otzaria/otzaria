import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';

class MockDataRepository extends Mock implements DataRepository {}

typedef _Book = ({
  int id,
  String title,
  String? filePath,
  String fileType,
  double orderIndex,
  List<String> folderTitles,
});

_Book _book(int id, String title, {List<String> folders = const []}) => (
  id: id,
  title: title,
  filePath: null,
  fileType: 'txt',
  orderIndex: id.toDouble(),
  folderTitles: folders,
);

FindRefRepository _repo({
  required List<_Book> books,
  Future<List<Map<String, dynamic>>> Function(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
  })?
  userToc,
  Future<SeforimRepository> Function()? openUserBooksRepository,
}) => FindRefRepository(
  dataRepository: MockDataRepository(),
  isReferenceBooksCacheLoaded: () => true,
  warmUpReferenceBooksCache: () async {},
  searchReferenceBooks: (_, {limit = 50}) => const [],
  getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
  getAllUserBooks: openUserBooksRepository == null ? () async => books : null,
  getUserBookTocEntries: userToc,
  openUserBooksRepository: openUserBooksRepository,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('שמות הספרים האישיים מנורמלים פעם אחת בטעינה, לא בכל הקלדה', () async {
    final repo = _repo(
      books: [
        _book(1, 'ספר פלוני'),
        _book(2, 'חלק א', folders: const ['ספרים אישיים', 'שות פלוני']),
        _book(3, 'קונטרס'),
      ],
      userToc: (_, _, {queryTokens}) async => const [],
    );
    final before = FindRefRepository.debugSecondaryNameNormalizations;

    await repo.findRefs('ספר', includePersonalBooks: true);
    final afterLoad = FindRefRepository.debugSecondaryNameNormalizations;
    // כותרת לכל ספר, שם מורחב לכל סיומת של שרשרת התיקיות, וצורת ההשוואה של
    // כל מילה בשמות המורחבים (6 + 4).
    expect(afterLoad - before, 3 + 2 + 10);

    for (final query in ['ספר פ', 'ספר פלוני', 'שות פלוני חלק', 'קונטרס ב']) {
      await repo.findRefs(query, includePersonalBooks: true);
    }
    expect(FindRefRepository.debugSecondaryNameNormalizations, afterLoad);
  });

  test('תוכן העניינים נבדק בכל הספרים האישיים שהשם שלהם תאם', () async {
    final books = [for (var i = 1; i <= 13; i++) _book(i, 'ספר פלוני')];
    final tocCalls = <int>[];
    final repo = _repo(
      books: books,
      userToc: (bookId, title, {queryTokens}) async {
        tocCalls.add(bookId);
        return [
          if (bookId == 13 && queryTokens!.join(' ') == 'פרק ב')
            {'reference': '$title פרק ב', 'segment': 88, 'level': 1},
        ];
      },
    );

    final results = await repo.findRefs(
      'ספר פלוני פרק ב',
      includePersonalBooks: true,
    );

    expect(tocCalls, [for (var i = 1; i <= 13; i++) i]);
    expect(
      results
          .where((r) => r.source == BookSource.user && r.bookId == 13)
          .map(
            (r) => (r.reference, r.segment),
          ),
      contains(('ספר פלוני פרק ב', 88)),
    );
  });

  test('כרך שהשם שלו כיסה יותר מהשאילתה נמצא בין עשרים כרכים', () async {
    const volumes = [
      'א',
      'ב',
      'ג',
      'ד',
      'ה',
      'ו',
      'ז',
      'ח',
      'ט',
      'י',
      'יא',
      'יב',
      'יג',
      'יד',
      'טו',
      'טז',
      'יז',
      'יח',
      'יט',
      'כ',
    ];
    final books = [
      for (var i = 0; i < volumes.length; i++)
        _book(i + 1, 'חלק ${volumes[i]}', folders: const ['שות פלוני']),
    ];
    final tocCalls = <int>[];
    final repo = _repo(
      books: books,
      userToc: (bookId, title, {queryTokens}) async {
        tocCalls.add(bookId);
        return [
          if (title == 'חלק טו' && queryTokens!.join(' ') == 'ג')
            {'reference': 'חלק טו, סימן ג', 'segment': 3, 'level': 2},
        ];
      },
    );

    final results = await repo.findRefs(
      'שות פלוני חלק טו ג',
      includePersonalBooks: true,
    );

    expect(tocCalls, contains(15));
    expect(results.map((r) => r.reference), contains('חלק טו, סימן ג'));
  });

  test(
    'מאות ספרים תואמים — חיפוש תוכן העניינים חסום כמו בקטלוג הרשמי',
    () async {
      var tocCalls = 0;
      final books = [for (var i = 1; i <= 300; i++) _book(i, 'שות מהדורה $i')];
      final repo = _repo(
        books: books,
        userToc: (_, _, {queryTokens}) async {
          tocCalls++;
          return const [];
        },
      );
      await repo.findRefs('שות סימן ג', includePersonalBooks: true);
      expect(tocCalls, FindRefRepository.maxSecondaryTocLookups);
    },
  );

  group('שם ספר אישי שמתחיל במילת דור (issue #7973)', () {
    const title = 'ראשונים בענין עירוי ככלי ראשון';
    const rishonTitle = 'עבד המלך על נביאים ראשונים בענין התפילה';

    FindRefRepository eraRepo({
      required List<_Book> books,
      List<List<String>>? eraTopics,
      List<String>? regularSearches,
      String eraTitle = rishonTitle,
      int eraCount = 1,
    }) => FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {limit = 50}) {
        regularSearches?.add(query);
        return const [];
      },
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      getCategoryPathSync: (_) => null,
      getCategoryPath: (_) async => '',
      getAllUserBooks: () async => books,
      getUserBookTocEntries: (_, _, {queryTokens}) async => const [],
      searchByEraAndTopic: (era, topic, {int limit = 200}) {
        eraTopics?.add(topic);
        return [
          if (topic.every(
            (t) => eraTitle
                .split(' ')
                .any(
                  (w) => w.startsWith(t),
                ),
          ))
            for (var i = 0; i < eraCount; i++)
              ReferenceBookHit(
                bookId: i + 7,
                title: eraTitle,
                normalizedTitle: eraTitle,
                filePath: '',
                fileType: 'txt',
                matchRank: 0,
                orderIndex: 1,
              ),
        ];
      },
    );

    for (final query in ['ראשונים בענין', 'ראשונים בענין עי']) {
      test('"$query" מוצא את הספר האישי לצד ספרי הראשונים', () async {
        final topics = <List<String>>[];
        final repo = eraRepo(books: [_book(1, title)], eraTopics: topics);
        addTearDown(repo.disposeForTesting);

        final results = await repo.findRefs(query, includePersonalBooks: true);

        expect(
          results.where((r) => r.source == BookSource.user).map((r) => r.title),
          contains(title),
        );
        expect(topics, isNotEmpty, reason: 'מסלול הדור עדיין נבדק');
      });
    }

    test('"ראשונים בענין" — תוצאות הדור נשארות', () async {
      final repo = eraRepo(books: [_book(1, title)]);
      addTearDown(repo.disposeForTesting);

      final results = await repo.findRefs(
        'ראשונים בענין',
        includePersonalBooks: true,
      );

      expect(results.map((r) => r.title), contains(rishonTitle));
    });

    test('מילת דור אחרת: הספר האישי קודם, וכל תוצאה מופיעה פעם אחת', () async {
      const acharonTitle = 'אחרונים בענין שבת';
      final repo = eraRepo(
        books: [_book(1, acharonTitle), _book(2, 'קונטרס אחר')],
      );
      addTearDown(repo.disposeForTesting);

      final results = await repo.findRefs(
        'אחרונים בענין',
        includePersonalBooks: true,
      );
      final titles = results.map((r) => r.title).toList();

      expect(titles.first, acharonTitle);
      expect(titles, contains(rishonTitle));
      expect(titles.toSet(), hasLength(titles.length));
    });

    test('ספר אישי שאין בו כל מילות השאילתה בא אחרי תוצאות הדור', () async {
      const eraTitle = 'רש"י על ראש השנה';
      final repo = eraRepo(
        eraTitle: eraTitle,
        books: [
          for (final (i, m) in [
            'ברכות',
            'שבת',
            'עירובין',
            'פסחים',
            'שקלים',
            'יומא',
            'סוכה',
            'ביצה',
            'ראש השנה',
            'תענית',
            'מגילה',
            'מועד קטן',
            'חגיגה',
            'יבמות',
            'כתובות',
            'נדרים',
            'נזיר',
            'סוטה',
            'גיטין',
            'קידושין',
            'בבא קמא',
            'בבא מציעא',
            'בבא בתרא',
            'סנהדרין',
            'מכות',
            'שבועות',
            'עבודה זרה',
            'הוריות',
            'זבחים',
            'מנחות',
            'חולין',
            'בכורות',
            'ערכין',
            'תמורה',
            'כריתות',
            'מעילה',
            'נדה',
          ].indexed)
            _book(i + 1, 'ליקוטי ראשונים $m'),
        ],
      );
      addTearDown(repo.disposeForTesting);

      final results = await repo.findRefs(
        'ראשונים ראש השנה',
        includePersonalBooks: true,
      );
      final titles = results.map((r) => r.title).toList();

      // "ראש" הוא גם תחילת "ראשונים", ולכן גם ספרים בלי "השנה" נמצאים.
      expect(titles.take(2), ['ליקוטי ראשונים ראש השנה', eraTitle]);
      // השאר עדיין מוצגים, אחרי תוצאות הדור.
      expect(titles.skip(2), isNotEmpty);
      expect(titles.skip(2), everyElement(startsWith('ליקוטי ראשונים ')));
    });

    test('ספר אישי בשאילתת דור אינו מריץ חיפוש רשמי נוסף', () async {
      final regular = <String>[];
      final repo = eraRepo(books: [_book(1, title)], regularSearches: regular);
      addTearDown(repo.disposeForTesting);

      final results = await repo.findRefs(
        'ראשונים בענין',
        includePersonalBooks: true,
      );

      expect(results.map((r) => r.title), [title, rishonTitle]);
      expect(regular, isEmpty);
    });

    test('ספרים אישיים משתמשים רק במקומות הפנויים אחרי תוצאות הדור', () async {
      for (final eraCount in [findRefMaxResultCap - 1, findRefMaxResultCap]) {
        final repo = eraRepo(
          books: [_book(1, title), _book(2, 'ראשונים בענין תוספת')],
          eraCount: eraCount,
        );
        addTearDown(repo.disposeForTesting);

        final baseline = await repo.findRefs('ראשונים בענין');
        final results = await repo.findRefs(
          'ראשונים בענין',
          includePersonalBooks: true,
        );

        expect(baseline.length, eraCount);
        expect(results.length, findRefMaxResultCap);
        expect(
          results.where((r) => r.source.isOfficial).map((r) => r.bookId),
          baseline.map((r) => r.bookId),
        );
      }
    });

    test('בלי ספרים אישיים שאילתת דור אינה רצה שוב במסלול הרגיל', () async {
      final regular = <String>[];
      final repo = eraRepo(books: const [], regularSearches: regular);
      addTearDown(repo.disposeForTesting);

      final results = await repo.findRefs(
        'ראשונים בענין',
        includePersonalBooks: true,
      );

      expect(results.map((r) => r.title), [rishonTitle]);
      expect(regular, isEmpty);
    });

    test('בלי ספרים אישיים — רק תוצאות הדור, כמו קודם', () async {
      final repo = eraRepo(books: [_book(1, title)]);
      addTearDown(repo.disposeForTesting);

      final results = await repo.findRefs('ראשונים בענין');

      expect(results.map((r) => r.title), [rishonTitle]);
    });
  });

  group('ספרים אישיים עוברים את מנוע ההתאמה של הקטלוג הרשמי', () {
    Future<List<DbReferenceResult>> personal(
      FindRefRepository repo,
      String query,
    ) async => [
      for (final r in await repo.findRefs(query, includePersonalBooks: true))
        if (r.source == BookSource.user) r,
    ];

    test('שאילתה שמופיעה באמצע השם מוצאת את הספר', () async {
      final repo = _repo(books: [_book(1, 'פירוש פלוני על בבא קמא')]);
      expect(
        (await personal(repo, 'בבא קמא')).map((r) => r.title),
        contains('פירוש פלוני על בבא קמא'),
      );
    });

    test('התאמה באמצע השם ממשיכה לתוכן העניינים עם טוקני הקטע', () async {
      List<String>? received;
      final repo = _repo(
        books: [_book(1, 'פירוש פלוני על בבא קמא')],
        userToc: (_, _, {queryTokens}) async {
          received = queryTokens;
          return [
            {
              'reference': 'פירוש פלוני על בבא קמא, ג',
              'segment': 7,
              'level': 2,
            },
          ];
        },
      );
      final results = await personal(repo, 'בבא קמא ג');
      expect(received, ['ג']);
      expect(
        results.map((r) => r.reference),
        contains('פירוש פלוני על בבא קמא, ג'),
      );
    });

    test('שגיאת כתיב בשם — התאמה מקורבת', () async {
      // וו/יי כפולות הן התאמה מילולית; "מיצ" מול "מצ" נשאר מקורב.
      final repo = _repo(books: [_book(1, 'ספר המיצות הגדול')]);
      expect(
        (await personal(repo, 'ספר המצות')).map((r) => r.title),
        contains('ספר המיצות הגדול'),
      );
    });

    test('התאמה מקורבת של ספר אישי יורדת מתחת להתאמה מילולית', () async {
      final repo = _repo(
        books: [_book(1, 'המיצות הגדולות'), _book(2, 'קונטרס המצות גדול')],
      );
      // בלי סימון ההתאמה המקורבת, orderIndex הנמוך של 1 היה מקדים אותו.
      expect((await personal(repo, 'המצות גדול')).map((r) => r.bookId), [
        2,
        1,
      ]);
    });

    test('ספר מתאים לתיקייה בשם ספר, אך לא לספר זמנים', () async {
      final repo = _repo(
        books: [
          _book(1, 'הלכות לדוגמה', folders: const ['ספרים אישיים', 'ספר']),
          _book(
            2,
            'הלכות לדוגמה',
            folders: const ['ספרים אישיים', 'ספר זמנים'],
          ),
        ],
        userToc: (_, _, {queryTokens}) async => const [],
      );
      addTearDown(repo.disposeForTesting);

      final refs = await repo.findRefs(
        'הלכות לדוגמה ספר',
        includePersonalBooks: true,
      );
      expect(refs.map((ref) => ref.bookId), [1]);
    });

    test('מילת תיקייה נדרשת במלואה: "רא"ש" אינו תחילית של "ראשונים"', () async {
      final repo = _repo(
        books: [
          _book(1, 'הלכות ברכות להריטבא', folders: const ['הלכה', 'ראשונים']),
        ],
      );
      expect(await personal(repo, 'רא"ש ברכות'), isEmpty);
      // מילה אחרונה עשויה להיות באמצע הקלדה, אבל ראשי-תיבות בגרשיים הם מילה שלמה
      expect(await personal(repo, 'רא"ש'), isEmpty);
      expect(
        (await personal(repo, 'ראשונים הלכות ברכות')).map((r) => r.title),
        contains('הלכות ברכות להריטבא'),
      );
    });

    test(
      'שם תיקייה מקונן: כתיב מלא/חסר, ה"א לפני ראשי-תיבות ותחילית',
      () async {
        final repo = _repo(
          books: [
            _book(
              1,
              'חלק א',
              folders: const ['ספרים אישיים', 'הרמבם', 'משנה תורה מוגה'],
            ),
            _book(2, 'חלק ב', folders: const ['ספרים אישיים', 'מקוואות']),
            _book(3, 'חלק ג', folders: const ['ספרים אישיים', 'מקוואות']),
            _book(4, 'הלכות', folders: const ['ספרים אישיים', 'ראשונים']),
            _book(5, 'חלק ד', folders: const ['רשבא', 'מקואות קטן']),
          ],
        );
        Future<List<int>> ids(String query) async => [
          for (final r in await personal(repo, query)) r.bookId,
        ];
        expect(await ids('רמב"ם משנה תורה מוגה חלק א'), [1]);
        expect(await ids('ספרים אישיים רמבם משנה תורה מוגה חלק א'), [1]);
        expect(await ids('מקואות חלק ב'), [2]);
        expect(await ids('מקואות חל'), [2, 3]);
        expect(await ids('ספרים אישיים מקואות חלק ג'), [3]);
        expect(await ids('ראשונ'), [4]);
        expect(await ids('ראשונ הלכות'), isEmpty);
        expect(await ids('הרשבא מקוואות קטן חלק ד'), [5]);
        expect(await ids('מקוואות קטן חלק'), [5]);
      },
    );

    test('תחילית אוספת תיקיות שונות בסדר הספרים וללא כפילויות', () async {
      final repo = _repo(
        books: [
          _book(1, 'חלק ב', folders: const ['מקורות']),
          _book(2, 'חלק א', folders: const ['מקואות', 'מקואות']),
          _book(3, 'חלק ג', folders: const ['מקואות', 'קטן']),
        ],
      );
      Future<List<int>> ids(String query) async => [
        for (final result in await personal(repo, query)) result.bookId,
      ];

      expect(await ids('מקו'), [1, 2]);
      expect(await ids('מ"קו'), isEmpty);
      expect(await ids('מקו חלק'), isEmpty);
      expect(await ids('מקוואות חלק'), [2]);
    });

    test('ספר רשמי קודם לספר אישי כשהרלוונטיות שווה', () async {
      final repo = FindRefRepository(
        dataRepository: MockDataRepository(),
        isReferenceBooksCacheLoaded: () => true,
        warmUpReferenceBooksCache: () async {},
        searchReferenceBooks: (query, {limit = 50}) => [
          if (query == 'ספר פלוני')
            ReferenceBookHit(
              bookId: 900,
              title: 'ספר פלוני',
              normalizedTitle: 'ספר פלוני',
              filePath: '',
              fileType: 'txt',
              matchRank: 0,
              orderIndex: 50,
            ),
        ],
        getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
        getAllUserBooks: () async => [_book(1, 'ספר פלוני')],
        getUserBookTocEntries: (_, _, {queryTokens}) async => const [],
      );
      final results = await repo.findRefs(
        'ספר פלוני',
        includePersonalBooks: true,
      );
      expect(results.map((r) => r.source), [
        BookSource.official,
        BookSource.user,
      ]);
    });

    test('ספרייה אישית גדולה נבנית ב-isolate עם אותן תוצאות', () async {
      final previous = FindRefRepository.secondaryIndexIsolateThreshold;
      addTearDown(
        () => FindRefRepository.secondaryIndexIsolateThreshold = previous,
      );
      FindRefRepository.secondaryIndexIsolateThreshold = 0;
      final repo = _repo(books: [_book(1, 'פירוש פלוני על בבא קמא')]);
      expect(
        (await personal(repo, 'בבא קמא')).map((r) => r.bookId),
        contains(1),
      );
    });
  });

  group('תוכן עניינים של ספר אישי ב-worker', () {
    late Directory tempDir;
    late String dbPath;
    late MyDatabase userDb;

    void addHeading(int id, String text) {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute('INSERT INTO tocText (id, text) VALUES (?, ?)', [id, text]);
        db.execute(
          'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId) '
          'VALUES (?, ?, NULL, ?, 1, 2)',
          [id, SeforimFixtureIds.bereshitId, id],
        );
      } finally {
        db.close();
      }
    }

    setUp(() async {
      await QueryLoader.initialize();
      tempDir = await Directory.systemTemp.createTemp('otzaria_findref_user');
      dbPath = SeforimFixtureDb.create(tempDir, SeforimFixtureVariant.full);
      addHeading(901, 'ג');
      userDb = MyDatabase.withPath(dbPath);
    });

    tearDown(() async {
      AttachedFindRefWorker.instance.reset();
      userDb.close();
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    Future<List<String>> userRefs(
      FindRefRepository repo,
      String query,
    ) async => [
      for (final r in await repo.findRefs(query, includePersonalBooks: true))
        if (r.source == BookSource.user) r.reference,
    ];

    test('כותרת שנוספה למסד אחרי הטעינה נמצאת', () async {
      final userRepo = SeforimRepository(userDb);
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => userRepo,
      );
      const title = SeforimFixtureIds.bereshitTitle;

      expect(await userRefs(repo, '$title ג'), contains('$title ג'));

      // חיבור אחר כותב — קאש ה-TOC של ה-worker חייב להתבטל.
      addHeading(902, 'ד');
      expect(await userRefs(repo, '$title ד'), contains('$title ד'));
    });

    for (final count in [13, 200]) {
      test('$count ספרים באותו שם — הכותרת שבספר האחרון נמצאת', () async {
        // כל הספרים באצווה אחת ל-worker, גם מעבר לתקרה הרגילה.
        final previousCap = FindRefRepository.maxSecondaryTocLookups;
        addTearDown(
          () => FindRefRepository.maxSecondaryTocLookups = previousCap,
        );
        FindRefRepository.maxSecondaryTocLookups = count;
        final lastId = 10 + count;
        final db = sqlite3.sqlite3.open(dbPath);
        try {
          for (var id = 11; id <= lastId; id++) {
            db.execute(
              'INSERT INTO book (id, categoryId, sourceId, title, orderIndex) '
              "VALUES (?, 2, 1, 'ספר פלוני', ?)",
              [id, id],
            );
          }
          db.execute(
            'INSERT INTO line (id, bookId, lineIndex, content) '
            "VALUES (500, ?, 88, 'שורה')",
            [lastId],
          );
          db.execute("INSERT INTO tocText (id, text) VALUES (950, 'פרק ב')");
          db.execute(
            'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId) '
            'VALUES (950, ?, NULL, 950, 1, 500)',
            [lastId],
          );
        } finally {
          db.close();
        }
        final userRepo = SeforimRepository(userDb);
        final repo = _repo(
          books: const [],
          openUserBooksRepository: () async => userRepo,
        );

        final results = await repo.findRefs(
          'ספר פלוני פרק ב',
          includePersonalBooks: true,
        );

        expect(
          results
              .where((r) => r.source == BookSource.user && r.bookId == lastId)
              .map((r) => r.segment),
          contains(88),
        );
      });
    }

    void execute(String sql, [List<Object?> args = const []]) {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute(sql, args);
      } finally {
        db.close();
      }
    }

    test('ספר מתיקייה אישית: הכותרת נפתחת בשורה שלה (#1902)', () async {
      // ספר שתוכנו בקובץ: אין שורות במסד, והמיקום נשמר ב-tocEntry.lineIndex.
      execute('ALTER TABLE tocEntry ADD COLUMN lineIndex INTEGER');
      execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex) '
        'VALUES (60, ?, 1, ?, 3)',
        [SeforimFixtureIds.torahCategoryId, 'קונטרס חיצוני'],
      );
      execute("INSERT INTO tocText (id, text) VALUES (960, 'פרק ג')");
      execute(
        'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId, '
        'lineIndex) VALUES (960, 60, NULL, 960, 1, NULL, 42)',
      );
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );

      final results = await repo.findRefs(
        'קונטרס חיצוני פרק ג',
        includePersonalBooks: true,
      );

      expect(
        results
            .where((r) => r.source == BookSource.user && r.bookId == 60)
            .map((r) => (r.reference, r.segment)),
        contains(('קונטרס חיצוני פרק ג', 42)),
      );
    });

    test('ספר אישי: כותרת מקובץ הכותרות ("פרשת ויצא") נמצאת', () async {
      // MyDatabase יוצר את טבלאות user_alt_toc_* בפתיחה.
      await userDb.database;
      execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex) '
        'VALUES (61, ?, 1, ?, 3)',
        [SeforimFixtureIds.torahCategoryId, 'קונטרס פרשיות'],
      );
      execute(
        'INSERT INTO user_alt_toc_structure (id, bookId, key, heTitle, source) '
        "VALUES (5, 61, 'Parasha', 'פרשות', 'test')",
      );
      execute(
        'INSERT INTO user_alt_toc_entry (structureId, parentId, level, text, '
        "lineIndex) VALUES (5, NULL, 1, 'פרשת ויצא', 17)",
      );
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );

      final results = await repo.findRefs(
        'קונטרס פרשיות ויצא',
        includePersonalBooks: true,
      );

      expect(
        results
            .where((r) => r.source == BookSource.user && r.bookId == 61)
            .map((r) => (r.reference, r.segment, r.isAltToc)),
        contains(('קונטרס פרשיות פרשת ויצא', 17, true)),
      );
    });

    test('ספר אישי: כותרת פרשה ישנה בלי שורה נפתחת בצאצא הראשון', () async {
      await userDb.database;
      execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex) '
        'VALUES (62, ?, 1, ?, 3)',
        [SeforimFixtureIds.torahCategoryId, 'ספר כותרות ותיק'],
      );
      execute(
        'INSERT INTO user_alt_toc_structure (id, bookId, key, heTitle, source) '
        "VALUES (6, 62, 'פרשות', 'פרשות', 'test')",
      );
      execute(
        'INSERT INTO user_alt_toc_entry (id, structureId, parentId, level, '
        'text, lineIndex) VALUES '
        "(11, 6, NULL, 1, 'פרשת ויצא', NULL), "
        "(12, 6, 11, 2, 'פתיחה', NULL), "
        "(13, 6, 12, 3, 'חלק ראשון', 17), "
        "(14, 6, 11, 2, 'חלק שני', 22)",
      );
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );

      final results = await repo.findRefs(
        'ספר כותרות ותיק ויצא',
        includePersonalBooks: true,
      );

      expect(
        results
            .where((r) => r.source == BookSource.user && r.bookId == 62)
            .map((r) => (r.reference, r.segment, r.isAltToc)),
        contains(('ספר כותרות ותיק פרשת ויצא', 17, true)),
      );
    });

    test('ספר שנוסף למסד אחרי החיפוש הראשון נמצא', () async {
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      expect(await userRefs(repo, 'קונטרס חדש'), isEmpty);

      execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex) '
        'VALUES (50, ?, 1, ?, 3)',
        [SeforimFixtureIds.torahCategoryId, 'קונטרס חדש'],
      );
      // כתיבה מתוך האפליקציה: רענון הספרייה מפעיל את הבדיקה ברקע.
      FindRefRepository.revalidateUserBooks();
      await repo.debugUserBooksRefresh;
      expect(await userRefs(repo, 'קונטרס חדש'), contains('קונטרס חדש'));
    });

    test('ספר שנמחק מהמסד אינו מוצע עוד', () async {
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      const title = SeforimFixtureIds.rashiTitle;
      expect(await userRefs(repo, title), contains(title));

      execute('DELETE FROM book WHERE id = ?', [SeforimFixtureIds.rashiId]);
      // כתיבה של חיבור אחר: החיפוש הראשון מחזיר מהקאש ובודק ברקע.
      await userRefs(repo, title);
      await repo.debugUserBooksRefresh;
      expect(await userRefs(repo, title), isNot(contains(title)));
    });

    test('שינוי בזמן שמסד הספרים האישיים סגור נראה בחיפוש הבא', () async {
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      const title = SeforimFixtureIds.rashiTitle;
      expect(await userRefs(repo, title), contains(title));

      await UserBooksDatabaseHolder.instance.close();
      execute('DELETE FROM book WHERE id = ?', [SeforimFixtureIds.rashiId]);
      expect(await userRefs(repo, title), isNot(contains(title)));
    });

    test('כשיש אינדקס, החיפוש אינו ממתין ל-worker עסוק', () async {
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      const title = SeforimFixtureIds.rashiTitle;
      expect(await userRefs(repo, title), contains(title));

      final busy = AttachedFindRefWorker.instance.run(
        dbPath,
        immutable: false,
        version: '0',
        job: _slowJob,
      );
      final stopwatch = Stopwatch()..start();
      expect(await userRefs(repo, title), contains(title));
      expect(stopwatch.elapsedMilliseconds, lessThan(1000));
      await busy;
    });

    test('נתיב מוחלט של ספר אישי נשמר בתוצאה (#4183)', () async {
      final pdfPath = '${tempDir.path}${Platform.pathSeparator}קונטרס.pdf';
      execute('ALTER TABLE book ADD COLUMN filePath TEXT');
      execute("ALTER TABLE book ADD COLUMN fileType TEXT DEFAULT 'txt'");
      execute(
        'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
        "filePath, fileType) VALUES (61, ?, 1, ?, 3, ?, 'pdf')",
        [SeforimFixtureIds.torahCategoryId, 'קונטרס מוחלט', pdfPath],
      );
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );

      final results = await repo.findRefs(
        'קונטרס מוחלט',
        includePersonalBooks: true,
      );

      expect(
        results
            .where((r) => r.source == BookSource.user && r.bookId == 61)
            .map((r) => r.filePath),
        contains(pdfPath),
      );
    });

    test('קטלוג אישי שנקרא מעבר לזמן הקריאה הרגיל נטען (#4183)', () async {
      final previous = AttachedFindRefWorker.callTimeout;
      addTearDown(() => AttachedFindRefWorker.callTimeout = previous);
      AttachedFindRefWorker.callTimeout = Duration.zero;
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      const title = SeforimFixtureIds.rashiTitle;

      expect(await userRefs(repo, title), contains(title));
    });

    test('קריאת קטלוג שחרגה מהזמן אינה משביתה את הספרים האישיים', () async {
      const catalogDeadline = Duration(seconds: 37);
      final previous = FindRefRepository.userBooksCatalogTimeout;
      addTearDown(() => FindRefRepository.userBooksCatalogTimeout = previous);
      FindRefRepository.userBooksCatalogTimeout = catalogDeadline;
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      const title = SeforimFixtureIds.rashiTitle;
      var expiredDeadlines = 0;
      final timedOut = await runZoned(
        () => userRefs(repo, title),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            if (duration == catalogDeadline) {
              // Run the catalog's real timeout callback before the next
              // worker reply, even when that reply is already queued.
              zone.scheduleMicrotask(() {
                if (!timer.isActive) return;
                timer.cancel();
                expiredDeadlines++;
                callback();
              });
            }
            return timer;
          },
        ),
      );
      expect(expiredDeadlines, 1);
      expect(timedOut, isEmpty);
      expect(repo.debugUserBooksIndex, isNull);

      FindRefRepository.userBooksCatalogTimeout = previous;
      expect(await userRefs(repo, title), contains(title));
    });

    test('שינוי שם ספר בין חיבורים נראה בחיפוש הבא', () async {
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      expect(await userRefs(repo, 'קונטרס משונה'), isEmpty);

      await AttachedFindRefWorker.instance.reset();
      execute("UPDATE book SET title = 'קונטרס משונה' WHERE id = ?", [
        SeforimFixtureIds.rashiId,
      ]);
      await userRefs(repo, 'קונטרס משונה');
      await repo.debugUserBooksRefresh;
      expect(await userRefs(repo, 'קונטרס משונה'), contains('קונטרס משונה'));
    });

    test('חיבור חדש לאותו תוכן אינו בונה את האינדקס מחדש', () async {
      final repo = _repo(
        books: const [],
        openUserBooksRepository: () async => SeforimRepository(userDb),
      );
      const title = SeforimFixtureIds.rashiTitle;
      await userRefs(repo, title);
      final index = repo.debugUserBooksIndex;
      expect(index, isNotNull);

      // כמו idleClose: ה-worker פותח חיבור חדש, data_version מתחיל מחדש.
      AttachedFindRefWorker.instance.reset();
      await userRefs(repo, title);
      await repo.debugUserBooksRefresh;
      expect(identical(repo.debugUserBooksIndex, index), isTrue);
    });
  });

  test('אינדקס שנבנה בזמן שהחיפוש בוטל נשמר לחיפוש הבא', () async {
    final gate = Completer<void>();
    var loads = 0;
    final repo = FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (_, {limit = 50}) => const [],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      getAllUserBooks: () async {
        loads++;
        await gate.future;
        return [_book(1, 'ספר פלוני')];
      },
      getUserBookTocEntries: (_, _, {queryTokens}) async => const [],
    );
    final first = repo.findRefs('ספר', includePersonalBooks: true);
    await pumpEventQueue();
    repo.cancelPendingSearch();
    gate.complete();
    await expectLater(first, throwsA(isA<FindRefQueryCancelled>()));

    final results = await repo.findRefs('ספר', includePersonalBooks: true);
    expect(loads, 1);
    expect(results.map((r) => r.source), contains(BookSource.user));
  });
}

Future<int> _slowJob(SeforimRepository repository) async {
  await Future<void>.delayed(const Duration(milliseconds: 2000));
  return 1;
}
