import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/library/models/catalog_order.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as path;

import '../test_helpers/memory_cache_provider.dart';

/// 36 כותרות שונות, מהן 'מילות הגיון' ו'אגרת תימן' שהתחלפו בדיווח
/// (issue #6237), ועוד שתיים שמופיעות פעמיים — בסך הכול 38 ספרים.
const _titles = <String>[
  'אגרת תימן',
  'אגרות הרמב"ם',
  'אור ה\' לרבי חסדאי קרשקש',
  'אורחות צדיקים',
  'אמונות ודעות',
  'אמונה רמה',
  'בחינת עולם',
  'ביאור מילות ההגיון',
  'דרשות הר"ן',
  'הכוזרי',
  'הלכות דעות',
  'חובות הלבבות',
  'חידושי הרשב"א',
  'יסוד מורא',
  'כוזרי חלק שני',
  'כתב התמיהה',
  'מלחמות ה\'',
  'מנורת המאור',
  'מעשה אפוד',
  'מורה נבוכים',
  'מילות הגיון',
  'מסילת ישרים',
  'נצח ישראל',
  'ספר העיקרים',
  'ספר המצוות',
  'עקידת יצחק',
  'פירוש למשנה',
  'צרור המור',
  'קנאת ה\' צבאות',
  'ראשית חכמה',
  'רבינו בחיי',
  'שערי אורה',
  'שערי קדושה',
  'שער השמים',
  'תורת האדם',
  'תשובות הרשב"א',
];

/// ספרים שמופיעים פעמיים באותה תיקייה (עותק txt ועותק pdf) — נבדלים רק במזהה.
const _duplicated = <String>['מורה נבוכים', 'הכוזרי'];

List<({String title, String fileType})> _entries() => [
  for (final title in _titles) (title: title, fileType: 'txt'),
  for (final title in _duplicated) (title: title, fileType: 'pdf'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('הנתונים: 38 ספרים, חלקם כפולים בכותרת', () {
    expect(_entries(), hasLength(38));
    expect(_titles.toSet(), hasLength(_titles.length));
  });

  /// בונה seforim.db עם 38 ספרים שכולם order=999 בתיקייה אחת, מוסיף אותם
  /// בסדר [insertion], וטוען את הקטלוג דרך הספק האמיתי.
  Future<Category> loadShelf(
    List<({String title, String fileType})> insertion,
  ) async {
    final tempDir = await Directory.systemTemp.createTemp('otzaria_cat_order');
    final libraryPath = path.join(tempDir.path, 'library');
    final dataRootPath = path.join(tempDir.path, 'data_root');
    final dbPath = path.join(libraryPath, DatabaseConstants.databaseFileName);
    final database = MyDatabase.withPath(dbPath);
    final repository = SeforimRepository(database);
    final provider = DatabaseLibraryProvider.instance;

    final previousLibraryPath = Settings.getValue<String>(
      SettingsRepository.keyLibraryPath,
    );
    final previousFolderName = Settings.getValue<String>(
      SettingsRepository.keyLibraryFolderName,
    );
    final previousEffectiveDbPath = Settings.getValue<String>(
      SettingsRepository.keyDbEffectivePath,
    );
    final previousDataRootPath = AppPaths.cachedDataRootPath;

    addTearDown(() async {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });
    addTearDown(() => database.close());
    addTearDown(() => provider.clearCache());
    addTearDown(() => provider.sqliteProvider.dispose());
    addTearDown(() => AppPaths.debugOverrideDataRootPath(previousDataRootPath));
    addTearDown(() => UserBooksDatabaseHolder.instance.close());
    addTearDown(() async {
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        previousEffectiveDbPath ?? '',
      );
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        previousFolderName ?? '',
      );
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        previousLibraryPath ?? '',
      );
    });

    await Directory(libraryPath).create(recursive: true);
    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(dataRootPath);
    await repository.ensureInitialized();
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');

    final sourceId = await repository.insertSource('local-test', -10);
    final rootId = await repository.insertCategory(
      const migration_models.Category(
        title: 'מחשבת ישראל',
        parentId: null,
        level: 0,
        orderIndex: 1,
      ),
    );
    final shelfId = await repository.insertCategory(
      migration_models.Category(
        title: 'ראשונים',
        parentId: rootId,
        level: 1,
        orderIndex: 1,
      ),
    );
    final file = File(path.join(tempDir.path, 'book.txt'));
    await file.writeAsString('שורה\n');
    for (final entry in insertion) {
      await repository.insertBook(
        migration_models.Book(
          categoryId: shelfId,
          sourceId: sourceId,
          title: entry.title,
          filePath: file.path,
          fileType: entry.fileType,
          order: 999,
        ),
      );
    }

    await provider.initialize();
    final library = await provider.buildLibraryCatalog({}, libraryPath);
    return library.subCategories
        .singleWhere((c) => c.title == 'מחשבת ישראל')
        .subCategories
        .singleWhere((c) => c.title == 'ראשונים');
  }

  List<String> expectedTitles() =>
      (_entries().map((e) => e.title).toList()..sort((a, b) => a.compareTo(b)));

  test(
    'קטלוג אמיתי: 38 ספרים שווי־דירוג יוצאים בסדר אלפביתי, גם בקלט הפוך',
    () async {
      final forward = await loadShelf(_entries());
      final reversed = await loadShelf(_entries().reversed.toList());

      expect(forward.books, hasLength(38));
      expect(forward.books.every((b) => b.order == 999), isTrue);
      expect(
        [for (final b in forward.books) b.title],
        expectedTitles(),
        reason: 'הסדר האלפביתי מהמסד אסור שיישבר במיון נוסף',
      );
      expect(
        [for (final b in reversed.books) b.title],
        expectedTitles(),
      );

      // עותקים באותה כותרת: לפי מזהה עולה.
      for (final shelf in [forward, reversed]) {
        for (final title in _duplicated) {
          final ids = [
            for (final b in shelf.books)
              if (b.title == title) b.id!,
          ];
          expect(ids, hasLength(2));
          expect(ids.first, lessThan(ids.last));
        }
      }

      // מסך הספרייה (עץ משוטח) מציג אותו סדר בדיוק.
      final rows = buildFlatLibraryRows(
        category: forward,
        expandedPaths: const {},
      );
      expect(
        [for (final r in rows) r.book!.title],
        expectedTitles(),
      );
    },
  );

  group('compareBooksByCatalog', () {
    List<TextBook> books() {
      var id = 100;
      return [
        for (final entry in _entries())
          TextBook(
            id: id++,
            title: entry.title,
            order: 999,
            fileType: entry.fileType,
          ),
      ];
    }

    List<int?> ids(List<Book> list) => [for (final b in list) b.id];

    test('שוויון דירוג: כותרת ואז מזהה, אותו פלט לכל סדר קלט', () {
      final input = books();
      final fromForward = [...input]..sort(compareBooksByCatalog);
      final fromReversed = [...input.reversed]..sort(compareBooksByCatalog);
      final fromScrambled = [
        for (var i = 0; i < input.length; i++)
          input[(i * 7) % input.length], // 7 זר ל-38
      ]..sort(compareBooksByCatalog);

      expect(
        [for (final b in fromForward) b.title],
        expectedTitles(),
      );
      expect(ids(fromReversed), ids(fromForward));
      expect(ids(fromScrambled), ids(fromForward));

      // מיון חוזר על פלט ממוין אינו משנה דבר.
      expect(
        ids([...fromForward]..sort(compareBooksByCatalog)),
        ids(fromForward),
      );
    });

    test('דירוג קודם לכותרת', () {
      final late = TextBook(id: 1, title: 'א', order: 5);
      final early = TextBook(id: 2, title: 'ת', order: 2);
      expect(compareBooksByCatalog(early, late), lessThan(0));
      expect(compareBooksByCatalog(late, early), greaterThan(0));
    });

    test('ספרים ללא מזהה: כותרת זהה נשארת דטרמיניסטית לפי נתיב', () {
      final a = TextBook(title: 'ספר', filePath: '/a');
      final b = TextBook(title: 'ספר', filePath: '/b');
      expect(compareBooksByCatalog(a, b), lessThan(0));
      expect(compareBooksByCatalog(b, a), greaterThan(0));
    });
  });
}
