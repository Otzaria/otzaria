import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/models/book.dart';
import 'package:otzaria/migration/models/category.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/sync/background_db_sync_worker.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_sidecar_sync.dart';
import 'package:path/path.dart' as p;

import '../../helpers/seforim_fixture_db.dart';
import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;
  late String userBooksDbPath;
  late MyDatabase database;
  late MyDatabase userBooksDatabase;
  late SeforimRepository repository;
  late SeforimRepository userBooksRepository;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final previousRegistry = AttachedLibraryRegistry.instance;
    AttachedLibraryRegistry.instance = AttachedLibraryRegistry();
    addTearDown(() => AttachedLibraryRegistry.instance = previousRegistry);
    tempDir = await Directory.systemTemp.createTemp('otzaria-worker-test-');
    dbPath = p.join(tempDir.path, 'test.db');
    userBooksDbPath = p.join(tempDir.path, 'user_books.db');

    database = MyDatabase.withPath(dbPath);
    repository = SeforimRepository(database);
    await repository.ensureInitialized();

    userBooksDatabase = MyDatabase.withPath(userBooksDbPath);
    userBooksRepository = SeforimRepository(userBooksDatabase);
    await userBooksRepository.ensureInitialized();
  });

  tearDown(() async {
    database.close();
    userBooksDatabase.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  // ── helpers ───────────────────────────────────────────────────────────────

  /// Creates a custom folder containing one txt file.
  /// Returns the folder path.
  Future<String> makeFolder(String folderName, String bookTitle) async {
    final folderPath = p.join(tempDir.path, folderName);
    await Directory(folderPath).create(recursive: true);
    await File(
      p.join(folderPath, '$bookTitle.txt'),
    ).writeAsString('\n<h1>פרק א</h1>\nשורת תוכן ראשונה\n', flush: true);
    return folderPath;
  }

  // ── sync worker ───────────────────────────────────────────────────────────

  group('runCustomFoldersDbSyncInIsolate', () {
    test('סריקה שקטה משאירה את הדיווח הראשון לסריקה ידנית', () async {
      final folderPath = await makeFolder('תיקייה עם כשל', 'ספר תקין');
      File(p.join(folderPath, 'תשובה.doc'))
          .writeAsStringSync('<html>שלום</html>');
      final folders = [
        CustomFolder(path: folderPath, addedAt: DateTime(2026, 1, 1)),
      ];

      Future<FileSyncResult> scan({bool rememberNew = true}) =>
          runCustomFoldersDbSyncInIsolate(
            dbPath: dbPath,
            userBooksDbPath: userBooksDbPath,
            customFolders: folders,
            attachedLibraries: const [],
            rememberNewScanFailures: rememberNew,
          );

      expect((await scan(rememberNew: false)).errors, hasLength(1));
      expect((await scan()).errors, hasLength(1));
      expect((await scan(rememberNew: false)).errors, isEmpty);
      expect((await scan()).errors, isEmpty);
    });

    test('addToDatabase=true: ספר נוצר ב-DB עם filePath=null', () async {
      final folderPath = await makeFolder('תיקייה-א', 'ספר-א');

      final result = await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: folderPath,
            addToDatabase: true,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      expect(result.errors, isEmpty, reason: 'אין שגיאות');
      expect(result.addedBooks, greaterThan(0), reason: 'ספר נוסף');

      final personalCat = (await userBooksRepository.getRootCategories())
          .where((c) => c.title == 'ספרים אישיים')
          .firstOrNull;
      expect(personalCat, isNotNull);

      final folderCat = await userBooksRepository.getCategoryByTitleAndParent(
        p.basename(folderPath),
        personalCat!.id,
      );
      expect(folderCat, isNotNull);

      final books = await userBooksRepository.getBooksByCategory(folderCat!.id);
      expect(books, hasLength(1));
      expect(books.first.title, 'ספר-א');
      // txt + addToDatabase=true → content stored in DB → generator nulls filePath
      expect(
        books.first.filePath,
        isNull,
        reason: 'addToDatabase=true עבור txt → filePath חייב להיות null',
      );
    });

    test('addToDatabase=false: ספר נשמר כ-file-backed', () async {
      final folderPath = await makeFolder('תיקייה-ב', 'ספר-ב');

      final result = await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: folderPath,
            addToDatabase: false,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      expect(result.errors, isEmpty);

      final personalCat = (await userBooksRepository.getRootCategories())
          .where((c) => c.title == 'ספרים אישיים')
          .firstOrNull;
      final folderCat = await userBooksRepository.getCategoryByTitleAndParent(
        p.basename(folderPath),
        personalCat!.id,
      );
      final books = await userBooksRepository.getBooksByCategory(folderCat!.id);
      expect(
        books.first.isFileBacked,
        isTrue,
        reason: 'addToDatabase=false → ספר חיצוני',
      );
    });

    test('סנכרון תיקייה פעמיים אינו מכפיל ספר '
        '(existence check מול user_books, לא seforim)', () async {
      final folderPath = await makeFolder('תיקייה-dup', 'ספר-dup');
      final folders = [
        CustomFolder(
          path: folderPath,
          addToDatabase: true,
          addedAt: DateTime(2026, 1, 1),
        ),
      ];

      await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: folders,
      );
      // סנכרון שני: ה-existence check חייב למצוא את הספר ב-user_books ולא
      // להוסיף כפיל (לפני התיקון הבדיקה פנתה ל-seforim ולא מצאה אותו).
      await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: folders,
      );

      final personalCat = (await userBooksRepository.getRootCategories())
          .firstWhere((c) => c.title == 'ספרים אישיים');
      final folderCat = await userBooksRepository.getCategoryByTitleAndParent(
        p.basename(folderPath),
        personalCat.id,
      );
      final books = await userBooksRepository.getBooksByCategory(folderCat!.id);
      expect(
        books,
        hasLength(1),
        reason: 'סנכרון חוזר לא מכפיל — הספר נמצא דרך user_books',
      );
    });

    test('קובצי קישורים ב-worker נפתרים מול המסדים המצורפים (#7842)', () async {
      final attachedDir = Directory(p.join(tempDir.path, 'attached'))
        ..createSync();
      final attachedPath = SeforimFixtureDb.create(
        attachedDir,
        SeforimFixtureVariant.full,
      );
      final raw = sqlite3.sqlite3.open(attachedPath);
      raw.execute("UPDATE book SET title = 'ספר מצורף' WHERE id = 1");
      raw.close();
      await const AttachedLibraryStore().saveLibraries([
        AttachedLibrary(
          slug: 'my-db',
          displayName: 'ספרייה מצורפת',
          path: attachedPath,
          addedAt: DateTime(2026, 1, 1),
        ),
      ]);

      final folderPath = await makeFolder('תיקייה-מצורף', 'מגילה');
      final sidecar = File(p.join(folderPath, 'מגילה_links.json'))
        ..writeAsStringSync(
          '[{"line_index_1": 2, "line_index_2": 1, '
          '"heRef_2": "ספר מצורף א", "path_2": "ספר מצורף.txt", '
          '"Conection Type": "linker"}]',
        );

      final result = await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: folderPath,
            addToDatabase: true,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      expect(result.errors, isEmpty);
      final repo = UserContentRepository(userBooksDatabase);
      expect(
        await repo.forwardUserLinks(
          'ספר מצורף',
          sourceIsUserBook: false,
          sourceDb: 'my-db',
        ),
        hasLength(1),
      );

      // אותה חותמת כמו בסריקה מה-UI: הקובץ אינו נקלט מחדש.
      final signature = await repo.sidecarSignature(sidecar.path);
      expect(signature, isNotNull);
      expect(
        await UserSidecarSync.applyForFolder(
          userDb: userBooksDatabase,
          folderPath: folderPath,
          officialRepository: repository,
        ),
        isEmpty,
      );
      expect(await repo.sidecarSignature(sidecar.path), signature);
    });

    test('בלי רשימת מסדים מצורפים הקבצים הנלווים אינם נקלטים', () async {
      final folderPath = await makeFolder('תיקייה-דילוג', 'מגילה');
      final sidecar = File(p.join(folderPath, 'מגילה_links.json'))
        ..writeAsStringSync('[]');

      await AttachedLibraryPortability.instance.recordMove(
        p.join(tempDir.path, 'old'),
        p.join(tempDir.path, 'new'),
      );
      expect(AttachedLibraryRegistry.pathsPending, isTrue);

      final result = await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: folderPath,
            addToDatabase: true,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      expect(result.errors, isEmpty);
      expect(result.addedBooks, 1);
      expect(
        await UserContentRepository(
          userBooksDatabase,
        ).sidecarSignature(sidecar.path),
        isNull,
      );
    });

    test('שתי תיקיות באותו worker: שני ספרים נוצרים', () async {
      final f1 = await makeFolder('תיקייה-c1', 'ספר-c1');
      final f2 = await makeFolder('תיקייה-c2', 'ספר-c2');

      final result = await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: f1,
            addToDatabase: false,
            addedAt: DateTime(2026, 1, 1),
          ),
          CustomFolder(
            path: f2,
            addToDatabase: false,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      expect(result.errors, isEmpty);
      expect(result.addedBooks, equals(2));
    });

    test('onlyFolderPath: רק התיקייה הממוקדת נסרקת, וספרי תיקייה אחרת '
        'שכבר ב-DB אינם נמחקים', () async {
      final f1 = await makeFolder('ממוקדת-א', 'ספר-א');
      final f2 = await makeFolder('ממוקדת-ב', 'ספר-ב');
      final folders = [
        CustomFolder(
          path: f1,
          addToDatabase: false,
          addedAt: DateTime(2026, 1, 1),
        ),
        CustomFolder(
          path: f2,
          addToDatabase: false,
          addedAt: DateTime(2026, 1, 1),
        ),
      ];

      // סנכרון מלא ראשון — שתי התיקיות נכנסות ל-DB.
      await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: folders,
      );

      // ספר חדש בשתי התיקיות; סריקה ממוקדת של f1 בלבד.
      await File(p.join(f1, 'ספר-א2.txt')).writeAsString('תוכן', flush: true);
      await File(p.join(f2, 'ספר-ב2.txt')).writeAsString('תוכן', flush: true);

      final scoped = await runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: folders,
        onlyFolderPath: f1,
      );

      expect(scoped.errors, isEmpty);
      expect(
        scoped.addedBooks,
        equals(1),
        reason: 'רק הספר החדש בתיקייה הממוקדת נוסף',
      );

      // ספרי התיקייה השנייה נשארו ב-DB (לא נמחקו כ"תיקייה שהוסרה").
      final personalCat = (await userBooksRepository.getRootCategories())
          .firstWhere((c) => c.title == 'ספרים אישיים');
      final f2Cat = await userBooksRepository.getCategoryByTitleAndParent(
        p.basename(f2),
        personalCat.id,
      );
      expect(f2Cat, isNotNull);
      final f2Books = await userBooksRepository.getBooksByCategory(f2Cat!.id);
      expect(f2Books, hasLength(1), reason: 'ספרי התיקייה השנייה שרדו');
    });

    test('כשל בפתיחת ה-DB זורק ואינו נבלע (נתיב לא תקין)', () async {
      // נתיב DB לא תקין מפיל את הסנכרון; הכשל חייב להתפשט לקורא.
      await expectLater(
        runCustomFoldersDbSyncInIsolate(
          dbPath: p.join(tempDir.path, 'nonexistent-dir', 'broken.db'),
          userBooksDbPath: p.join(
            tempDir.path,
            'nonexistent-dir',
            'broken_user.db',
          ),
          customFolders: const [],
        ),
        throwsA(anything),
      );
    });
  });

  // ── delete worker ─────────────────────────────────────────────────────────

  group('runDeleteFolderFromDbInIsolate', () {
    test('מוחק קטגוריית תיקייה וספריה', () async {
      final personalCatId = await userBooksRepository.insertCategory(
        const Category(title: 'ספרים אישיים'),
      );
      final folderCatId = await userBooksRepository.insertCategory(
        Category(title: 'תיקיית-מחיקה', parentId: personalCatId, level: 1),
      );
      // שם ה-source חייב להתאים ל-_buildCustomFolderSourceName('test').
      final sourceId = await userBooksRepository.insertSource(
        'Personal::test',
        -1,
      );
      await userBooksRepository.insertBook(
        Book(
          id: 0, // SQLite מקצה דרך AUTOINCREMENT
          categoryId: folderCatId,
          sourceId: sourceId,
          title: 'ספר למחיקה',
          isPersonal: true,
          fileType: 'txt',
        ),
      );
      await userBooksRepository.rebuildCategoryClosure();

      await runDeleteFolderFromDbInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        folderPath: 'test',
      );

      expect(
        await userBooksRepository.getCategory(folderCatId),
        isNull,
        reason: 'קטגוריית התיקייה נמחקה',
      );
      expect(
        await userBooksRepository.getBooksByCategory(folderCatId),
        isEmpty,
        reason: 'ספרי התיקייה נמחקו',
      );
    });

    test('מנקה קטגוריית-אב ריקה לאחר המחיקה', () async {
      final personalCatId = await userBooksRepository.insertCategory(
        const Category(title: 'ספרים אישיים'),
      );
      final folderCatId = await userBooksRepository.insertCategory(
        Category(title: 'תיקייה-יחידה', parentId: personalCatId, level: 1),
      );
      // שם ה-source חייב להתאים ל-_buildCustomFolderSourceName('sole').
      final sourceId = await userBooksRepository.insertSource(
        'Personal::sole',
        -1,
      );
      await userBooksRepository.insertBook(
        Book(
          id: 0, // SQLite מקצה דרך AUTOINCREMENT
          categoryId: folderCatId,
          sourceId: sourceId,
          title: 'ספר יחיד',
          isPersonal: true,
          fileType: 'txt',
        ),
      );
      await userBooksRepository.rebuildCategoryClosure();

      await runDeleteFolderFromDbInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        folderPath: 'sole',
      );

      expect(
        await userBooksRepository.getCategory(personalCatId),
        isNull,
        reason: '"ספרים אישיים" ריקה — חייבת להינקות',
      );
    });

    test('מחיקת תיקייה מצליחה גם כש-seforim.db פתוח read-only '
        '(חוזה: המחיקה לא כותבת ל-DB הרשמי)', () async {
      // seforim.db read-only: יוצרים סכמה, ממירים ל-DELETE (תנאי לפתיחת RO),
      // וסוגרים. אם המחיקה תנסה לכתוב לשם — החיבור ה-RO יזרוק.
      final roPath = p.join(tempDir.path, 'seforim_ro.db');
      final tmpDb = MyDatabase.withPath(roPath);
      final tmpRepo = SeforimRepository(tmpDb);
      await tmpRepo.ensureInitialized();
      await tmpRepo.setJournalMode('DELETE');
      tmpDb.close();

      final roDb = MyDatabase.withPath(roPath, readOnly: true);
      final roRepo = SeforimRepository(roDb);
      await roRepo.ensureInitialized();

      // ספר אישי לתיקייה 'ro' ב-user_books (כתיב).
      final personalCatId = await userBooksRepository.insertCategory(
        const Category(title: 'ספרים אישיים'),
      );
      final folderCatId = await userBooksRepository.insertCategory(
        Category(title: 'תיקיית-ro', parentId: personalCatId, level: 1),
      );
      final sourceId = await userBooksRepository.insertSource(
        'Personal::ro',
        -1,
      );
      await userBooksRepository.insertBook(
        Book(
          id: 0,
          categoryId: folderCatId,
          sourceId: sourceId,
          title: 'ספר ro',
          isPersonal: true,
          fileType: 'txt',
        ),
      );
      await userBooksRepository.rebuildCategoryClosure();

      final service = FileSyncService.createForWorker(
        roRepo,
        userBooksRepository: userBooksRepository,
      );

      try {
        final connection = await userBooksDatabase.database;
        final writesBefore =
            connection.select('SELECT total_changes() AS n').single['n'] as int;
        await service.deleteFolderFromDatabase('ro');
        expect(
          connection.select('SELECT total_changes() AS n').single['n'],
          greaterThan(writesBefore),
          reason: 'המחיקה חייבת לרוץ בחיבור שבבעלות ה-worker המפוקח',
        );

        expect(
          await userBooksRepository.getCategory(folderCatId),
          isNull,
          reason: 'ספרי התיקייה נמחקו מ-user_books',
        );
      } finally {
        roDb.close();
      }
    });
  });

  test('הריגת worker מפסיקה את batch המחיקה לפני כתיבה נוספת', () async {
    final rootId = await userBooksRepository.insertCategory(
      const Category(title: 'ספרים אישיים'),
    );
    final categoryId = await userBooksRepository.insertCategory(
      Category(title: 'cancel', parentId: rootId, level: 1),
    );
    final sourceId = await userBooksRepository.insertSource(
      'Personal::cancel',
      -1,
    );
    final bookId = await userBooksRepository.insertBook(
      Book(
        categoryId: categoryId,
        sourceId: sourceId,
        title: 'נשמר',
        fileType: 'txt',
      ),
    );
    await userBooksRepository.rebuildCategoryClosure();
    final messages = ReceivePort();
    final exits = ReceivePort();
    final worker = await Isolate.spawn(_pausedDeletionWorker, (
      dbPath: userBooksDbPath,
      queries: QueryLoader.cacheSnapshot,
      response: messages.sendPort,
    ), onExit: exits.sendPort);
    try {
      final first = await messages.first.timeout(const Duration(seconds: 10));
      expect(
        first,
        'deletion-paused',
        reason: 'מחיקת הספר משתמשת ב-repository של ה-worker, ללא child עצמאי',
      );
      worker.kill(priority: Isolate.immediate);
      await exits.first.timeout(const Duration(seconds: 5));
      expect(
        await userBooksRepository.getBook(bookId),
        isNotNull,
        reason: 'אין כותב ילד שממשיך אחרי הריגת ה-worker',
      );
    } finally {
      worker.kill(priority: Isolate.immediate);
      messages.close();
      exits.close();
    }
  });

  // ── serialization ─────────────────────────────────────────────────────────

  group('סריאליזציה דרך operationQueue', () {
    test('busyCount עולה מיד ויורד לאחר סיום', () async {
      final folderPath = await makeFolder('תיקייה-ס', 'ספר-ס');

      expect(
        DatabaseLibraryProvider.operationQueue.busyCount.value,
        0,
        reason: 'queue פנוי לפני הקריאה',
      );

      final future = runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: folderPath,
            addToDatabase: false,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      // enqueue increments busyCount synchronously before any await
      expect(
        DatabaseLibraryProvider.operationQueue.busyCount.value,
        greaterThan(0),
        reason: 'busyCount עולה מיד עם ה-enqueue',
      );

      await future;

      expect(
        DatabaseLibraryProvider.operationQueue.busyCount.value,
        0,
        reason: 'busyCount חוזר ל-0 לאחר סיום',
      );
    });

    test('שתי קריאות מקבילות: אין שגיאות DB ושני ספרים נוצרים', () async {
      final f1 = await makeFolder('ס-1', 'ספר-ס1');
      final f2 = await makeFolder('ס-2', 'ספר-ס2');

      // Fire both without awaiting — queue serialises them automatically.
      final future1 = runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: f1,
            addToDatabase: false,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );
      final future2 = runCustomFoldersDbSyncInIsolate(
        dbPath: dbPath,
        userBooksDbPath: userBooksDbPath,
        customFolders: [
          CustomFolder(
            path: f2,
            addToDatabase: false,
            addedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      final results = await Future.wait([future1, future2]);

      for (final r in results) {
        expect(
          r.errors.where((e) => e.contains('Sync already in progress')),
          isEmpty,
          reason: '"Sync already in progress" מוכיח שה-queue לא עובד',
        );
      }

      final total = results.fold<int>(0, (sum, r) => sum + r.addedBooks);
      expect(total, equals(2), reason: 'כל worker הוסיף ספר אחד');
    });
  });
}

Future<void> _pausedDeletionWorker(
  ({String dbPath, Map<String, Map<String, String>> queries, SendPort response})
  args,
) async {
  QueryLoader.seedCache(args.queries);
  final database = MyDatabase.withPath(args.dbPath);
  final repository = _PausedDeletionRepository(database, args.response);
  try {
    await repository.ensureInitialized();
    final service = FileSyncService.createForWorker(
      repository,
      userBooksRepository: repository,
    );
    await service.deleteFolderFromDatabase('cancel');
    args.response.send('deletion-completed');
  } catch (error) {
    args.response.send('error: $error');
  } finally {
    database.close();
  }
}

class _PausedDeletionRepository extends SeforimRepository {
  _PausedDeletionRepository(super.database, this.response);
  final SendPort response;

  @override
  Future<void> deleteBookCompletely(int bookId) async {
    response.send('deletion-paused');
    final resume = ReceivePort();
    try {
      await resume.first;
      await super.deleteBookCompletely(bookId);
    } finally {
      resume.close();
    }
  }
}
