import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:sqlite3/sqlite3.dart';

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

/// בדיקות למימוש האמיתי של [ReferenceBooksCache.searchByEraAndTopic] —
/// סיווג דור מנתיב הקטגוריה, התאמת תחיליות בכותרת, ומגבלת התוצאות.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final cache = ReferenceBooksCache.instance;

  /// מזין ספר לשני הקאשים בעקביות (BooksCache + הקאשים של ReferenceBooksCache).
  void seedBooks(
    List<({int id, String normalizedTitle, String categoryPath})> books, {
    String fileType = 'txt',
  }) {
    BooksCache.instance.setBooksForTesting([
      for (final b in books)
        BookCacheEntry(
          id: b.id,
          title: b.normalizedTitle,
          filePath: null,
          fileType: fileType,
          categoryId: b.id,
          orderIndex: 999.0,
        ),
    ]);
    cache.seedForTesting(
      normalizedTitles: {for (final b in books) b.id: b.normalizedTitle},
      categoryPaths: {for (final b in books) b.id: b.categoryPath},
    );
  }

  tearDown(() {
    cache.clear();
    BooksCache.instance.clear();
  });

  test('מסווג דור לפי segment בנתיב — רק ראשונים מוחזרים', () {
    seedBooks([
      (
        id: 1,
        normalizedTitle: 'רשי על סנהדרין',
        categoryPath: 'תלמוד בבלי, ראשונים, רשי, סדר נזיקין',
      ),
      (
        id: 2,
        normalizedTitle: 'יד רמה על סנהדרין',
        categoryPath: 'תלמוד בבלי, ראשונים, יד רמה, סדר נזיקין',
      ),
      (
        id: 3,
        normalizedTitle: 'יכין סנהדרין',
        categoryPath: 'משנה, אחרונים, יכין, סדר נזיקין',
      ),
      (
        id: 4,
        normalizedTitle: 'סנהדרין',
        categoryPath: 'תלמוד בבלי, סדר נזיקין',
      ),
    ]);

    final hits = cache.searchByEraAndTopic(
      CommentaryEra.rishonim,
      const ['סנהדרין'],
    );

    expect(
      hits.map((h) => h.bookId),
      unorderedEquals([1, 2]),
      reason: 'רק ספרי ראשונים על סנהדרין; אחרונים וספר-הבסיס מסוננים',
    );
  });

  test('"אחרונים" מחזיר את ספר האחרונים בלבד', () {
    seedBooks([
      (
        id: 1,
        normalizedTitle: 'רשי על סנהדרין',
        categoryPath: 'תלמוד בבלי, ראשונים, רשי, סדר נזיקין',
      ),
      (
        id: 3,
        normalizedTitle: 'יכין סנהדרין',
        categoryPath: 'משנה, אחרונים, יכין, סדר נזיקין',
      ),
    ]);

    final hits = cache.searchByEraAndTopic(
      CommentaryEra.acharonim,
      const ['סנהדרין'],
    );
    expect(hits.map((h) => h.bookId), [3]);
  });

  test('"מחברי זמננו" מזוהה כ-segment בנתיב', () {
    seedBooks([
      (
        id: 5,
        normalizedTitle: 'רשימות שיעורים על סנהדרין',
        categoryPath: 'תלמוד בבלי, מחברי זמננו, רשימות שיעורים',
      ),
    ]);

    final hits = cache.searchByEraAndTopic(
      CommentaryEra.modern,
      const ['סנהדרין'],
    );
    expect(hits.map((h) => h.bookId), [5]);
  });

  test('התאמת תחילית בכותרת — "סנהד" תופס "סנהדרין"', () {
    seedBooks([
      (
        id: 1,
        normalizedTitle: 'רשי על סנהדרין',
        categoryPath: 'תלמוד בבלי, ראשונים, רשי, סדר נזיקין',
      ),
      (
        id: 2,
        normalizedTitle: 'רשי על ברכות',
        categoryPath: 'תלמוד בבלי, ראשונים, רשי, סדר זרעים',
      ),
    ]);

    final hits = cache.searchByEraAndTopic(
      CommentaryEra.rishonim,
      const ['סנהד'],
    );
    expect(hits.map((h) => h.bookId), [
      1,
    ], reason: 'תחילית תופסת את סנהדרין אך לא את ברכות');
  });

  test('כל טוקני-הנושא חייבים להופיע בכותרת', () {
    seedBooks([
      (
        id: 1,
        normalizedTitle: 'חידושי הריטבא על סנהדרין',
        categoryPath: 'תלמוד בבלי, ראשונים, ריטבא, סדר נזיקין',
      ),
      (
        id: 2,
        normalizedTitle: 'רשי על סנהדרין',
        categoryPath: 'תלמוד בבלי, ראשונים, רשי, סדר נזיקין',
      ),
    ]);

    final hits = cache.searchByEraAndTopic(
      CommentaryEra.rishonim,
      const ['חידושי', 'סנהדרין'],
    );
    expect(
      hits.map((h) => h.bookId),
      [1],
      reason: 'רק כותרת שמכילה גם "חידושי" וגם "סנהדרין"',
    );
  });

  test('נתיב ריק / בלי segment דור → לא מוחזר', () {
    seedBooks([
      (id: 1, normalizedTitle: 'סנהדרין', categoryPath: ''),
      (
        id: 2,
        normalizedTitle: 'משנה תורה הלכות סנהדרין',
        categoryPath: 'הלכה, משנה תורה, ספר שופטים',
      ),
    ]);

    final hits = cache.searchByEraAndTopic(
      CommentaryEra.rishonim,
      const ['סנהדרין'],
    );
    expect(hits, isEmpty);
  });

  test('limit חוסם את מספר התוצאות', () {
    seedBooks([
      for (var i = 0; i < 10; i++)
        (
          id: i,
          normalizedTitle: 'רשי על סנהדרין $i',
          categoryPath: 'תלמוד בבלי, ראשונים, רשי, סדר נזיקין',
        ),
    ]);

    final hits = cache.searchByEraAndTopic(
      CommentaryEra.rishonim,
      const ['סנהדרין'],
      limit: 4,
    );
    expect(hits, hasLength(4));
  });

  test('חיפוש חוזר בודק נראות רק בדור המבוקש ושומר על סדר הקטלוג', () {
    seedBooks([
      for (var i = 99; i >= 0; i--)
        (
          id: i,
          normalizedTitle: 'חידושי  סנהדרין $i',
          categoryPath: i % 10 == 0 ? 'בבלי, ראשונים' : 'בבלי, אחרונים',
        ),
    ]);

    for (var search = 0; search < 2; search++) {
      final checked = <int>[];
      final hits = cache.searchByEraAndTopic(
        CommentaryEra.rishonim,
        const ['חידו', 'סנהד'],
        limit: 2,
        allowsBook: (id, path, type) {
          checked.add(id);
          return id != 90;
        },
      );
      expect(hits.map((hit) => hit.bookId), [80, 70]);
      expect(checked, [90, 80, 70]);
    }
  });

  test('איפוס מטמון הספרים והזנה מחדש מעדכנים את קבוצות הדור', () {
    const book = (id: 1, normalizedTitle: 'סנהדרין', categoryPath: 'ראשונים');
    seedBooks([book]);
    BooksCache.instance.clear();

    expect(
      cache.searchByEraAndTopic(CommentaryEra.rishonim, ['סנהד']),
      isEmpty,
    );

    seedBooks([
      (
        id: book.id,
        normalizedTitle: book.normalizedTitle,
        categoryPath: 'אחרונים',
      ),
    ]);
    expect(
      cache.searchByEraAndTopic(CommentaryEra.rishonim, ['סנהד']),
      isEmpty,
    );
    expect(
      cache
          .searchByEraAndTopic(CommentaryEra.acharonim, ['סנהד'])
          .map((hit) => hit.bookId),
      [book.id],
    );
  });

  test('גאונים מזוהים לפי מקטע הנתיב ולא לפי כותרת הספר', () {
    seedBooks([
      (
        id: 21,
        normalizedTitle: 'האמונות והדעות',
        categoryPath: 'מחשבת ישראל, גאונים',
      ),
      (
        id: 22,
        normalizedTitle: 'דברי גאונים',
        categoryPath: 'הלכה, אחרונים',
      ),
      (
        id: 23,
        normalizedTitle: 'ספר האמונות',
        categoryPath: 'מחשבת ישראל, ראשונים',
      ),
      (
        id: 24,
        normalizedTitle: 'פירוש האמונות',
        categoryPath: 'מחשבת ישראל, תורת הגאונים',
      ),
    ]);
    expect(
      cache
          .searchByEraAndTopic(
            CommentaryEra.geonim,
            const ['האמונות'],
          )
          .map((hit) => hit.bookId),
      [21],
    );
    expect(
      cache
          .searchByEraAndTopic(
            CommentaryEra.rishonim,
            const ['האמונות'],
          )
          .map((hit) => hit.bookId),
      [23],
    );
    expect(
      cache.searchByEraAndTopic(
        CommentaryEra.geonim,
        const ['גאונים'],
      ),
      isEmpty,
    );
  });

  test('עדכון קטלוג מוציא ספר מראשונים ומכניס אותו לגאונים', () {
    seedBooks([
      (
        id: 21,
        normalizedTitle: 'האמונות והדעות',
        categoryPath: 'מחשבת ישראל, ראשונים',
      ),
    ]);
    expect(
      cache
          .searchByEraAndTopic(
            CommentaryEra.rishonim,
            const ['האמונות'],
          )
          .map((hit) => hit.bookId),
      [21],
    );
    cache.clear();
    BooksCache.instance.clear();
    seedBooks([
      (
        id: 21,
        normalizedTitle: 'האמונות והדעות',
        categoryPath: 'מחשבת ישראל, גאונים',
      ),
    ]);
    expect(
      cache.searchByEraAndTopic(
        CommentaryEra.rishonim,
        const ['האמונות'],
      ),
      isEmpty,
    );
    expect(
      cache
          .searchByEraAndTopic(
            CommentaryEra.geonim,
            const ['האמונות'],
          )
          .map((hit) => hit.bookId),
      [21],
    );
  });

  test('שיוך גאונים גובר על תיקיית ראשונים גם כשהנתיב נשאר קבוע', () async {
    final directory = await Directory.systemTemp.createTemp('find_ref_era');
    final path = SeforimFixtureDb.create(directory, SeforimFixtureVariant.full);
    final provider = SqliteDataProvider.instance;
    final generations = GenerationCache.instance;
    addTearDown(() async {
      generations.clear();
      await provider.dispose();
      await DbReadWorker.closeConnectionIfRunning();
      DbReadWorker.disposeForTesting();
      await directory.delete(recursive: true);
    });
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue(SettingsRepository.keyDbEffectivePath, path);
    await provider.initialize();
    await generations.warmUp();

    const id = SeforimFixtureIds.rashiId;
    seedBooks([
      (
        id: id,
        normalizedTitle: 'רב נסים גאון על מסכת ברכות',
        categoryPath: 'תלמוד בבלי, ראשונים, רב ניסים גאון',
      ),
    ]);
    Iterable<int> findBookIds(CommentaryEra era) => cache
        .searchByEraAndTopic(era, const ['ברכות'])
        .map((hit) => hit.bookId);
    expect(findBookIds(CommentaryEra.rishonim), [id]);
    expect(findBookIds(CommentaryEra.geonim), isEmpty);

    final writer = sqlite3.open(path);
    try {
      writer.execute("UPDATE generation SET name = 'גאונים' WHERE id = 1");
    } finally {
      writer.close();
    }
    generations.clear();
    await generations.warmUp();

    expect(findBookIds(CommentaryEra.geonim), [id]);
    expect(findBookIds(CommentaryEra.rishonim), isEmpty);
  });
}
