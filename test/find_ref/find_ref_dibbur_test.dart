import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/migration/database/daos/line_dh_dao.dart';
import 'package:otzaria/utils/text/ref_key.dart';

class MockDataRepository extends Mock implements DataRepository {}

/// איתור דיבור-מתחיל: "תוספות ברכות ד"ה מאימתי" (issue #1415).
void main() {
  /// דיבורי-המתחיל המדומים: bookId → dhText מנורמל → (שורה, תצוגה, heRef).
  const dibburimByBook = {
    1927: {
      'מאימתי קורין וכו': (
        3,
        'מאימתי קורין וכו\'',
        'תוספות על ברכות, ב., א, א',
      ),
      'ואמר רבי יוחנן': (40, 'ואמר רבי יוחנן', 'תוספות על ברכות, ד:, ב, א'),
      'מאימתי מתחילין': (
        90,
        'מאימתי מתחילין להזכיר גבורות גשמים',
        'תוספות על ברכות, כו., ג, א',
      ),
    },
    2151: {
      'מאימתי קורין את שמע': (
        7,
        'מאימתי קורין את שמע',
        'תוספות הרא"ש על ברכות, ב., א',
      ),
    },
  };

  final titles = {
    1927: 'תוספות על ברכות',
    2151: 'תוספות הרא"ש על ברכות',
    70: 'ברכות',
  };

  late List<
    ({
      List<int> bookIds,
      String prefix,
      List<int> containsBookIds,
      Map<int, DibburLocation> locations,
    })
  >
  lookups;

  FindRefRepository buildRepo({bool withDibburim = true}) {
    lookups = [];
    return FindRefRepository(
      dataRepository: MockDataRepository(),
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => [
        for (final entry in titles.entries)
          if (entry.value.contains(query))
            ReferenceBookHit(
              bookId: entry.key,
              title: entry.value,
              normalizedTitle: entry.value.replaceAll('"', ''),
              filePath: '',
              fileType: 'txt',
              matchRank: entry.value.startsWith(query) ? 0 : 2,
              matchedTerm: query,
              orderIndex: entry.key.toDouble(),
            ),
      ],
      getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
          const [],
      resolveDibburim: !withDibburim
          ? null
          : (
              bookIds,
              prefix, {
              containsBookIds = const [],
              locations = const {},
            }) async {
              lookups.add((
                bookIds: bookIds,
                prefix: prefix,
                containsBookIds: containsBookIds,
                locations: locations,
              ));
              // כמו ה-worker: ספר עם ציון מחזיר רק את הדיבורים שבתוכו.
              bool within(int bookId, String heRef) {
                final location = locations[bookId];
                return location == null ||
                    heRefWithinLocation(
                      heRef,
                      location.bookTitle,
                      location.keyTokens,
                    );
              }

              return [
                for (final bookId in bookIds)
                  for (final dibbur
                      in (dibburimByBook[bookId] ?? const {}).entries)
                    if (dibbur.key.startsWith(prefix) &&
                        within(bookId, dibbur.value.$3))
                      {
                        'bookId': bookId,
                        'lineIndex': dibbur.value.$1,
                        'lineId': 10000 + dibbur.value.$1,
                        'display': dibbur.value.$2,
                        'heRef': dibbur.value.$3,
                      },
              ];
            },
    );
  }

  test('"תוספות ברכות ד"ה מאימתי" מגיע לשורת הדיבור', () async {
    final results = await buildRepo().findRefs('תוספות ברכות ד"ה מאימתי');

    expect(results.first.isSourceLine, isTrue);
    expect(results.first.segment, 3);
    expect(results.first.sourceLineId, 10003);
    expect(results.first.title, 'תוספות על ברכות');
    expect(results.first.reference, 'תוספות על ברכות ד"ה מאימתי קורין וכו\'');
  });

  test('הדיבור מדורג מעל תוצאת הספר עצמו', () async {
    final results = await buildRepo().findRefs('תוספות ברכות ד"ה מאימתי');

    final bookOnly = results.indexWhere((r) => !r.isSourceLine);
    expect(bookOnly, greaterThan(0));
  });

  test('אותו דיבור נמצא בכל ספר מועמד', () async {
    final results = await buildRepo().findRefs('תוספות ברכות ד"ה מאימתי');
    final segments = {
      for (final r in results)
        if (r.isSourceLine) (r.bookId, r.segment),
    };

    expect(segments, containsAll([(1927, 3), (2151, 7)]));
  });

  test('ציון בראש השאילתה משאיר רק דיבורים שבתוכו (issue #3179)', () async {
    final repo = buildRepo();

    Future<Set<int>> dibburLines(String query) async => {
      for (final r in await repo.findRefs(query))
        if (r.isSourceLine && r.bookId == 1927) r.segment.toInt(),
    };

    expect(await dibburLines('תוספות ברכות ב ד"ה מאימתי'), {3});
    expect(await dibburLines('תוספות ברכות כו ד"ה מאימתי'), {90});
    expect(await dibburLines('תוספות ברכות כו ע"ב ד"ה מאימתי'), isEmpty);
    expect(await dibburLines('תוספות ברכות ד"ה מאימתי'), {3, 90});
  });

  test('הציון שנשאר לכל ספר נשלח לשאילתת הדיבורים', () async {
    final repo = buildRepo();
    await repo.findRefs('תוספות ברכות כו ע"ב ד"ה מאימתי');

    final location = lookups.single.locations[1927]!;
    expect(location.bookTitle, 'תוספות על ברכות');
    expect(location.keyTokens, ['כו', 'ב']);

    await repo.findRefs('תוספות ברכות ד"ה מאימתי');
    expect(lookups.last.locations, isNotEmpty);
    expect(
      lookups.last.locations.values.every((l) => l.keyTokens.isEmpty),
      isTrue,
    );
  });

  test('דיבור קודם לספר שנקרא בשמו אך אין בו דיבור (issue #3179)', () async {
    final results = await buildRepo().findRefs('ברכות ד"ה מאימתי');

    expect(results.first.isSourceLine, isTrue);
    expect(results.indexWhere((r) => r.bookId == 70), greaterThan(0));
  });

  test('סי הוא מילת מיקום ולא חלק ממפתח ההפניה', () async {
    final repo = buildRepo();
    await repo.findRefs('תוספות ברכות סי כו ד"ה מאימתי');
    expect(lookups.single.locations[1927]!.keyTokens, ['כו']);
  });

  test('שאילתה מאוגדת אחת לכל הספרים המועמדים', () async {
    final repo = buildRepo();
    await repo.findRefs('תוספות ברכות ד"ה מאימתי');

    expect(lookups, hasLength(1));
    expect(lookups.single.prefix, 'מאימתי');
    expect(lookups.single.bookIds.length, greaterThan(1));
    // מעט ספרים מועמדים — כולם נשלחים גם לחיפוש ההכלה.
    expect(lookups.single.containsBookIds, lookups.single.bookIds);
  });

  test('שם ספר לבד אחרי הסמן ("ברכות ד"ה") אינו שאילתת דיבור', () async {
    final repo = buildRepo();
    await repo.findRefs('ברכות ד"ה');

    expect(lookups, isEmpty);
  });

  test('בלי סמן ד"ה לא נעשית שאילתת דיבורים', () async {
    final repo = buildRepo();
    await repo.findRefs('תוספות ברכות מאימתי');

    expect(lookups, isEmpty);
  });

  test('מסד בלי הטבלה מחזיר את הספר בלבד, בלי לשבור את האיתור', () async {
    final results = await buildRepo(
      withDibburim: false,
    ).findRefs('תוספות ברכות ד"ה מאימתי');

    expect(results, isNotEmpty);
    expect(results.every((r) => !r.isSourceLine), isTrue);
  });

  group('זיהוי הסמן', () {
    ({List<String> headTokens, String prefix})? detect(String tokens) =>
        FindRefRepository.detectDibburQueryForTesting(tokens.split(' '));

    test('ד"ה אחרי נרמול הגרשיים', () {
      expect(detect('ברכות דה מאימתי')?.prefix, 'מאימתי');
      expect(detect('ברכות דה מאימתי')?.headTokens, ['ברכות']);
    });

    test('"דיבור המתחיל" ו"דבור המתחיל"', () {
      expect(detect('ברכות דיבור המתחיל מאימתי')?.prefix, 'מאימתי');
      expect(detect('ברכות דבור המתחיל מאימתי')?.prefix, 'מאימתי');
      expect(detect('ברכות דבור המתחיל מאימתי')?.headTokens, ['ברכות']);
    });

    test('ציון פנימי נשאר בראש השאילתה', () {
      final detected = detect('תוספות ברכות ב דה מאימתי');
      expect(detected?.headTokens, ['תוספות', 'ברכות', 'ב']);
      expect(detected?.prefix, 'מאימתי');
    });

    test('כמה מילים בדיבור', () {
      expect(detect('ברכות דה מאימתי קורין')?.prefix, 'מאימתי קורין');
    });

    test('סמן בלי טקסט אחריו, או בלי שם ספר לפניו', () {
      expect(detect('ברכות דה'), isNull);
      expect(detect('דה מאימתי'), isNull);
    });

    test('שאילתה רגילה אינה מזוהה כדיבור', () {
      expect(detect('ישעיהו לב יא'), isNull);
    });
  });
}
