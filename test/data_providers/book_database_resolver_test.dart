import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite;
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/services/book_details_service.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as path;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BookDatabaseResolver.likelySource', () {
    test('מקור שאינו רשמי גובר על categoryPath', () {
      expect(
        BookDatabaseResolver.likelySource(
          source: BookSource.user,
          categoryPath: '/תלמוד בבלי/סדר מועד',
        ),
        BookSource.user,
      );
    });

    test('categoryPath שמתחיל ב-"ספרים אישיים" מזוהה כספר משתמש', () {
      expect(
        BookDatabaseResolver.likelySource(
          categoryPath: '/ספרים אישיים/תיקייה',
        ),
        BookSource.user,
      );
    });

    test('categoryPath עם פסיקים (פורמט heCategories) נתמך', () {
      // ה-resolver גם מנרמל פסיקים ל-"/" כדי להבין שתי הצורות.
      expect(
        BookDatabaseResolver.likelySource(
          categoryPath: 'ספרים אישיים, תיקיית עבודה',
        ),
        BookSource.user,
      );
    });

    test('categoryPath של ספר רגיל אינו מזוהה כספר משתמש', () {
      expect(
        BookDatabaseResolver.likelySource(
          categoryPath: '/תנ"ך/תורה/בראשית',
        ),
        BookSource.official,
      );
      expect(
        BookDatabaseResolver.likelySource(
          categoryPath: 'תלמוד בבלי, סדר מועד, שבת',
        ),
        BookSource.official,
      );
    });

    test('categoryPath ריק או null מחזיר רשמי (ברירת מחדל)', () {
      expect(BookDatabaseResolver.likelySource(), BookSource.official);
      expect(
        BookDatabaseResolver.likelySource(categoryPath: ''),
        BookSource.official,
      );
      expect(
        BookDatabaseResolver.likelySource(categoryPath: '   '),
        BookSource.official,
      );
      expect(
        BookDatabaseResolver.likelySource(categoryPath: '/   /   '),
        BookSource.official,
      );
    });

    test('מסד מצורף נשמר גם בנתיב של ספרים אישיים', () {
      final attached = BookSource.attached('my-db');
      expect(
        BookDatabaseResolver.likelySource(
          source: attached,
          categoryPath: 'ספרים אישיים, תיקייה',
        ),
        attached,
      );
    });

    test('categoryPath עם backslashes (Windows-style) נתמך', () {
      expect(
        BookDatabaseResolver.likelySource(
          categoryPath: r'ספרים אישיים\תיקיית עבודה',
        ),
        BookSource.user,
      );
    });
  });

  group('BookDatabaseResolver.buildCategoryPath', () {
    late Directory tempDir;
    late MyDatabase database;
    late SeforimRepository repository;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('otzaria-resolver-path-');
      database = MyDatabase.withPath(path.join(tempDir.path, 'test.db'));
      repository = SeforimRepository(database);
      await repository.ensureInitialized();
    });

    tearDown(() async {
      database.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('בונה נתיב היררכי מהקטגוריה ועד השורש', () async {
      final rootId = await repository.insertCategory(
        const migration_models.Category(title: 'תנ"ך', level: 0),
      );
      final torahId = await repository.insertCategory(
        migration_models.Category(title: 'תורה', parentId: rootId, level: 1),
      );
      final bereshitId = await repository.insertCategory(
        migration_models.Category(title: 'בראשית', parentId: torahId, level: 2),
      );

      final result = await BookDatabaseResolver.buildCategoryPath(
        repository,
        bereshitId,
      );

      expect(result, 'תנ"ך, תורה, בראשית');
    });

    test('קטגוריית שורש מחזירה רק את עצמה', () async {
      final id = await repository.insertCategory(
        const migration_models.Category(title: 'ספרים אישיים', level: 0),
      );

      final result = await BookDatabaseResolver.buildCategoryPath(
        repository,
        id,
      );

      expect(result, 'ספרים אישיים');
    });

    test('categoryId לא קיים מחזיר מחרוזת ריקה', () async {
      final result = await BookDatabaseResolver.buildCategoryPath(
        repository,
        999999,
      );

      expect(result, isEmpty);
    });

    test('קריאת אבות במסד עם סטטיסטיקות אינה סורקת את כל הקטגוריות', () {
      final db = sqlite.sqlite3.openInMemory();
      addTearDown(db.close);
      db.execute('''
        CREATE TABLE category (id INTEGER PRIMARY KEY, parentId INTEGER, title TEXT);
        CREATE INDEX idx_category_parent ON category(parentId);
        WITH RECURSIVE ids(id) AS (
          VALUES (1) UNION ALL SELECT id + 1 FROM ids WHERE id < 1500
        )
        INSERT INTO category
        SELECT id, CASE WHEN id < 10 THEN NULL ELSE id / 10 END, 'קטגוריה'
        FROM ids;
        ANALYZE;
      ''');
      final sql = QueryLoader.loadQueries(
        'CategoryQueries.sq',
      )['selectAncestry']!;
      final plan = db
          .select('EXPLAIN QUERY PLAN $sql', [123])
          .map((row) => row['detail'])
          .join('\n');

      expect(plan, isNot(matches(RegExp(r'\bSCAN category\b'))));
    });

    test('מסד מצורף בלי טבלת closure תומך בהורה חסר ובמעגל', () async {
      final dbPath = path.join(tempDir.path, 'legacy.db');
      final rawDb = sqlite.sqlite3.open(dbPath);
      try {
        rawDb.execute('''
          CREATE TABLE category (id INTEGER PRIMARY KEY, parentId INTEGER, title TEXT);
          INSERT INTO category VALUES
            (1, 99, 'הורה קיים'), (2, 1, 'בן'),
            (3, 4, 'ראשון'), (4, 3, 'שני');
        ''');
      } finally {
        rawDb.close();
      }
      final attachedDb = MyDatabase.untrusted(dbPath);
      addTearDown(attachedDb.close);
      final attachedRepo = SeforimRepository(attachedDb);
      await attachedRepo.ensureInitialized();

      expect(
        await BookDatabaseResolver.buildCategoryPath(attachedRepo, 2),
        'הורה קיים, בן',
      );
      expect(
        await BookDatabaseResolver.buildCategoryPath(attachedRepo, 3),
        'שני, ראשון',
      );
    });

    test('מסד ישן בלי עמודת הורה מחזיר את כותרת הקטגוריה', () async {
      final dbPath = path.join(tempDir.path, 'parentless.db');
      final rawDb = sqlite.sqlite3.open(dbPath);
      try {
        rawDb.execute('''
          CREATE TABLE category (id INTEGER PRIMARY KEY, title TEXT);
          INSERT INTO category VALUES (1, 'מדף');
        ''');
      } finally {
        rawDb.close();
      }
      final attachedDb = MyDatabase.untrusted(dbPath);
      addTearDown(attachedDb.close);
      final attachedRepo = SeforimRepository(attachedDb);
      await attachedRepo.ensureInitialized();

      expect(
        await BookDatabaseResolver.buildCategoryPath(attachedRepo, 1),
        'מדף',
      );
    });
  });

  group('BookDatabaseResolver.resolveBookInCandidates', () {
    late Directory tempDir;
    late MyDatabase seforimDb;
    late MyDatabase userBooksDb;
    late SeforimRepository seforimRepo;
    late SeforimRepository userBooksRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'otzaria-resolver-candidates-',
      );
      seforimDb = MyDatabase.withPath(path.join(tempDir.path, 'seforim.db'));
      userBooksDb = MyDatabase.withPath(
        path.join(tempDir.path, 'user_books.db'),
      );
      seforimRepo = SeforimRepository(seforimDb);
      userBooksRepo = SeforimRepository(userBooksDb);
      await seforimRepo.ensureInitialized();
      await userBooksRepo.ensureInitialized();
    });

    tearDown(() async {
      seforimDb.close();
      userBooksDb.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    /// Helper: יוצר קטגוריה (אם צריך), ספר ומחזיר את ה-categoryId שנוצר.
    Future<int> insertBookFor({
      required SeforimRepository repo,
      required String title,
      String categoryTitle = 'קטגוריה',
      String fileType = 'txt',
      String? filePath,
    }) async {
      final categoryId = await repo.insertCategory(
        migration_models.Category(title: categoryTitle, level: 0),
      );
      final sourceId = await repo.insertSource(
        'test-source-$categoryTitle',
        -1,
      );
      await repo.insertBook(
        migration_models.Book(
          categoryId: categoryId,
          sourceId: sourceId,
          title: title,
          fileType: fileType,
          filePath: filePath,
        ),
      );
      return categoryId;
    }

    test('מוצא ספר ב-candidate הראשון לפי כותרת בלבד', () async {
      await insertBookFor(repo: seforimRepo, title: 'ספר רשמי');

      final result = await BookDatabaseResolver.resolveBookInCandidates(
        title: 'ספר רשמי',
        candidates: [
          ResolvedBookRepositoryCandidate(
            repository: seforimRepo,
            source: BookSource.official,
          ),
        ],
      );

      expect(result, isNotNull);
      expect(result!.book.title, 'ספר רשמי');
      expect(result.source, BookSource.official);
    });

    test('נופל לפי הסדר ל-candidate השני אם הראשון לא מצא', () async {
      await insertBookFor(repo: userBooksRepo, title: 'ספר אישי');

      final result = await BookDatabaseResolver.resolveBookInCandidates(
        title: 'ספר אישי',
        candidates: [
          ResolvedBookRepositoryCandidate(
            repository: seforimRepo,
            source: BookSource.official,
          ),
          ResolvedBookRepositoryCandidate(
            repository: userBooksRepo,
            source: BookSource.user,
          ),
        ],
      );

      expect(result, isNotNull);
      expect(result!.book.title, 'ספר אישי');
      expect(result.source, BookSource.user);
    });

    test(
      'מעדיף התאמה מלאה (title+categoryId+fileType) על כותרת בלבד',
      () async {
        // יוצרים שני ספרים עם אותה כותרת בקטגוריות שונות + סוגי קבצים שונים,
        // ובודקים שההתאמה לפי categoryId+fileType מחזירה את הספר הספציפי.
        await insertBookFor(
          repo: seforimRepo,
          title: 'דו-שמי',
          categoryTitle: 'קט-1',
          fileType: 'txt',
        );
        final pdfCatId = await insertBookFor(
          repo: seforimRepo,
          title: 'דו-שמי',
          categoryTitle: 'קט-2',
          fileType: 'pdf',
        );

        final result = await BookDatabaseResolver.resolveBookInCandidates(
          title: 'דו-שמי',
          categoryId: pdfCatId,
          fileType: 'pdf',
          candidates: [
            ResolvedBookRepositoryCandidate(
              repository: seforimRepo,
              source: BookSource.official,
            ),
          ],
        );

        expect(result, isNotNull);
        expect(result!.book.title, 'דו-שמי');
        expect(result.book.categoryId, pdfCatId);
        expect(result.book.fileType, 'pdf');
      },
    );

    test('מעדיף חיפוש לפי filePath כשהוא קיים', () async {
      final externalPath = path.join(tempDir.path, 'external_book.txt');
      await File(externalPath).writeAsString('content');
      await insertBookFor(
        repo: seforimRepo,
        title: 'דרך נתיב',
        categoryTitle: 'עם-נתיב',
        fileType: 'txt',
        filePath: externalPath,
      );
      // יוצרים ספר נוסף עם אותה כותרת אבל בלי filePath — לא צריך להיבחר.
      await insertBookFor(
        repo: seforimRepo,
        title: 'דרך נתיב',
        categoryTitle: 'בלי-נתיב',
        fileType: 'txt',
      );

      final result = await BookDatabaseResolver.resolveBookInCandidates(
        title: 'דרך נתיב',
        filePath: externalPath,
        candidates: [
          ResolvedBookRepositoryCandidate(
            repository: seforimRepo,
            source: BookSource.official,
          ),
        ],
      );

      expect(result, isNotNull);
      expect(
        result!.book.filePath,
        externalPath,
        reason: 'התאמה לפי filePath מחזירה את הרשומה עם הנתיב המדויק',
      );
    });

    test('מחזיר null כשאין התאמה באף candidate', () async {
      final result = await BookDatabaseResolver.resolveBookInCandidates(
        title: 'לא קיים',
        candidates: [
          ResolvedBookRepositoryCandidate(
            repository: seforimRepo,
            source: BookSource.official,
          ),
          ResolvedBookRepositoryCandidate(
            repository: userBooksRepo,
            source: BookSource.user,
          ),
        ],
      );

      expect(result, isNull);
    });

    test('רשימת candidates ריקה מחזירה null', () async {
      final result = await BookDatabaseResolver.resolveBookInCandidates(
        title: 'כל דבר',
        candidates: const [],
      );

      expect(result, isNull);
    });

    group('כותרת שנשמרה בלי גרשיים (#2766)', () {
      List<ResolvedBookRepositoryCandidate> officialThenUser() => [
        ResolvedBookRepositoryCandidate(
          repository: seforimRepo,
          source: BookSource.official,
        ),
        ResolvedBookRepositoryCandidate(
          repository: userBooksRepo,
          source: BookSource.user,
        ),
      ];

      Future<String?> resolvedTitle(String title, {int? categoryId}) async {
        final record = await BookDatabaseResolver.resolveBookInCandidates(
          title: title,
          categoryId: categoryId,
          candidates: officialThenUser(),
        );
        return record?.book.title;
      }

      Future<int> addOfficialRename() async {
        final categoryId = await insertBookFor(
          repo: seforimRepo,
          title: 'שו״ת באר מרדכי',
        );
        await seforimRepo.executeRawQuery('UPDATE book SET id = 7458');
        return categoryId;
      }

      for (final rename in [
        (
          id: 1963,
          oldTitle: 'חידושי רמב"ן על שבת',
          title: 'חידושי הרמב"ן על שבת',
        ),
        (
          id: 2116,
          oldTitle: 'תוספות רי"ד על כתובות',
          title: 'תוספות הרי"ד על כתובות',
        ),
        (
          id: 7418,
          oldTitle: 'חידושי רמב״ן על כתובות',
          title: 'חידושי הרמב״ן על כתובות',
        ),
        (id: 6995, oldTitle: 'אהל משה', title: 'אהל משה (על משנה תורה)'),
        (
          id: 8391,
          oldTitle: 'אהל משה (הורוביץ) חלק א',
          title: 'אהל משה (על הש"ס)',
        ),
        (
          id: 6356,
          oldTitle: 'שו״ת אהל משה',
          title: 'שו"ת אהל משה (קרינס)',
        ),
        (id: 6356, oldTitle: 'שות אהל משה', title: 'שו"ת אהל משה (קרינס)'),
        (id: 6356, oldTitle: 'שות אהל משה', title: 'שו״ת אהל משה'),
      ]) {
        test(
          'שם סדרה שמור פותח רק את הספר הרשמי המאומת (#6234): ${rename.oldTitle} → ${rename.title}',
          () async {
            await insertBookFor(repo: seforimRepo, title: rename.title);
            expect(await resolvedTitle(rename.oldTitle), isNull);
            await seforimRepo.executeRawQuery(
              'UPDATE book SET id = ${rename.id}',
            );

            expect(
              await resolvedTitle(rename.oldTitle, categoryId: 99999),
              rename.title,
            );
            await seforimRepo.executeRawQuery(
              "UPDATE book SET title = 'ספר אחר'",
            );
            expect(await resolvedTitle(rename.oldTitle), isNull);
          },
        );
      }

      test('התאמה מדויקת במסד מאוחר גוברת על כותרת ישנה רשמית', () async {
        await addOfficialRename();
        await insertBookFor(repo: userBooksRepo, title: 'שות באר מרדכי');

        final record = await BookDatabaseResolver.resolveBookInCandidates(
          title: 'שות באר מרדכי',
          candidates: officialThenUser(),
        );

        expect(record?.source, BookSource.user);
        expect(record?.book.title, 'שות באר מרדכי');
      });

      test('כותרת ישנה מוצאת רק את המזהה הרשמי מהדלתא', () async {
        await insertBookFor(repo: seforimRepo, title: 'שו״ת באר מרדכי');
        expect(await resolvedTitle('שות באר מרדכי'), isNull);
        await seforimRepo.executeRawQuery('UPDATE book SET id = 7458');
        expect(await resolvedTitle('שות באר מרדכי'), 'שו״ת באר מרדכי');
        expect(await resolvedTitle('שו"ת באר מרדכי'), isNull);
      });

      test('כותרת קודמת של טקסט לא מחליפה בקשת PDF', () async {
        await addOfficialRename();
        final record = await BookDatabaseResolver.resolveBookInCandidates(
          title: 'שות באר מרדכי',
          candidates: officialThenUser(),
          fileType: 'pdf',
        );
        expect(record, isNull);
      });

      test('כותרת קודמת של ספר רשמי לא פונה למסד מצורף', () async {
        await addOfficialRename();
        final record = await BookDatabaseResolver.resolveBookInCandidates(
          title: 'שות באר מרדכי',
          candidates: [
            ResolvedBookRepositoryCandidate(
              repository: seforimRepo,
              source: BookSource.attached('review'),
            ),
          ],
        );
        expect(record, isNull);
      });

      test('התאמה מדויקת גוברת על התאמה בלי גרשיים', () async {
        await insertBookFor(
          repo: seforimRepo,
          title: 'שו״ת חכם',
          categoryTitle: 'א',
        );
        final plainCategoryId = await insertBookFor(
          repo: seforimRepo,
          title: 'שות חכם',
          categoryTitle: 'ב',
        );

        expect(await resolvedTitle('שות חכם'), 'שות חכם');
        expect(
          await resolvedTitle('שות חכם', categoryId: plainCategoryId),
          'שות חכם',
        );
      });

      test('כמה מועמדים בלי קטגוריה מכריעה — לא מנחשים', () async {
        final quotedCategoryId = await insertBookFor(
          repo: seforimRepo,
          title: 'שו״ת דברי חיים',
          categoryTitle: 'א',
        );
        await insertBookFor(
          repo: seforimRepo,
          title: 'שו"ת דברי חיים',
          categoryTitle: 'ב',
        );

        expect(await resolvedTitle('שות דברי חיים'), isNull);
        expect(
          await resolvedTitle('שות דברי חיים', categoryId: quotedCategoryId),
          isNull,
        );
      });
    });

    group('responsa title chain (#5950)', () {
      const oldTitle = 'מהרם לובלין';
      const intermediateTitle = 'מהר״ם לובלין';
      const currentTitle = 'שו״ת מהר״ם לובלין';

      setUp(() async {
        await insertBookFor(repo: seforimRepo, title: currentTitle);
        await seforimRepo.executeRawQuery('UPDATE book SET id = 6292');
      });

      Future<ResolvedDbBookRecord?> resolve(
        String title, {
        String? fileType,
      }) => BookDatabaseResolver.resolveBookInCandidates(
        title: title,
        fileType: fileType,
        candidates: [
          ResolvedBookRepositoryCandidate(
            repository: seforimRepo,
            source: BookSource.official,
          ),
          ResolvedBookRepositoryCandidate(
            repository: userBooksRepo,
            source: BookSource.user,
          ),
        ],
      );

      test('both saved titles reach the same official book', () async {
        for (final title in [oldTitle, intermediateTitle, currentTitle]) {
          final record = await resolve(title);
          expect(record?.book.id, 6292);
          expect(record?.book.title, currentTitle);
          expect(record?.source, BookSource.official);
          expect(record?.repository, same(seforimRepo));
        }
      });

      test('intermediate catalogs still open the earlier title', () async {
        await seforimRepo.executeRawQuery(
          "UPDATE book SET title = '$intermediateTitle' WHERE id = 6292",
        );
        expect((await resolve(oldTitle))?.book.title, intermediateTitle);
        expect((await resolve(intermediateTitle))?.book.id, 6292);
        await seforimRepo.executeRawQuery(
          "UPDATE book SET title = '$currentTitle' WHERE id = 6292",
        );
        expect((await resolve(oldTitle))?.book.title, currentTitle);
        expect((await resolve(intermediateTitle))?.book.title, currentTitle);
      });

      test('the target title under a different ID is not an alias', () async {
        await seforimRepo.executeRawQuery('UPDATE book SET id = 6293');
        expect(await resolve(oldTitle), isNull);
        expect(await resolve(intermediateTitle), isNull);
      });

      test('the expected ID with an unrelated title is not an alias', () async {
        await seforimRepo.executeRawQuery(
          "UPDATE book SET title = 'ספר אחר' WHERE id = 6292",
        );
        expect(await resolve(oldTitle), isNull);
        expect(await resolve(intermediateTitle), isNull);
      });

      for (final source in [BookSource.user, BookSource.attached('fixture')]) {
        test('an alias does not retarget a $source candidate', () async {
          final record = await BookDatabaseResolver.resolveLegacyOfficialBook(
            oldTitle,
            [
              ResolvedBookRepositoryCandidate(
                repository: seforimRepo,
                source: source,
              ),
            ],
          );
          expect(record, isNull);
        });
      }

      test('an exact personal book keeps the earlier title', () async {
        await insertBookFor(repo: userBooksRepo, title: oldTitle);
        final record = await resolve(oldTitle);
        expect(record?.book.title, oldTitle);
        expect(record?.source, BookSource.user);
      });

      test('a reused intermediate title belongs to its exact book', () async {
        await insertBookFor(
          repo: seforimRepo,
          title: intermediateTitle,
          categoryTitle: 'another category',
        );
        final record = await resolve(intermediateTitle);
        expect(record?.book.title, intermediateTitle);
        expect(record?.book.id, isNot(6292));
      });

      test('text aliases do not replace a saved PDF request', () async {
        expect(await resolve(oldTitle, fileType: 'pdf'), isNull);
        expect(await resolve(intermediateTitle, fileType: 'pdf'), isNull);
      });
    });
  });

  group('BookDatabaseResolver — integration (resolveBook / resolveBookById)', () {
    late Directory tempDir;
    late String libraryPath;
    late String dataRootPath;
    late MyDatabase seforimDb;
    late SeforimRepository seforimRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('otzaria-resolver-int-');
      libraryPath = path.join(tempDir.path, 'library');
      dataRootPath = path.join(tempDir.path, 'data_root');
      await Directory(libraryPath).create(recursive: true);

      await Settings.init(cacheProvider: MemoryCacheProvider());
      AppPaths.debugOverrideDataRootPath(dataRootPath);
      await UserBooksDatabaseHolder.instance.close();

      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        libraryPath,
      );
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        '',
      );

      final dbPath = path.join(libraryPath, DatabaseConstants.databaseFileName);
      seforimDb = MyDatabase.withPath(dbPath);
      seforimRepo = SeforimRepository(seforimDb);
      await seforimRepo.ensureInitialized();
      // נדאג ש-SqliteDataProvider יעלה מחדש עם ה-DB הטסטי
      await SqliteDataProvider.instance.dispose();
      await SqliteDataProvider.instance.initialize();
    });

    tearDown(() async {
      await SqliteDataProvider.instance.dispose();
      await UserBooksDatabaseHolder.instance.close();
      seforimDb.close();
      AppPaths.debugOverrideDataRootPath(null);
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'resolveBook ללא preferSource: מוצא קודם ב-seforim ולא יוצר user_books.db',
      () async {
        final catId = await seforimRepo.insertCategory(
          const migration_models.Category(title: 'תורה'),
        );
        final sourceId = await seforimRepo.insertSource('test', -1);
        await seforimRepo.insertBook(
          migration_models.Book(
            categoryId: catId,
            sourceId: sourceId,
            title: 'בראשית',
            fileType: 'txt',
          ),
        );

        final resolved = await BookDatabaseResolver.resolveBook(
          title: 'בראשית',
        );

        expect(resolved, isNotNull);
        expect(resolved!.book.title, 'בראשית');
        expect(resolved.source, BookSource.official);
        expect(
          await File(await AppPaths.resolveUserBooksDbPath()).exists(),
          isFalse,
          reason:
              'אין צורך ב-user_books.db כשהספר נמצא ב-seforim ולא ביקשנו אחרת',
        );
      },
    );

    test('מסד מצורף אינו נופל לספר רשמי בשם זהה', () async {
      final catId = await seforimRepo.insertCategory(
        const migration_models.Category(title: 'תורה'),
      );
      final sourceId = await seforimRepo.insertSource('test', -1);
      final bookId = await seforimRepo.insertBook(
        migration_models.Book(
          categoryId: catId,
          sourceId: sourceId,
          title: 'בראשית',
          fileType: 'txt',
        ),
      );
      final attached = BookSource.attached('lib');

      expect(
        await BookDatabaseResolver.resolveBook(
          title: 'בראשית',
          preferSource: attached,
        ),
        isNull,
      );
      expect(
        await BookDatabaseResolver.resolveBookById(bookId, source: attached),
        isNull,
      );
    });

    test(
      'אודות ספר מאוצר החכמה אינו מציג ספר אוצריא בשם זהה (issue #2870)',
      () async {
        await seforimRepo.insertBook(
          migration_models.Book(
            categoryId: await seforimRepo.insertCategory(
              const migration_models.Category(title: 'מוסר'),
            ),
            sourceId: await seforimRepo.insertSource('אוצריא', -1),
            title: 'אור הצפון',
            heDesc: 'תיאור הספר של אוצריא',
          ),
        );

        final info = await BookDetailsService().getBookInformation(
          ExternalLibraryBook(
            title: 'אור הצפון',
            id: 7,
            link: 'https://tablet.otzar.org/book/book.php?book=7',
            externalLibraryId: 'oh:7',
          ),
        );

        expect(info.databaseBook, isNull);
        expect(info.source, isNull);
        expect(info.fullDescription, isNull);
        expect(
          info.fileDetails['נתיב הקובץ'],
          BookDetailsService.bookNotFoundText,
        );
      },
    );

    test(
      'resolveBook עם preferSource=user מאתר ספר ב-user_books.db',
      () async {
        // יוצרים user_books.db ומכניסים אליו ספר.
        final userBooksRepo = await UserBooksDatabaseHolder.instance.repository;
        final catId = await userBooksRepo.insertCategory(
          const migration_models.Category(title: 'ספרים אישיים'),
        );
        final sourceId = await userBooksRepo.insertSource('Personal::test', -1);
        await userBooksRepo.insertBook(
          migration_models.Book(
            categoryId: catId,
            sourceId: sourceId,
            title: 'ספר אישי',
            fileType: 'txt',
          ),
        );

        final resolved = await BookDatabaseResolver.resolveBook(
          title: 'ספר אישי',
          preferSource: BookSource.user,
        );

        expect(resolved, isNotNull);
        expect(resolved!.book.title, 'ספר אישי');
        expect(
          resolved.source,
          BookSource.user,
          reason: 'preferSource=user מחפש קודם ב-user_books',
        );
      },
    );

    test(
      'resolveBook עם officialOnly לא נופל לספר אישי בעל אותה כותרת',
      () async {
        final userBooksRepo = await UserBooksDatabaseHolder.instance.repository;
        final catId = await userBooksRepo.insertCategory(
          const migration_models.Category(title: 'ספרים אישיים'),
        );
        final sourceId = await userBooksRepo.insertSource('Personal::test', -1);
        await userBooksRepo.insertBook(
          migration_models.Book(
            categoryId: catId,
            sourceId: sourceId,
            title: 'מילון אישי',
            fileType: 'txt',
          ),
        );

        final resolved = await BookDatabaseResolver.resolveBook(
          title: 'מילון אישי',
          officialOnly: true,
        );

        expect(resolved, isNull);
      },
    );

    test('resolveBookById עם מקור אישי מחפש רק ב-user_books', () async {
      // ב-seforim וב-user_books נוצרים ספרים נפרדים. ה-AUTOINCREMENT יקצה
      // לכל אחד id משלו — שומרים את שני המזהים כדי לבדוק שכל DB מחזיר את שלו.
      final seforimCat = await seforimRepo.insertCategory(
        const migration_models.Category(title: 'רשמי'),
      );
      final seforimSource = await seforimRepo.insertSource('seforim', -1);
      final seforimBookId = await seforimRepo.insertBook(
        migration_models.Book(
          categoryId: seforimCat,
          sourceId: seforimSource,
          title: 'בעולם הרשמי',
          fileType: 'txt',
        ),
      );

      final userBooksRepo = await UserBooksDatabaseHolder.instance.repository;
      final userCat = await userBooksRepo.insertCategory(
        const migration_models.Category(title: 'ספרים אישיים'),
      );
      final userSource = await userBooksRepo.insertSource('Personal::dup', -1);
      final userBookId = await userBooksRepo.insertBook(
        migration_models.Book(
          categoryId: userCat,
          sourceId: userSource,
          title: 'בעולם האישי',
          fileType: 'txt',
        ),
      );

      final fromUser = await BookDatabaseResolver.resolveBookById(
        userBookId,
        source: BookSource.user,
      );
      expect(fromUser, isNotNull);
      expect(fromUser!.book.title, 'בעולם האישי');
      expect(fromUser.source, BookSource.user);

      final fromOfficial = await BookDatabaseResolver.resolveBookById(
        seforimBookId,
      );
      expect(fromOfficial, isNotNull);
      expect(fromOfficial!.book.title, 'בעולם הרשמי');
      expect(fromOfficial.source, BookSource.official);
    });

    test(
      'resolveBookById עם מקור אישי ובלי user_books.db מחזיר null',
      () async {
        // לא יצרנו user_books.db; resolveDbPath יחזיר נתיב לקובץ שלא קיים.
        final dbPath = await AppPaths.resolveUserBooksDbPath();
        expect(
          await File(dbPath).exists(),
          isFalse,
          reason: 'הטסט מסתמך על כך שאין user_books.db',
        );

        final result = await BookDatabaseResolver.resolveBookById(
          42,
          source: BookSource.user,
        );

        expect(result, isNull);
      },
    );
  });
}
