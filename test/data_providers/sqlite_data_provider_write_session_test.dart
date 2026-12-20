import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/library_update/services/library_access_gate.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/search/library_line_source.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' show SqliteException, sqlite3;

import '../support/fake_line_source_engine.dart';
import '../test_helpers/memory_cache_provider.dart';

/// בדיקות ל-gate הכתיבה החיצונית של [SqliteDataProvider]: seforim.db פתוח
/// read-only, ו-[closeForExternalWrite]/[reopenAfterExternalWrite] סוגרים אותו
/// סביב עדכון חיצוני (החלפת קובץ / patch) ופותחים מחדש.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String libraryPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria-write-session-');
    libraryPath = path.join(tempDir.path, 'library');
    final dataRootPath = path.join(tempDir.path, 'data_root');
    await Directory(libraryPath).create(recursive: true);

    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(dataRootPath);

    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');

    // בונים seforim.db עם קטגוריה אחת, ואז **סוגרים** — אסור להשאיר חיבור
    // מתחרה פתוח, אחרת ה-write-session ייתקל בנעילת קובץ.
    final dbPath = path.join(libraryPath, DatabaseConstants.databaseFileName);
    final db = MyDatabase.withPath(dbPath);
    final repo = SeforimRepository(db);
    await repo.ensureInitialized();
    await repo.insertCategory(const migration_models.Category(title: 'שורש'));
    db.close();

    await SqliteDataProvider.instance.dispose();
    await SqliteDataProvider.instance.initialize();

    // איפוס פרמטרי ההמתנה ל-gate לברירת המחדל — ה-provider הוא singleton
    // ועקיפה בטסט אחד הייתה דולפת לבא אחריו.
    SqliteDataProvider.instance.debugSetExternalWriteWait(
      pollInterval: const Duration(seconds: 2),
      maxPolls: 15,
    );
  });

  tearDown(() async {
    await SqliteDataProvider.instance.dispose();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('השעיה במהלך initialize אינה מאשרת לפני שהפתיחה נסגרה', () async {
    final provider = SqliteDataProvider.instance;
    await provider.dispose();
    final initializing = provider.initialize();
    while (!provider.debugIsInitializing) {
      await Future<void>.value();
    }
    expect(provider.isInitialized, isFalse);
    await provider.closeForExternalWrite();
    try {
      await initializing;
      expect(provider.isInitialized, isFalse);
    } finally {
      await provider.reopenAfterExternalWrite();
    }
    expect(provider.isInitialized, isTrue);
  });

  test('החיבור הרגיל פתוח read-only — כתיבה ישירה נכשלת', () async {
    final repo = SqliteDataProvider.instance.repository;
    expect(repo, isNotNull);
    final db = await repo!.database.database;
    expect(
      () => db.execute("INSERT INTO category (title, level) VALUES ('x', 0)"),
      throwsA(isA<SqliteException>()),
    );
  });

  test('שני סשנים חופפים ממתינים לשחרור בדיקת הרקע', () async {
    final provider = SqliteDataProvider.instance;
    final database = provider.repository!.database;
    database.close(); // מאפס את המטמון כדי שהקריאה תפתח חיבור בדיקה נפרד.
    await database.database;
    final writer = sqlite3.open(database.path);
    addTearDown(writer.close);
    writer.execute('BEGIN EXCLUSIVE');

    final pending = expectLater(
      database.capabilities,
      throwsA(isA<DbReadWorkerSuspended>()),
    );
    await Future<void>.delayed(Duration.zero);
    var firstFinished = false;
    final first = provider.closeForExternalWrite().then((_) {
      firstFinished = true;
    });
    var secondFinished = false;
    final second = provider.closeForExternalWrite().then((_) {
      secondFinished = true;
    });
    try {
      await Future<void>.delayed(Duration.zero);
      expect(firstFinished, isFalse);
      expect(secondFinished, isFalse);
    } finally {
      writer.execute('ROLLBACK');
      await Future.wait([first, second]);
      await provider.reopenAfterExternalWrite(reopenDatabase: false);
      await provider.reopenAfterExternalWrite();
    }
    await pending;
  });

  test('מאגר שהושעה לכתיבה אינו יכול לפתוח מחדש את חיבור הקריאה', () async {
    final provider = SqliteDataProvider.instance;
    final oldDatabase = provider.repository!.database;
    await provider.closeForExternalWrite();
    try {
      await expectLater(
        oldDatabase.database,
        throwsA(isA<DbReadWorkerSuspended>()),
      );
    } finally {
      oldDatabase.close();
      await provider.reopenAfterExternalWrite();
    }
    expect(provider.repository!.database, isNot(same(oldDatabase)));
  });

  test('initialize() בזמן כתיבה חיצונית ממתינה לפתיחה-מחדש ולא מחזירה null '
      '(תיקון ספר/מפרשים ריקים בעלייה)', () async {
    // מדמים את זרימת הסנכרון ברקע: סוגרים את החיבור לכתיבה חיצונית, ובזמן
    // שהוא סגור מפעילים קורא מקביל (כמו טעינת מפרשים ברקע). הקורא חייב
    // להמתין לפתיחה-מחדש ולראות את החיבור פתוח — לא לקבל חיבור סגור.
    await SqliteDataProvider.instance.closeForExternalWrite();
    expect(
      SqliteDataProvider.instance.isInitialized,
      isFalse,
      reason: 'בזמן כתיבה חיצונית החיבור סגור',
    );

    var readerDone = false;
    final readerInitialized = SqliteDataProvider.instance.initialize().then(
      (_) => readerDone = true,
    );

    // מוודאים שהקורא באמת *נחסם* ולא חזר מוקדם: נותנים ל-event loop להתרוקן,
    // ועדיין ה-future לא הושלם כל עוד הכתיבה החיצונית פעילה. בלי החסימה, רגרסיה
    // של "מחזיר מוקדם וריק" הייתה משלימה כאן והבדיקה הייתה נכשלת.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      readerDone,
      isFalse,
      reason: 'הקורא חייב להמתין לפתיחה-מחדש, לא לחזור מוקדם',
    );

    // האיזולייט החיצוני "סיים" — פותחים מחדש.
    await SqliteDataProvider.instance.reopenAfterExternalWrite();

    await readerInitialized;
    expect(
      SqliteDataProvider.instance.isInitialized,
      isTrue,
      reason: 'הקורא המתין לפתיחה-מחדש במקום לקבל null',
    );

    final categories = await SqliteDataProvider.instance.repository!
        .getRootCategories();
    expect(categories.where((c) => c.title == 'שורש'), isNotEmpty);
  });

  test(
    'קורא מחלון אחר בזמן החלפת המסד ממתין לסיומה ורואה את המסד החדש',
    () async {
      final dbPath = path.join(libraryPath, DatabaseConstants.databaseFileName);
      final newPath = '$dbPath.new';
      final newDb = MyDatabase.withPath(newPath);
      await SeforimRepository(newDb).ensureInitialized();
      await SeforimRepository(
        newDb,
      ).insertCategory(const migration_models.Category(title: 'חדש'));
      newDb.close();

      var readerDone = false;
      late Future<void> reader;
      await LibraryAccessGate(renameProbe: Platform.isWindows).runExclusive(
        dbPath: dbPath,
        body: (scope) async {
          reader = SqliteDataProvider.instance.initialize().then(
            (_) => readerDone = true,
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(readerDone, isFalse, reason: 'המסד סגור עד סוף ההחלפה');
          File(dbPath).deleteSync();
          File(newPath).renameSync(dbPath);
          scope.markDbReplaced();
        },
      );

      await reader;
      final categories = await SqliteDataProvider.instance.repository!
          .getRootCategories();
      expect(categories.map((c) => c.title), contains('חדש'));
    },
  );

  test('כתיבות חיצוניות חופפות — reopen מקונן אינו נכנס ל-deadlock, '
      'והקורא נפתח רק אחרי שהאחרון סיים', () async {
    // שני close חיצוניים לפני שום reopen (כמו שני סנכרונים חופפים).
    await SqliteDataProvider.instance.closeForExternalWrite();
    await SqliteDataProvider.instance.closeForExternalWrite();
    expect(SqliteDataProvider.instance.isInitialized, isFalse);

    var readerDone = false;
    final reader = SqliteDataProvider.instance.initialize().then(
      (_) => readerDone = true,
    );

    // reopen ראשון מוריד את המונה ל-1 בלבד — אסור שייתקע ואסור שיפתח עדיין.
    await SqliteDataProvider.instance.reopenAfterExternalWrite().timeout(
      const Duration(seconds: 5),
    );
    expect(
      SqliteDataProvider.instance.isInitialized,
      isFalse,
      reason: 'עוד יש כתיבה חיצונית פעילה — לא פותחים מחדש',
    );
    expect(
      readerDone,
      isFalse,
      reason: 'הקורא עדיין חסום — רק הכתיבה הראשונה מבין השתיים הסתיימה',
    );

    // reopen שני (האחרון) פותח מחדש ומשחרר את הקורא.
    await SqliteDataProvider.instance.reopenAfterExternalWrite().timeout(
      const Duration(seconds: 5),
    );
    await reader.timeout(const Duration(seconds: 5));

    expect(SqliteDataProvider.instance.isInitialized, isTrue);
  });

  test('מקור השורות של המנוע סגור לאורך כל הכתיבות החופפות, '
      'ונפתח פעם אחת בסוף האחרונה', () async {
    final engine = FakeLineSourceEngine();
    LibraryLineSource.debugReset(engine: engine);
    addTearDown(LibraryLineSource.debugReset);

    await SqliteDataProvider.instance.closeForExternalWrite();
    await SqliteDataProvider.instance.closeForExternalWrite();
    expect(engine.depth, 1);

    await SqliteDataProvider.instance.reopenAfterExternalWrite();
    expect(engine.depth, 1, reason: 'עוד כתיבה חיצונית פעילה');

    await SqliteDataProvider.instance.reopenAfterExternalWrite();
    expect(engine.depth, 0);
    // reopen עודף אינו מחדש בלי השעיה תואמת.
    await SqliteDataProvider.instance.reopenAfterExternalWrite();
    expect(engine.resumes, 1);

    // dispose רגיל משחרר את הקובץ גם במנוע, בלי להשאיר אותו מושהה.
    await SqliteDataProvider.instance.dispose();
    expect(engine.suspends, 2);
    expect(engine.depth, 0);
  });

  test('initialize() לא נתקעת לנצח כש-reopen מתפספס — חוזרת בתקרת הזמן '
      '(תיקון מסך עיון/תצוגה מקדימה ריקים שדורשים restart)', () async {
    // מקצרים את תקרת ההמתנה כדי לבדוק את החסימה בלי להמתין ~30ש'.
    SqliteDataProvider.instance.debugSetExternalWriteWait(
      pollInterval: const Duration(milliseconds: 20),
      maxPolls: 3,
    );

    // מדמים דליפת session: סוגרים לכתיבה חיצונית אך *לעולם* לא קוראים ל-
    // reopen (איזולייט שקרס / close בלי finally תואם). ה-gate לא יושלם.
    await SqliteDataProvider.instance.closeForExternalWrite();
    expect(SqliteDataProvider.instance.isInitialized, isFalse);

    // הקורא חייב לחזור בתוך תקרת ההמתנה, לא להיתקע לנצח. בלי התיקון
    // (await gate.future ללא תקרה) ה-timeout כאן היה מתפוצץ.
    await SqliteDataProvider.instance.initialize().timeout(
      const Duration(seconds: 5),
    );

    // עדיין יש session פעיל (דלף) ולכן ה-RO לא נפתח — אבל האפליקציה
    // רספונסיבית: הקורא חזר (יציג ריק) במקום לקפוא על סקלטון.
    expect(
      SqliteDataProvider.instance.isInitialized,
      isFalse,
      reason: 'ה-session דלף — RO לא נפתח, אבל הקורא לא נתקע',
    );

    // ניקוי: סוגרים את ה-session הדלוף כדי שלא ידלוף לטסט הבא.
    await SqliteDataProvider.instance.reopenAfterExternalWrite();
  });

  test('בזמן החלפת ספרייה ארוכה הקורא ממתין מעבר לתקרה עד שהמסד נפתח, '
      'והתקרה חוזרת לאחר ההחלפה', () async {
    SqliteDataProvider.instance.debugSetExternalWriteWait(
      pollInterval: const Duration(milliseconds: 20),
      maxPolls: 3,
    );
    final gate = LibraryAccessGate(renameProbe: false);

    // כמו הורדה מחדש מ-EmptyLibrary: המסד סגור הרבה מעבר לתקרה.
    final suspension = await gate.suspendAll();
    await SqliteDataProvider.instance.closeForExternalWrite();
    var readerDone = false;
    final reader = SqliteDataProvider.instance.initialize().then(
      (_) => readerDone = true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(readerDone, isFalse, reason: 'הקורא ממתין לסוף ההחלפה');

    await SqliteDataProvider.instance.reopenAfterExternalWrite();
    await gate.resumeAll(suspension, dbReplaced: true);
    await reader.timeout(const Duration(seconds: 5));
    expect(SqliteDataProvider.instance.isInitialized, isTrue);

    // אחרי ההחלפה, session שדלף שוב מוגבל בתקרה.
    await SqliteDataProvider.instance.closeForExternalWrite();
    await SqliteDataProvider.instance.initialize().timeout(
      const Duration(seconds: 5),
    );
    expect(SqliteDataProvider.instance.isInitialized, isFalse);
    await SqliteDataProvider.instance.reopenAfterExternalWrite();
  });

  test(
    'initialize() מתאוששת מיד כש-reopen מגיע אחרי השהיה (לא ממתינה פעימה מלאה)',
    () async {
      SqliteDataProvider.instance.debugSetExternalWriteWait(
        pollInterval: const Duration(seconds: 30),
        maxPolls: 15,
      );

      await SqliteDataProvider.instance.closeForExternalWrite();

      var readerDone = false;
      final reader = SqliteDataProvider.instance.initialize().then(
        (_) => readerDone = true,
      );

      // reopen מגיע אחרי השהיה קצרה (כמו סנכרון שנמשך "כמה שניות"). אף שפעימת
      // ההמתנה היא 30ש', gate.future מסתיים מיד עם reopen והקורא מתעורר — לא
      // ממתין את הפעימה המלאה.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(readerDone, isFalse);
      await SqliteDataProvider.instance.reopenAfterExternalWrite();

      await reader.timeout(const Duration(seconds: 2));
      expect(
        SqliteDataProvider.instance.isInitialized,
        isTrue,
        reason: 'הקורא התעורר מיד עם reopen, לא חיכה לתום הפעימה',
      );
    },
  );

  test('initialize() מתאוששת מיומן rollback חם שנותר מסגירה באמצע עדכון '
      '(תיקון SQLITE_READONLY_ROLLBACK 776)', () async {
    final dbPath = path.join(libraryPath, DatabaseConstants.databaseFileName);

    // סוגרים את ה-RO הראשי כדי לשחרר את נעילת הקובץ.
    await SqliteDataProvider.instance.dispose();

    // משחזרים מצב "סגירה באמצע כתיבה": פותחים חיבור כתיב במצב rollback עם
    // מטמון זעיר (מכריח spill ליומן), מתחילים טרנזקציה כבדה, ומצלמים את
    // הקובץ + היומן בעודם לא-עקביים. החזרת הצילום מדמה את היומן החם.
    final writable = MyDatabase.withPath(dbPath);
    final wdb = await writable.database;
    wdb.execute('PRAGMA journal_mode=DELETE');
    wdb.execute('PRAGMA cache_size=1');
    wdb.execute('BEGIN IMMEDIATE');
    for (var i = 0; i < 500; i++) {
      wdb.execute("INSERT INTO category (title, level) VALUES ('flood$i', 0)");
    }
    final dbBytes = File(dbPath).readAsBytesSync();
    final journalBytes = File('$dbPath-journal').readAsBytesSync();
    wdb.execute('ROLLBACK');
    writable.close();

    // החזרת הצילום — עכשיו על הדיסק DB + יומן rollback חם לא-עקביים.
    File('$dbPath-wal').existsSync() ? File('$dbPath-wal').deleteSync() : null;
    File('$dbPath-shm').existsSync() ? File('$dbPath-shm').deleteSync() : null;
    File(dbPath).writeAsBytesSync(dbBytes);
    File('$dbPath-journal').writeAsBytesSync(journalBytes);
    expect(
      File('$dbPath-journal').lengthSync(),
      greaterThan(0),
      reason: 'התרחיש דורש יומן חם לא-ריק',
    );

    // ללא נרמול היומן החם, הפתיחה ה-RO הייתה נכשלת ב-776 והאפליקציה לא נפתחת.
    await SqliteDataProvider.instance.initialize();
    expect(
      SqliteDataProvider.instance.isInitialized,
      isTrue,
      reason: 'היומן החם נורמל ל-DELETE, וה-RO נפתח בהצלחה',
    );

    // הטרנזקציה שנקטעה בוטלה (rollback), והקריאה עובדת.
    final categories = await SqliteDataProvider.instance.repository!
        .getRootCategories();
    expect(categories.where((c) => c.title == 'שורש'), isNotEmpty);
    expect(
      categories.where((c) => c.title.startsWith('flood')),
      isEmpty,
      reason: 'הטרנזקציה הלא-גמורה לא הוחלה',
    );
  });

  test(
    'הגבלות ובאנרים נטענים מחדש אחרי כתיבה חיצונית, גם בלי שינוי סכמה',
    () async {
      final provider = SqliteDataProvider.instance;
      final dbPath = path.join(libraryPath, DatabaseConstants.databaseFileName);
      expect(
        (await provider.repository!.getBookProtectionTables()).levels,
        isEmpty,
      );

      Future<void> writeExternally(List<String> statements) async {
        await provider.closeForExternalWrite();
        final db = MyDatabase.withPath(dbPath);
        final raw = await db.database;
        for (final sql in statements) {
          raw.execute(sql);
        }
        db.close();
        await provider.reopenAfterExternalWrite();
      }

      // patch ראשון יוצר את הטבלאות.
      await writeExternally([
        'CREATE TABLE IF NOT EXISTS book_protection '
            '(bookId INTEGER PRIMARY KEY NOT NULL, level INTEGER NOT NULL)',
        'CREATE TABLE IF NOT EXISTS banner '
            '(id INTEGER PRIMARY KEY NOT NULL, text TEXT NOT NULL)',
        'CREATE TABLE IF NOT EXISTS book_banner '
            '(bookId INTEGER PRIMARY KEY NOT NULL, bannerId INTEGER NOT NULL)',
        'INSERT INTO book_protection VALUES (7, 1)',
      ]);
      expect((await provider.repository!.getBookProtectionTables()).levels, {
        7: 1,
      });

      // patch הבא מחליף רק תוכן — schema_version אינו משתנה.
      await writeExternally([
        'DELETE FROM book_protection',
        'INSERT INTO book_protection VALUES (7, 2)',
        "INSERT INTO source (id, name) VALUES (1, 'מקור')",
        "INSERT INTO book (id, categoryId, sourceId, title) "
            "VALUES (7, (SELECT MIN(id) FROM category), 1, 'ספר')",
        "INSERT INTO banner VALUES (1, 'באנר')",
        'INSERT INTO book_banner VALUES (7, 1)',
      ]);
      final tables = await provider.repository!.getBookProtectionTables();
      expect(tables.levels, {7: 2});
      expect(tables.banners, {7: 'באנר'});
    },
  );
}
