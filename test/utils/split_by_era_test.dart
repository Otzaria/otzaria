import 'dart:async';
import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart';
import 'package:otzaria/migration/models/category.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria-split-era-');
    dbPath = p.join(tempDir.path, 'seforim.db');
    final seforimDb = MyDatabase.withPath(dbPath);
    final repo = SeforimRepository(seforimDb);
    await repo.ensureInitialized();

    final catId = await repo.insertCategory(const Category(title: 'ק'));
    final srcId = await repo.insertSource('s', -1);
    final rambamId = await repo.insertBook(
      Book(
        id: 0,
        categoryId: catId,
        sourceId: srcId,
        title: 'רמב"ם',
        fileType: 'txt',
      ),
    );
    final chinuchId = await repo.insertBook(
      Book(
        id: 0,
        categoryId: catId,
        sourceId: srcId,
        title: 'ספר החינוך',
        fileType: 'txt',
      ),
    );

    final gaonId = await repo.insertBook(
      Book(
        id: 0,
        categoryId: catId,
        sourceId: srcId,
        title: 'האמונות והדעות',
        fileType: 'txt',
      ),
    );
    final laterId = await repo.insertBook(
      Book(
        id: 0,
        categoryId: catId,
        sourceId: srcId,
        title: 'דברי גאונים',
        fileType: 'txt',
      ),
    );

    final db = await seforimDb.database;
    db.execute(
      "INSERT INTO generation (id, name) VALUES "
      "(1, 'ראשונים'), (2, 'אחרונים'), (3, 'גאונים')",
    );
    db.execute(
      'INSERT INTO book_generation (bookId, generationId) VALUES (?, 1)',
      [rambamId],
    );
    db.execute(
      'INSERT INTO book_generation (bookId, generationId) VALUES (?, 1)',
      [chinuchId],
    );

    db.execute(
      'INSERT INTO book_generation (bookId, generationId) VALUES (?, 3)',
      [gaonId],
    );
    db.execute(
      'INSERT INTO book_generation (bookId, generationId) VALUES (?, 2)',
      [laterId],
    );

    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      dbPath,
    );
    clearCommentatorOrderCache();
    if (SqliteDataProvider.instance.isInitialized) {
      await SqliteDataProvider.instance.dispose();
    }
    seforimDb.close();
  });

  tearDown(() async {
    clearCommentatorOrderCache();
    await SqliteDataProvider.instance.dispose();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test(
    'ממיין ספרים תחת "ראשונים" לפי הדור ב-DB, וספר לא-מתויג ל"מפרשים נוספים"',
    () async {
      final result = await splitByEra(
        ['רמב"ם', 'ספר החינוך', 'ספר שאינו קיים ב-DB'],
      );

      expect(result['ראשונים'], containsAll(['רמב"ם', 'ספר החינוך']));
      expect(result['מפרשים נוספים'], contains('ספר שאינו קיים ב-DB'));
      final totalAssigned = result.values.fold<int>(
        0,
        (sum, list) => sum + list.length,
      );
      expect(totalAssigned, 3);
    },
  );

  test(
    'קריאה חוזרת עם אותו קלט משתמשת ב-cache ואינה קוראת שוב מה-DB',
    () async {
      final first = await splitByEra(['רמב"ם']);
      expect(first['ראשונים'], contains('רמב"ם'));

      await SqliteDataProvider.instance.dispose();
      final mutationDb = MyDatabase.withPath(dbPath);
      final db = await mutationDb.database;
      db.execute(
        "UPDATE book_generation SET generationId = 2 WHERE bookId = "
        "(SELECT id FROM book WHERE title = 'רמב\"ם')",
      );
      mutationDb.close();

      final second = await splitByEra(['רמב"ם']);
      expect(
        second['ראשונים'],
        contains('רמב"ם'),
        reason: 'לא אמורה להיטען מחדש בלי clearCommentatorOrderCache',
      );

      clearCommentatorOrderCache();
      final third = await splitByEra(['רמב"ם']);
      expect(third['אחרונים'], contains('רמב"ם'));
    },
  );

  test('גאונים הם דור עצמאי לפי הנתונים, ולא לפי שם הספר', () async {
    final groups = await splitByEra([
      'רמב"ם',
      'האמונות והדעות',
      'דברי גאונים',
      'גאונים לא מזוהים',
    ]);
    expect(groups['גאונים'], ['האמונות והדעות']);
    expect(groups['ראשונים'], ['רמב"ם']);
    expect(groups['אחרונים'], ['דברי גאונים']);
    expect(groups['מפרשים נוספים'], ['גאונים לא מזוהים']);
    expect(groups.values.expand((titles) => titles), hasLength(4));
  });

  test('סינון דור מקבל גאונים ומסרב לשיוך ראשונים הישן', () async {
    expect(await hasTopic('האמונות והדעות', 'גאונים'), isTrue);
    expect(await hasTopic('האמונות והדעות', 'ראשונים'), isFalse);
    expect(await hasTopic('דברי גאונים', 'גאונים'), isFalse);
    expect(await hasTopic('רמב"ם', 'ראשונים'), isTrue);
  });

  test('טעינה חוזרת לאחר עדכון הקטלוג מעבירה ספר לגאונים', () async {
    final before = await splitByEra(['רמב"ם']);
    expect(before['ראשונים'], ['רמב"ם']);
    await SqliteDataProvider.instance.dispose();
    final mutationDb = MyDatabase.withPath(dbPath);
    try {
      final db = await mutationDb.database;
      db.execute(
        'UPDATE book_generation SET generationId = 3 WHERE bookId = '
        '(SELECT id FROM book WHERE title = ?)',
        ['רמב"ם'],
      );
    } finally {
      mutationDb.close();
    }
    clearCommentatorOrderCache();
    final after = await splitByEra(['רמב"ם']);
    expect(after['גאונים'], ['רמב"ם']);
    expect(after['ראשונים'], isNot(contains('רמב"ם')));
  });
  test('מאגר משתמש שנסגר אינו מקבע דור שגוי ואינו טוען שוב את הרשמי', () async {
    const title = 'מפרש ממסד המשתמש בלבד';
    final holder = UserBooksDatabaseHolder.instance;
    final dataRoot = AppPaths.cachedDataRootPath;
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    final reopened = Completer<void>();
    addTearDown(() async {
      if (!reopened.isCompleted) reopened.complete();
      await holder.close();
      CommentaryService.clearEraCache();
      AppPaths.debugOverrideDataRootPath(dataRoot);
    });
    CommentaryService.clearEraCache();
    expect((await splitByEra(['רמב"ם']))['ראשונים'], ['רמב"ם']);
    final userRepo = await holder.repository;
    final userDb = await userRepo.database.database;
    final userCategory = await userRepo.insertCategory(
      const Category(title: 'ספרי משתמש'),
    );
    final userSource = await userRepo.insertSource('user', -1);
    final bookId = await userRepo.insertBook(
      Book(
        id: 0,
        categoryId: userCategory,
        sourceId: userSource,
        title: title,
        fileType: 'txt',
      ),
    );
    userDb.execute("INSERT INTO generation (id, name) VALUES (90, 'גאונים')");
    userDb.execute(
      'INSERT INTO book_generation (bookId, generationId) VALUES (?, 90)',
      [bookId],
    );

    final close = holder.close(reopenAfter: reopened.future);
    await CommentaryService.preloadEras([title], source: BookSource.official);
    final pending = await splitByEraWithStatus([
      title,
    ], source: BookSource.user);
    expect(pending.cacheable, isFalse);
    expect(pending.byEra['מפרשים נוספים'], [title]);
    await close;

    final mutationDb = MyDatabase.withPath(dbPath);
    try {
      final db = await mutationDb.database;
      db.execute(
        "UPDATE book_generation SET generationId = 2 WHERE bookId = "
        "(SELECT id FROM book WHERE title = ?)",
        ['רמב"ם'],
      );
    } finally {
      mutationDb.close();
    }
    reopened.complete();
    await holder.repository;
    await CommentaryService.preloadEras([title], source: BookSource.user);
    expect(
      CommentaryService.getCachedBookEra(title, source: BookSource.user),
      CommentaryEra.geonim,
    );
    expect((await splitByEra(['רמב"ם']))['ראשונים'], ['רמב"ם']);
  });
}
