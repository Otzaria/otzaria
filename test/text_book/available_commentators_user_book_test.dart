import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/migration/models/line.dart' as migration_models;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:path/path.dart' as path;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  // רגרסיה: ספרים אישיים הציגו מפרשים של בראשית כי dbBook.id מ-user_books.db
  // (שמתחיל מ-1) שימש לשאילתה ב-seforim.db, שבו id=1 הוא בראשית.
  group('getAvailableCommentators — ספרים אישיים', () {
    late Directory tempDir;
    late MyDatabase seforimDb;
    late SeforimRepository seforimRepo;
    late TextBookRepository repository;
    late int bereshitCategoryId;
    late int bereshitId;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'otzaria-commentators-test-',
      );
      seforimDb = MyDatabase.withPath(path.join(tempDir.path, 'seforim.db'));
      seforimRepo = SeforimRepository(seforimDb);
      await seforimRepo.ensureInitialized();

      // שתול ב-seforim.db: קטגוריה "תנ"ך" + ספר "בראשית" + שורה + מפרש "רש"י"
      bereshitCategoryId = await seforimRepo.insertCategory(
        const migration_models.Category(title: 'תנ"ך', level: 0),
      );
      final sourceId = await seforimRepo.insertSource('official', 1);

      bereshitId = await seforimRepo.insertBook(
        migration_models.Book(
          categoryId: bereshitCategoryId,
          sourceId: sourceId,
          title: 'בראשית',
          fileType: 'txt',
        ),
      );

      final rashiId = await seforimRepo.insertBook(
        migration_models.Book(
          categoryId: bereshitCategoryId,
          sourceId: sourceId,
          title: 'רש"י על בראשית',
          fileType: 'txt',
        ),
      );

      final sourceLineId = await seforimRepo.insertLine(
        migration_models.Line(
          bookId: bereshitId,
          lineIndex: 0,
          content: 'בראשית ברא',
        ),
      );
      final targetLineId = await seforimRepo.insertLine(
        migration_models.Line(
          bookId: rashiId,
          lineIndex: 0,
          content: 'פירוש רש"י',
        ),
      );

      // יש לוודא שסוג הקישור 'COMMENTARY' (אותיות גדולות, כפי שנוצר ב-initializeConnectionTypes)
      // קיים ב-cache לפני הכנסת הקישור, כדי שהשאילתה selectCommentatorsByBook תמצאו.
      final commentaryTypeId = await seforimRepo.getOrCreateConnectionType(
        'COMMENTARY',
      );
      final db = await seforimDb.database;
      db.execute(
        'INSERT INTO link (sourceBookId, targetBookId, sourceLineId, targetLineId, connectionTypeId) '
        'VALUES (?, ?, ?, ?, ?)',
        [bereshitId, rashiId, sourceLineId, targetLineId, commentaryTypeId],
      );

      final provider = SqliteDataProvider.withRepository(seforimRepo);
      repository = TextBookRepository(
        fileSystem: FileSystemData.instance,
        sqliteProvider: provider,
      );
    });

    tearDown(() async {
      seforimDb.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'ספר אישי עם categoryId=1 מחזיר ריק — לא המפרשים של ספר 1 ב-seforim.db',
      () async {
        // ספר אישי: categoryId=1 ב-user_books.db — אותו ID כמו בראשית ב-seforim.db.
        // ללא התיקון, הקריאה ל-seforim.db עם id=1 תחזיר את מפרשי בראשית.
        final userBook = TextBook(
          title: 'הספר שלי',
          source: BookSource.user,
          categoryId: 1,
        );

        final commentators = await repository.getAvailableCommentators(
          userBook,
        );

        expect(
          commentators,
          isEmpty,
          reason: 'ספר אישי לא צריך להחזיר מפרשים מ-seforim.db',
        );
      },
    );

    test(
      'ספר רשמי שנמצא ב-DB מחזיר את המפרשים שלו',
      () async {
        final officialBook = TextBook(
          title: 'בראשית',
          source: BookSource.official,
          categoryId: bereshitCategoryId,
          fileType: 'txt',
        );

        final commentators = await repository.getAvailableCommentators(
          officialBook,
        );

        expect(
          commentators,
          contains('רש"י על בראשית'),
          reason: 'ספר רשמי צריך להחזיר את מפרשיו מה-DB',
        );
      },
    );

    test('מקור מפרש נקבע לפי היעד ומשותף לכותרת רק כשהוא יחיד', () async {
      final holder = UserBooksDatabaseHolder.instance;
      final previousRoot = AppPaths.cachedDataRootPath;
      await holder.close();
      AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
      addTearDown(() async {
        await holder.close();
        AppPaths.debugOverrideDataRootPath(previousRoot);
      });

      final userDb = (await holder.repository).database;
      final raw = await userDb.database;
      raw.execute('PRAGMA foreign_keys = OFF');
      raw.execute(
        'INSERT INTO book (categoryId, sourceId, title) VALUES (1, 1, ?)',
        ['רש"י על בראשית'],
      );
      raw.execute(
        'INSERT INTO book (categoryId, sourceId, title) VALUES (1, 1, ?)',
        ['חידושים אישיים'],
      );
      await UserContentRepository(userDb).replaceUserLinks([
        for (final title in ['רש"י על בראשית', 'חידושים אישיים'])
          UserLinkRecord(
            sourceTitle: title,
            sourceIsUserBook: true,
            sourceLineIndex: 0,
            targetTitle: 'בראשית',
            targetIsUserBook: false,
            targetLineIndex: 0,
            connectionType: LinkTypes.source,
          ),
        const UserLinkRecord(
          sourceTitle: 'בראשית',
          sourceIsUserBook: false,
          sourceLineIndex: 0,
          targetTitle: 'מפרש מצורף',
          targetIsUserBook: false,
          targetDb: 'other',
          targetLineIndex: 0,
          connectionType: LinkTypes.commentary,
        ),
        const UserLinkRecord(
          sourceTitle: 'בראשית',
          sourceIsUserBook: false,
          sourceLineIndex: 0,
          targetTitle: 'מפרש רשמי בקישור',
          targetIsUserBook: false,
          targetLineIndex: 0,
          connectionType: LinkTypes.commentary,
        ),
      ]);

      final result = await repository.getCommentatorsDetailed(
        TextBook(title: 'בראשית', categoryId: bereshitCategoryId),
      );
      expect(
        {for (final item in result.commentators) item.title: item.source},
        {
          'רש"י על בראשית': null,
          'חידושים אישיים': BookSource.user,
          'מפרש מצורף': BookSource.attached('other'),
          'מפרש רשמי בקישור': BookSource.official,
        },
      );
    });

    test(
      'ספר גדול (מעל 100 שורות): מפרש עם פחות מ-10 קישורים מסומן כנדיר',
      () async {
        await seforimRepo.updateBookTotalLines(bereshitId, 500);

        final officialBook = TextBook(
          title: 'בראשית',
          source: BookSource.official,
          categoryId: bereshitCategoryId,
          fileType: 'txt',
        );

        final result = await repository.getCommentatorsWithRarity(officialBook);

        expect(
          result.all,
          contains('רש"י על בראשית'),
          reason: 'המפרש עדיין זמין (יוצג פר-שורה)',
        );
        expect(
          result.rare,
          contains('רש"י על בראשית'),
          reason: 'קישור בודד (<10) בספר מעל 100 שורות — נדיר',
        );
      },
    );

    test(
      'ספר גדול: מפרש שמצהיר על הספר כבסיס שלו אינו נדיר גם עם מעט קישורים',
      () async {
        // #5539: מלחמת השם על רי"ף ביצה (8 קישורים) נעלם מצורת הדף כנדיר.
        await seforimRepo.updateBookTotalLines(bereshitId, 500);
        final db = await seforimDb.database;
        db.execute(
          'CREATE TABLE book_base_text (bookId INTEGER NOT NULL, '
          'baseBookId INTEGER NOT NULL, PRIMARY KEY (bookId, baseBookId))',
        );
        db.execute(
          'INSERT INTO book_base_text (bookId, baseBookId) '
          'SELECT id, ? FROM book WHERE title = ?',
          [bereshitId, 'רש"י על בראשית'],
        );

        final officialBook = TextBook(
          title: 'בראשית',
          source: BookSource.official,
          categoryId: bereshitCategoryId,
          fileType: 'txt',
        );

        final result = await repository.getCommentatorsWithRarity(officialBook);

        expect(result.all, contains('רש"י על בראשית'));
        expect(result.rare, isEmpty);
      },
    );

    test(
      'ספר קטן (עד 100 שורות): אין מפרשים נדירים',
      () async {
        await seforimRepo.updateBookTotalLines(bereshitId, 50);

        final officialBook = TextBook(
          title: 'בראשית',
          source: BookSource.official,
          categoryId: bereshitCategoryId,
          fileType: 'txt',
        );

        final result = await repository.getCommentatorsWithRarity(officialBook);

        expect(result.rare, isEmpty);
      },
    );
  });
}
