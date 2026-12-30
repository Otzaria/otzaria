import 'dart:async';
import 'dart:io';

import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as path;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  FindRefDbIsolate? worker;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria_acronym_worker');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AcronymsCache.instance.clear();
    BooksCache.instance.clear();
    ReferenceBooksCache.instance.clear();
  });

  tearDown(() async {
    AcronymsCache.instance.clear();
    BooksCache.instance.clear();
    ReferenceBooksCache.instance.clear();
    worker?.disposeForTesting();
    await SqliteDataProvider.instance.dispose();
    await tempDir.delete(recursive: true);
  });

  test(
    'חימום ראשון על DB גדול אינו חוסם את ה-event loop ושומר התאמות',
    () async {
      final dbPath = path.join(tempDir.path, 'seforim.db');
      final database = MyDatabase.withPath(dbPath);
      final db = await database.database;
      db.execute(
        "INSERT INTO category (id, title, level) VALUES (7, 'תנך', 0)",
      );
      db.execute("INSERT INTO source (id, name) VALUES (1, 'אוצריא')");
      db.execute(
        "INSERT INTO book (id, categoryId, sourceId, title, orderIndex, "
        "filePath, fileType) VALUES "
        "(1, 7, 1, 'ספר גדול', 1, '/b/large.txt', 'txt'), "
        "(2, 7, 1, 'משנה תורה', 2, '/b/rambam.txt', 'txt')",
      );
      db.execute('''
        WITH digits(d) AS (
          VALUES (0), (1), (2), (3), (4), (5), (6), (7), (8), (9)
        ), numbers(n) AS (
          SELECT a.d + b.d * 10 + c.d * 100 + d.d * 1000 + e.d * 10000
          FROM digits a, digits b, digits c, digits d, digits e
        )
        INSERT INTO book_acronym (bookId, term)
        SELECT 1, 'כינוי ' || printf('%05d', n)
        FROM numbers
        WHERE n < 60000
      ''');
      db.execute(
        "INSERT INTO book_acronym (bookId, term) VALUES "
        "(2, 'רמב\"ם'), (2, 'משנה תורה')",
      );
      database.close();

      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        dbPath,
      );
      await SqliteDataProvider.instance.initialize();
      worker = await FindRefDbIsolate.instance();

      var eventLoopTicks = 0;
      final timer = Timer.periodic(
        const Duration(milliseconds: 1),
        (_) => eventLoopTicks++,
      );
      try {
        await AcronymsCache.instance.warmUp().timeout(
          const Duration(seconds: 30),
        );
      } finally {
        timer.cancel();
      }

      expect(eventLoopTicks, greaterThan(5));
      expect(AcronymsCache.instance.isLoaded, isTrue);
      expect(AcronymsCache.instance.getAcronymsForBook(1), hasLength(60000));
      expect(
        AcronymsCache.instance.aliasesForLinkedBook(
          BookSource.official,
          2,
          'משנה תורה',
        ),
        contains('רמבם'),
      );
      expect(
        AcronymsCache.instance.aliasesForLinkedBook(
          BookSource.official,
          2,
          'ספר אחר',
        ),
        isNot(contains('רמבם')),
      );
      expect(
        AcronymsCache.instance.getAcronymsForBook(2),
        unorderedEquals(['רמבם', 'משנה תורה']),
      );
      final candidates = AcronymsCache.instance.candidatesFor('רמבם')!;
      expect(candidates.length, 1);
      expect(candidates.contains(2), isTrue);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  /// מסד ראשי עם ספר אחד ([title]) וכינוי מילולי אחד; [rules] — שורות
  /// `book_alias_rule`, או `null` לספרייה ישנה בלי הטבלה.
  Future<void> openLibrary(String title, List<String>? rules) async {
    final dbPath = path.join(tempDir.path, 'seforim.db');
    final database = MyDatabase.withPath(dbPath);
    final db = await database.database;
    db.execute("INSERT INTO category (id, title, level) VALUES (7, 'שס', 0)");
    db.execute("INSERT INTO source (id, name) VALUES (1, 'אוצריא')");
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
      "filePath, fileType) VALUES (1, 7, 1, ?, 1, '/b/1.txt', 'txt')",
      [title],
    );
    db.execute(
      "INSERT INTO book_acronym (bookId, term) VALUES (1, 'רמב\"ן בבא מציעא')",
    );
    if (rules != null) {
      db.execute(
        'CREATE TABLE book_alias_rule (id INTEGER PRIMARY KEY NOT NULL, '
        "kind TEXT NOT NULL, pattern TEXT NOT NULL, replacement TEXT NOT NULL DEFAULT '')",
      );
      for (final row in rules) {
        db.execute('INSERT INTO book_alias_rule VALUES ($row)');
      }
    }
    database.close();
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      dbPath,
    );
    await SqliteDataProvider.instance.initialize();
    worker = await FindRefDbIsolate.instance();
    await AcronymsCache.instance.warmUp();
  }

  for (final retryByAnotherConsumer in [false, true]) {
    test(
      'איתור מקורות קולט כללים אחרי כשל זמני (טעינה חיצונית: $retryByAnotherConsumer)',
      () async {
        await openLibrary('חידושי רמב"ן על בבא מציעא', [
          "1, 'section', 'בבא מציעא', 'במ'",
          "2, 'novellae_prefix', 'חידושי', ''",
        ]);
        final cache = ReferenceBooksCache.instance;
        await BooksCache.instance.warmUp();
        expect(BooksCache.instance.isLoaded, isTrue);
        AcronymsCache.instance.clear();
        expect(await FindRefDbIsolate.suspendForExternalWrite(), isTrue);
        try {
          await cache.warmUp();
          expect(AcronymsCache.instance.isLoaded, isFalse);
        } finally {
          await FindRefDbIsolate.resumeAfterExternalWrite();
        }
        if (retryByAnotherConsumer) await AcronymsCache.instance.warmUp();
        expect(cache.needsWarmUp, isTrue);
        await cache.warmUp();
        expect(AcronymsCache.instance.isLoaded, isTrue);
        expect(cache.needsWarmUp, isFalse);
        expect(
          cache
              .search('רמבן במ')
              .where((hit) => hit.matchesDerivedAlias)
              .map((hit) => hit.bookId),
          [1],
        );
      },
    );
  }

  const title = 'חידושי רמב"ן על בבא מציעא';

  test(
    'הכללים נקראים מ-book_alias_rule עם הכינויים; סוג לא מוכר נשמט',
    () async {
      await openLibrary(title, [
        "1, 'section', 'בבא מציעא', 'במ'",
        "2, 'novellae_prefix', 'חידושי', ''",
        "3, 'kind_from_the_future', 'רמבן', 'רמבנ'",
      ]);

      final rules = AcronymsCache.instance.aliasRules;
      const normalizedTitle = 'חידושי רמבן על בבא מציעא';
      final prepared = derivedBookAliases(normalizedTitle, rules);
      expect(prepared, ['חידושי רמבן במ', 'רמבן במ']);
      expect(derivedBookAliases(normalizedTitle, rules), same(prepared));
      final aliases = AcronymsCache.instance.aliasesFor(
        BookSource.official,
        1,
        title,
      );
      expect(aliases, ['רמבן בבא מציעא', 'חידושי רמבן במ', 'רמבן במ']);
      expect(
        AcronymsCache.instance.aliasesFor(BookSource.official, 1, title),
        same(aliases),
      );
      expect(
        bookAliasesOf(const ['כינוי מצורף'], normalizedTitle, rules),
        ['כינוי מצורף', ...prepared],
      );
      // אותם כללים חלים גם על ספר אישי, שאין לו כינויים מילוליים.
      expect(AcronymsCache.instance.aliasesFor(BookSource.user, 9, title), [
        'חידושי רמבן במ',
        'רמבן במ',
      ]);
    },
  );

  /// מסד עם קטגוריות: כתובות (ספר יסוד בבבלי), מפרש עליו ומשנה כתובות.
  Future<void> openCategoryLibrary({required bool withClosure}) async {
    final dbPath = path.join(tempDir.path, 'seforim.db');
    final database = MyDatabase.withPath(dbPath);
    final db = await database.database;
    db.execute(
      'INSERT INTO category (id, parentId, title, level) VALUES '
      "(7, NULL, 'תלמוד בבלי', 0), (8, 7, 'סדר נשים', 1), "
      "(9, NULL, 'משנה', 0)",
    );
    if (withClosure) {
      db.execute(
        'INSERT INTO category_closure (ancestorId, descendantId) VALUES '
        '(7, 7), (8, 8), (7, 8), (9, 9)',
      );
    } else {
      db.execute('DROP TABLE category_closure');
    }
    db.execute("INSERT INTO source (id, name) VALUES (1, 'אוצריא')");
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
      'isBaseBook, filePath, fileType) VALUES '
      "(1, 8, 1, 'כתובות', 1, 1, '/b/1.txt', 'txt'), "
      "(2, 8, 1, 'הפלאה על כתובות', 2, 0, '/b/2.txt', 'txt'), "
      "(3, 9, 1, 'משנה כתובות', 3, 1, '/b/3.txt', 'txt')",
    );
    db.execute("INSERT INTO book_acronym (bookId, term) VALUES (2, 'פלאה')");
    db.execute(
      'CREATE TABLE book_alias_rule (id INTEGER PRIMARY KEY NOT NULL, '
      "kind TEXT NOT NULL, pattern TEXT NOT NULL, replacement TEXT NOT NULL DEFAULT '')",
    );
    db.execute(
      "INSERT INTO book_alias_rule VALUES (1, 'category', 'תלמוד בבלי', "
      "'בבלי'), (2, 'category', 'משנה', 'משניות')",
    );
    database.close();
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      dbPath,
    );
    await SqliteDataProvider.instance.initialize();
    worker = await FindRefDbIsolate.instance();
    await AcronymsCache.instance.warmUp();
  }

  test('כלל category חל רק על ספר יסוד רשמי בקטגוריית השורש', () async {
    await openCategoryLibrary(withClosure: true);

    final cache = AcronymsCache.instance;
    expect(cache.aliasesFor(BookSource.official, 1, 'כתובות'), [
      'בבלי כתובות',
    ]);
    expect(cache.aliasesFor(BookSource.official, 3, 'משנה כתובות'), [
      'משניות כתובות',
    ]);
    expect(cache.aliasesFor(BookSource.official, 2, 'הפלאה על כתובות'), [
      'פלאה',
    ]);
    // פאנל המפרשים מזהה את הספר לפי כותרתו גם בלי כינוי מילולי.
    expect(
      cache.aliasesForLinkedBook(BookSource.official, 1, 'כתובות'),
      ['בבלי כתובות'],
    );
    // ספר אישי באותה כותרת אינו ספר היסוד.
    expect(cache.aliasesFor(BookSource.user, 9, 'כתובות'), isEmpty);

    final references = ReferenceBooksCache.instance;
    await references.warmUp();
    expect(references.search('בבלי כתובות').map((hit) => hit.bookId).first, 1);
  });

  test('מסד בלי category_closure — בלי כינויי category', () async {
    await openCategoryLibrary(withClosure: false);

    final cache = AcronymsCache.instance;
    expect(cache.isLoaded, isTrue);
    expect(cache.aliasesFor(BookSource.official, 1, 'כתובות'), isEmpty);
    expect(cache.getAcronymsForBook(2), ['פלאה']);
  });

  for (final (description, rows) in [
    ('בלי טבלת כללים', null),
    ('עם טבלת כללים ריקה', <String>[]),
  ]) {
    test('ספרייה $description שומרת את כינויי פירוש המשניות', () async {
      await openLibrary('רמב"ם על משנה עירובין', rows);

      final cache = AcronymsCache.instance;
      expect(cache.isLoaded, isTrue);
      expect(
        cache.aliasesFor(BookSource.official, 1, 'רמב"ם על משנה עירובין'),
        contains('פיהמ עירובין'),
      );
      expect(cache.aliasesFor(BookSource.user, 2, title), isEmpty);
    });
  }

  test('טבלת כללים חלקית שומרת את כל כינויי פירוש המשניות', () async {
    const title = 'רמב"ם על משנה עירובין';
    await openLibrary(title, [
      "1, 'collective', 'רמבם על משנה', 'פיהמ'",
    ]);

    final cache = ReferenceBooksCache.instance;
    await cache.warmUp();
    final aliases = AcronymsCache.instance.aliasesFor(
      BookSource.official,
      1,
      title,
    );
    expect(aliases.where((alias) => alias == 'פיהמ עירובין'), hasLength(1));
    for (final query in [
      'פיה"מ לרמב"ם עירובין',
      'פיה"מ להרמב"ם עירובין',
      'פיהמ"ש לרמב"ם עירובין',
      'פיהמ"ש להרמב"ם עירובין',
    ]) {
      expect(
        cache
            .search(query)
            .where((hit) => hit.matchesDerivedAlias)
            .single
            .title,
        title,
        reason: query,
      );
    }
  });
}
