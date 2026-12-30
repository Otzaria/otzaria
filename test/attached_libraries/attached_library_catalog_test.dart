import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/book_toc_loader.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/navigation/utils/refresh_indexing_plan.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

const _personalRoot = 'ספרים אישיים';

/// ספרי [category] ותתי-הקטגוריות שלה.
List<Book> _booksUnder(Category category) => category.getAllBooks();

Category? _child(Category parent, String title) =>
    parent.subCategories.where((c) => c.title == title).firstOrNull;

/// מסדי ספרים מצורפים מקצה לקצה: seforim.db אמיתי (fixture), מסדים מצורפים
/// אמיתיים, בניית העץ, וקריאת טקסט ותוכן עניינים דרך LibraryProviderManager.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String libraryPath;
  late AttachedLibraryRegistry registry;
  late AttachedLibrariesRepository attached;
  final provider = DatabaseLibraryProvider.instance;
  final previousRegistry = AttachedLibraryRegistry.instance;
  final previousDataRoot = AppPaths.cachedDataRootPath;
  final previousRepository = AttachedLibrariesRepository.instance;
  final previousReader = DatabaseLibraryProvider.attachedCatalogReader;
  final previousTimeout = DatabaseLibraryProvider.attachedCatalogTimeout;

  /// מסד מצורף מסוג [variant] בשם [name]; שורות הספרים מסומנות בקידומת
  /// [name] כדי שקריאה מהמסד הלא-נכון תיכשל.
  String attachedFixture(String name, SeforimFixtureVariant variant) {
    final dir = Directory(p.join(tempDir.path, 'attached', name))
      ..createSync(recursive: true);
    final created = SeforimFixtureDb.create(dir, variant);
    final path = p.join(dir.path, '$name.db');
    File(created).renameSync(path);
    final db = sqlite3.sqlite3.open(path);
    db.execute("UPDATE line SET content = '$name: ' || content");
    db.close();
    return path;
  }

  Future<AttachedLibrary> attach(String path) async {
    final result = await attached.importFile(path);
    expect(result.isOk, isTrue, reason: '${result.problem}');
    return result.library!;
  }

  Future<Library> buildCatalog() async {
    provider.clearCache();
    await provider.initialize();
    return provider.buildLibraryCatalog({}, libraryPath);
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_attached_catalog');
    libraryPath = p.join(tempDir.path, 'library');
    Directory(libraryPath).createSync();
    final official = SeforimFixtureDb.create(
      Directory(libraryPath),
      SeforimFixtureVariant.full,
    );
    File(
      official,
    ).renameSync(p.join(libraryPath, DatabaseConstants.databaseFileName));

    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data_root'));
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');

    registry = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryRegistry.instance = registry;
    attached = AttachedLibrariesRepository(
      registry: registry,
      probe: (path) async => AttachedLibraryProbe.probeSync(path),
      copyByDefault: false,
    );
    AttachedLibrariesRepository.instance = attached;
  });

  tearDown(() async {
    AttachedLibrariesRepository.instance = previousRepository;
    DatabaseLibraryProvider.attachedCatalogReader = previousReader;
    DatabaseLibraryProvider.attachedCatalogTimeout = previousTimeout;
    LibraryProviderManager.instance.resetForTesting();
    FileSystemLibraryProvider.instance.resetForTesting();
    provider.clearCache();
    await provider.sqliteProvider.dispose();
    await registry.closeAll();
    AttachedLibraryRegistry.instance = previousRegistry;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    await attached.dispose();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('הקטלוג נחשף לפני העברת מסדים והסריקה קוראת רק את הנתיב החדש', () async {
    final path = attachedFixture('נייד', SeforimFixtureVariant.full);
    final original = await attach(path);
    final newRoot = p.join(tempDir.path, 'attached');
    final oldRoot = p.join(tempDir.path, 'previous-attached');
    final oldPath = p.join(oldRoot, p.relative(path, from: newRoot));
    final saved = original.copyWith(path: oldPath);
    await Settings.setValue(
      SettingsRepository.keyAttachedLibraries,
      jsonEncode([saved.toJson()]),
    );
    registry.update([saved]);
    final previousPortability = AttachedLibraryPortability.instance;
    final previousGate = AttachedLibraryRegistry.startupGate;
    final previousMigrationGate =
        AttachedLibrariesRepository.portableMigrationGate;
    final portability = AttachedLibraryPortability();
    AttachedLibraryPortability.instance = portability;
    final reveal = Completer<void>();
    AttachedLibrariesRepository.portableMigrationGate = () => reveal.future;
    AttachedLibraryRegistry.startupGate = () async {
      await reveal.future;
      await attached.preparePortablePaths();
    };
    final readPaths = <String>[];
    DatabaseLibraryProvider.attachedCatalogReader = (target) async {
      readPaths.add(target.path);
      return readAttachedCatalogSync(target);
    };
    await portability.recordMove(oldRoot, newRoot);
    final scanning = attached.rescan();
    addTearDown(() async {
      if (!reveal.isCompleted) reveal.complete();
      try {
        await scanning;
      } finally {
        AttachedLibraryPortability.instance = previousPortability;
        AttachedLibraryRegistry.startupGate = previousGate;
        AttachedLibrariesRepository.portableMigrationGate =
            previousMigrationGate;
      }
    });

    final first = await buildCatalog().timeout(const Duration(seconds: 2));
    expect(
      first.getAllBooks().where((book) => book.source.isAttached),
      isEmpty,
    );
    expect(
      first.getAllBooks().where((book) => book.source.isOfficial),
      isNotEmpty,
    );
    expect(readPaths, isEmpty);
    expect(reveal.isCompleted, isFalse);

    reveal.complete();
    await scanning;
    expect(registry.libraries.single.path, path);
    expect(registry.libraries.single.isOk, isTrue);
    final next = await buildCatalog();
    expect(
      next.getAllBooks().where((book) => book.source.isAttached),
      isNotEmpty,
    );
    expect(readPaths, [path]);
    final opened = await registry.repositoryFor(original.slug);
    expect(await opened!.getBook(SeforimFixtureIds.bereshitId), isNotNull);
  });

  test('שורש נפרד: ספרים אישיים/<שם המסד>, עם הקטגוריות והמקור', () async {
    final library = await attach(
      attachedFixture('ספרייה', SeforimFixtureVariant.full),
    );

    final catalog = await buildCatalog();

    final root = _child(_child(catalog, _personalRoot)!, library.displayName)!;
    final torah = _child(_child(root, 'תנ"ך')!, 'תורה')!;
    expect(
      [for (final b in torah.books) b.title],
      [
        SeforimFixtureIds.bereshitTitle,
        SeforimFixtureIds.rashiTitle,
      ],
    );
    final book = torah.books.first;
    expect(book.source, BookSource.attached(library.slug));
    expect(book.categoryId, SeforimFixtureIds.torahCategoryId);
    expect(book.id, SeforimFixtureIds.bereshitId);
    // הספרים הרשמיים באותם שמות נשארים במקומם ובמקורם.
    final officialTorah = _child(_child(catalog, 'תנ"ך')!, 'תורה')!;
    expect(officialTorah.books.every((b) => b.source.isOfficial), isTrue);
  });

  test(
    'גרסה מקובץ המשתמש שספרה במסד מצורף: מוסתרת ומוצגת כגרסה (#4392)',
    () async {
      final library = await attach(
        attachedFixture('נוסחים', SeforimFixtureVariant.full),
      );
      final userDb =
          (await UserBooksDatabaseHolder.instance.repository).database;
      (await userDb.database).execute(
        'INSERT INTO user_attached_book_version (versionDb, versionBookTitle, '
        'primarySource, primaryTitle, versionTitle, source) '
        "VALUES (?, ?, 'o', ?, 'נוסח המסד', 'import')",
        [
          library.slug,
          SeforimFixtureIds.bereshitTitle,
          SeforimFixtureIds.bereshitTitle,
        ],
      );

      final catalog = await buildCatalog();

      final root = _child(
        _child(catalog, _personalRoot)!,
        library.displayName,
      )!;
      final torah = _child(_child(root, 'תנ"ך')!, 'תורה')!;
      expect(
        [for (final b in torah.books) b.title],
        [
          SeforimFixtureIds.rashiTitle,
        ],
      );
      final version = catalog.offTreeBooks.single;
      expect(version.source, library.source);
      final official = _child(_child(catalog, 'תנ"ך')!, 'תורה')!.books
          .firstWhere(
            (b) => b.title == SeforimFixtureIds.bereshitTitle,
          );
      final ofOfficial = provider.getPersonalVersionsOf(official);
      expect(ofOfficial.single.displayTitle, 'נוסח המסד');
      expect(identical(ofOfficial.single.separateBook, version), isTrue);
      final group = provider.getPersonalVersionsOf(version);
      expect(
        [for (final v in group) v.separateBook?.source],
        [
          BookSource.official,
          library.source,
        ],
      );
    },
  );

  test(
    'book_version_link במסד מצורף: הגרסה מוסתרת ומוצגת אצל הראשי (#4392)',
    () async {
      final path = attachedFixture('מוטמע', SeforimFixtureVariant.full);
      final raw = sqlite3.sqlite3.open(path);
      raw.execute(
        'CREATE TABLE book_version_link (versionBookId INTEGER, '
        'primarySource TEXT, primaryTitle TEXT, primaryCategoryPath TEXT, '
        'versionTitle TEXT, versionNotes TEXT, priority REAL)',
      );
      raw.execute(
        'INSERT INTO book_version_link VALUES '
        "(?, 'official', ?, 'תורה', 'כתר', 'הערה', 2), "
        "(999, 'official', ?, NULL, 'יתום', NULL, NULL)",
        [
          SeforimFixtureIds.bereshitId,
          SeforimFixtureIds.bereshitTitle,
          SeforimFixtureIds.bereshitTitle,
        ],
      );
      raw.close();
      final library = await attach(path);

      final catalog = await buildCatalog();

      final root = _child(
        _child(catalog, _personalRoot)!,
        library.displayName,
      )!;
      final torah = _child(_child(root, 'תנ"ך')!, 'תורה')!;
      expect(
        [for (final b in torah.books) b.title],
        [
          SeforimFixtureIds.rashiTitle,
        ],
      );
      final official = _child(_child(catalog, 'תנ"ך')!, 'תורה')!.books
          .firstWhere(
            (b) => b.title == SeforimFixtureIds.bereshitTitle,
          );
      final versions = provider.getPersonalVersionsOf(official);
      expect(versions.single.displayTitle, 'כתר');
      expect(versions.single.separateBook?.source, library.source);
      expect(versions.single.separateBook?.id, SeforimFixtureIds.bereshitId);
    },
  );

  test('נתיב הקטגוריה והנושאים מחושבים פעם אחת לקטגוריה', () async {
    final library = await attach(
      attachedFixture('ספרייה', SeforimFixtureVariant.full),
    );

    final catalog = await buildCatalog();

    final root = _child(_child(catalog, _personalRoot)!, library.displayName)!;
    final torah = _child(_child(root, 'תנ"ך')!, 'תורה')!;
    final [first, second] = torah.books;
    final expected = '$_personalRoot, ${library.displayName}, תנ"ך, תורה';
    expect(first.categoryPath, expected);
    expect(first.topics, expected);
    expect(second.categoryPath, expected);
    expect(second.topics, expected);
    expect(identical(first.categoryPath, second.categoryPath), isTrue);
    expect(identical(first.topics, second.topics), isTrue);
  });

  test('ספרי המסד המצורף בקטלוג ממופים ל-DB provider', () async {
    final library = await attach(
      attachedFixture('ספרייה', SeforimFixtureVariant.full),
    );
    provider.clearCache();
    await provider.initialize();
    final manager = LibraryProviderManager.instance;

    final catalog = await manager.buildLibraryCatalog({}, libraryPath);

    final books = _booksUnder(
      _child(catalog, _personalRoot)!,
    ).where((b) => b.source == library.source).toList();
    expect(books, isNotEmpty);
    for (final book in books) {
      expect(
        manager.providerForKeyForTesting(BookCompositeKey.fromBook(book)!),
        same(manager.databaseProvider),
        reason: book.title,
      );
    }
  });

  test(
    'מדפים רשמיים מסומנים בבניית העץ, גם אחרי מיזוג והסתרה (issue #2691)',
    () async {
      final separate = await attach(
        attachedFixture('נפרד', SeforimFixtureVariant.full),
      );

      var catalog = await buildCatalog();

      final officialTanach = _child(catalog, 'תנ"ך')!;
      expect(officialTanach.isOfficial, isTrue);
      expect(_child(officialTanach, 'תורה')!.isOfficial, isTrue);
      final personal = _child(catalog, _personalRoot)!;
      expect(personal.isOfficial, isFalse);
      final attachedRoot = _child(personal, separate.displayName)!;
      expect(
        [attachedRoot, ...attachedRoot.getAllCategories()].where(
          (c) => c.isOfficial,
        ),
        isEmpty,
      );

      // תיקייה שמשותפת לספרייה הרשמית ולמסד ממוזג נשארת רשמית.
      await attached.setPlacement(
        separate,
        AttachedLibraryPlacement.mergeIntoLibrary,
      );
      catalog = await buildCatalog();
      final mergedTorah = _child(_child(catalog, 'תנ"ך')!, 'תורה')!;
      expect(mergedTorah.isOfficial, isTrue);

      // העותק שבלי המוסתרים שומר את הסימון.
      final filtered = filterHiddenFromLibrary(
        catalog,
        HiddenLibrarySelection(
          bookKeys: {PerBookSettings.bookKey(mergedTorah.books.first)},
        ),
      );
      expect(_child(_child(filtered, 'תנ"ך')!, 'תורה')!.isOfficial, isTrue);
    },
  );

  test('מדפים אישיים שנשארו ב-seforim.db אינם רשמיים', () async {
    final db = sqlite3.sqlite3.open(
      p.join(libraryPath, DatabaseConstants.databaseFileName),
    );
    try {
      db.execute(
        'INSERT INTO category (id, parentId, title) VALUES '
        '(-1, NULL, ?), (-2, -1, ?), (-3, -2, ?)',
        [_personalRoot, 'משנה', 'מפרשים'],
      );
    } finally {
      db.close();
    }

    final catalog = await buildCatalog();
    final personal = _child(catalog, _personalRoot)!;
    expect(personal.isOfficial, isFalse);
    expect(personal.getAllCategories().map((c) => c.isOfficial), [
      false,
      false,
    ]);
    expect(_child(catalog, 'תנ"ך')!.isOfficial, isTrue);
  });

  group('book.leadsShelf רק בספרייה הרשמית (#6232)', () {
    /// מסד מצורף שכל ספריו מסומנים כמובילים.
    String leadingFixture(String name) {
      final path = attachedFixture(name, SeforimFixtureVariant.full);
      final db = sqlite3.sqlite3.open(path);
      db.execute(
        'ALTER TABLE book ADD COLUMN leadsShelf INTEGER NOT NULL DEFAULT 0',
      );
      db.execute('UPDATE book SET leadsShelf = 1');
      db.close();
      return path;
    }

    List<Book> attachedBooks(Library catalog) => [
      for (final book in [...catalog.getAllBooks(), ...catalog.offTreeBooks])
        if (book.source.isAttached) book,
    ];

    for (final placement in AttachedLibraryPlacement.values) {
      test('מסד מצורף עם leadsShelf=1 אינו מוביל: ${placement.name}', () async {
        final library = await attach(leadingFixture('מוביל'));
        await attached.setPlacement(library, placement);

        final catalog = await buildCatalog();
        final books = attachedBooks(catalog);
        expect(books, isNotEmpty);
        expect(books.where((b) => b.leadsShelf), isEmpty);
      });
    }

    test('user_books.db עם leadsShelf=1 אינו מוביל', () async {
      final userRepo = await UserBooksDatabaseHolder.instance.repository;
      final sourceId = await userRepo.insertSource('user-test', -20);
      final rootId = await userRepo.insertCategory(
        const migration_models.Category(
          title: _personalRoot,
          parentId: null,
          level: 0,
          orderIndex: 1,
        ),
      );
      final file = File(p.join(tempDir.path, 'personal.txt'))
        ..writeAsStringSync('ספר אישי\n');
      await userRepo.insertBook(
        migration_models.Book(
          categoryId: rootId,
          sourceId: sourceId,
          title: 'ספר אישי מוביל',
          filePath: file.path,
          fileType: 'txt',
        ),
      );
      final db = await userRepo.database.database;
      db.execute(
        'ALTER TABLE book ADD COLUMN leadsShelf INTEGER NOT NULL DEFAULT 0',
      );
      db.execute('UPDATE book SET leadsShelf = 1');

      final catalog = await buildCatalog();
      final book = catalog.getAllBooks().singleWhere(
        (b) => b.title == 'ספר אישי מוביל',
      );
      expect(book.source.isUser, isTrue);
      expect(book.leadsShelf, isFalse);
    });
  });

  test('מיזוג: ספרי המסד נכנסים לקטגוריות הספרייה לפי שם', () async {
    final library = await attach(
      attachedFixture('ממוזג', SeforimFixtureVariant.full),
    );
    await attached.setPlacement(
      library,
      AttachedLibraryPlacement.mergeIntoLibrary,
    );

    final catalog = await buildCatalog();

    expect(catalog.subCategories.where((c) => c.title == 'תנ"ך'), hasLength(1));
    final torah = _child(_child(catalog, 'תנ"ך')!, 'תורה')!;
    final sources = [for (final b in torah.books) b.source];
    expect(sources.where((s) => s.isOfficial), hasLength(2));
    // ספר בשם זהה לרשמי באותה קטגוריה הופך לגרסה שלו ואינו כפול בעץ (#4198).
    expect(sources.where((s) => s.isAttached), isEmpty);
    expect(catalog.offTreeBooks, hasLength(2));
    final official = torah.books.firstWhere(
      (b) => b.title == SeforimFixtureIds.bereshitTitle,
    );
    final versions = provider.getPersonalVersionsOf(official);
    expect(versions.single.displayTitle, library.displayName);
    expect(versions.single.separateBook?.source, library.source);
    expect(_child(catalog, _personalRoot), isNull);
  });

  test(
    'מיזוג: הצהרה מפורשת על ספר זהה לרשמי גוברת על הזיהוי האוטומטי',
    () async {
      final path = attachedFixture('מפורש', SeforimFixtureVariant.full);
      final raw = sqlite3.sqlite3.open(path);
      raw.execute(
        'CREATE TABLE book_version_link (versionBookId INTEGER, '
        'primarySource TEXT, primaryTitle TEXT, versionTitle TEXT)',
      );
      raw.execute(
        "INSERT INTO book_version_link VALUES (?, 'official', ?, 'נוסח מוצהר')",
        [SeforimFixtureIds.rashiId, SeforimFixtureIds.bereshitTitle],
      );
      raw.close();
      final library = await attach(path);
      await attached.setPlacement(
        library,
        AttachedLibraryPlacement.mergeIntoLibrary,
      );

      final catalog = await buildCatalog();

      final torah = _child(_child(catalog, 'תנ"ך')!, 'תורה')!;
      final official = torah.books.firstWhere(
        (b) => b.title == SeforimFixtureIds.bereshitTitle,
      );
      expect(
        [
          for (final v in provider.getPersonalVersionsOf(official))
            v.displayTitle,
        ],
        unorderedEquals([library.displayName, 'נוסח מוצהר']),
      );
      final rashi = torah.books.firstWhere(
        (b) => b.title == SeforimFixtureIds.rashiTitle,
      );
      expect(provider.getPersonalVersionsOf(rashi), isEmpty);
    },
  );

  test('מיזוג: ספר רשמי מוסתר אינו מעלים את הספר הזהה מהמסד', () async {
    final library = await attach(
      attachedFixture('מוסתר', SeforimFixtureVariant.full),
    );
    await attached.setPlacement(
      library,
      AttachedLibraryPlacement.mergeIntoLibrary,
    );
    Book torahBook(Library catalog, String title, bool official) =>
        _child(_child(catalog, 'תנ"ך')!, 'תורה')!.books.firstWhere(
          (b) => b.title == title && b.source.isOfficial == official,
        );
    final official = torahBook(
      await buildCatalog(),
      SeforimFixtureIds.bereshitTitle,
      true,
    );
    await const HiddenLibraryStore().save(
      HiddenLibrarySelection(bookKeys: {PerBookSettings.bookKey(official)}),
    );

    final catalog = await buildCatalog();

    final own = torahBook(catalog, SeforimFixtureIds.bereshitTitle, false);
    expect(own.source, library.source);
    expect(catalog.offTreeBooks.single.title, SeforimFixtureIds.rashiTitle);
  });

  test('בנפרד: ספר בשם זהה לרשמי נשאר ספר רגיל', () async {
    final library = await attach(
      attachedFixture('נפרד', SeforimFixtureVariant.full),
    );

    final catalog = await buildCatalog();

    expect(catalog.offTreeBooks, isEmpty);
    final root = _child(_child(catalog, _personalRoot)!, library.displayName)!;
    expect(_booksUnder(root), hasLength(2));
  });

  for (final placement in AttachedLibraryPlacement.values) {
    test('מצב האינדקס מכבד מקור של מסד מצורף: ${placement.name}', () async {
      final library = await attach(
        attachedFixture('אישי', SeforimFixtureVariant.full),
      );
      await attached.setPlacement(library, placement);
      final catalog = await buildCatalog();
      final books = catalog.getIndexableBooks();
      final officialBooks = books
          .where((book) => book.source.isOfficial)
          .toList();
      final attachedBooks = books
          .where((book) => book.source.isAttached)
          .toList();
      expect(officialBooks, isNotEmpty);
      expect(attachedBooks, isNotEmpty);

      for (final mode in [IndexUpdateMode.all, IndexUpdateMode.libraryOnly]) {
        expect(
          IndexingRepository.booksForIndexing(
            books,
            includePdfBooks: true,
            hidden: const HiddenLibrarySelection(),
            library: catalog,
            mode: mode,
          ),
          mode == IndexUpdateMode.all ? books : officialBooks,
          reason: mode.name,
        );
        final events = buildRefreshIndexingPlan(
          library: catalog,
          newBooks: attachedBooks,
          changedBooks: attachedBooks,
          indexWholeLibrary: false,
          reconcile: false,
          indexUpdateMode: mode,
        );
        if (mode == IndexUpdateMode.libraryOnly) {
          expect(events, isEmpty);
        } else {
          final run = events.single as RunIndexing;
          expect(run.books, attachedBooks);
          expect(run.check.books, attachedBooks);
          expect(run.changedBooks, isEmpty);
        }
      }
    });
  }

  test('מסד מוסתר או לא נגיש — ספריו אינם בעץ', () async {
    final hidden = await attach(
      attachedFixture('מוסתר', SeforimFixtureVariant.full),
    );
    await attached.setHidden(hidden, true);
    final removablePath = attachedFixture('נשלף', SeforimFixtureVariant.full);
    await attach(removablePath);
    File(removablePath).deleteSync();

    final catalog = await buildCatalog();

    final attachedBooks = catalog.getAllBooks().where(
      (b) => b.source.isAttached,
    );
    expect(attachedBooks, isEmpty);

    await attached.rescan();
    expect(
      registry.libraries.map((l) => l.status),
      contains(AttachedLibraryStatus.unreachable),
    );
  });

  String declaringFolder(String name, String folder) {
    final path = attachedFixture(name, SeforimFixtureVariant.full);
    final db = sqlite3.sqlite3.open(path);
    db.execute("INSERT INTO schema_meta VALUES ('library_folder', ?)", [
      folder,
    ]);
    db.close();
    return path;
  }

  test(
    'תיקייה מוצהרת: בשורש העץ, בלי קשר למיקום שנבחר ולהגדרת המיזוג',
    () async {
      await Settings.setValue<bool>(
        SettingsRepository.keyMergeUserBooksIntoLibrary,
        true,
      );
      final library = await attach(declaringFolder('מוצהר', 'ספריית רני'));
      expect(library.rootFolder, 'ספריית רני');
      await attached.setPlacement(
        library,
        AttachedLibraryPlacement.mergeIntoLibrary,
      );

      final catalog = await buildCatalog();

      final folder = _child(catalog, 'ספריית רני')!;
      expect(folder.parent, same(catalog));
      final torah = _child(_child(folder, 'תנ"ך')!, 'תורה')!;
      expect(
        [for (final b in torah.books) b.source],
        everyElement(library.source),
      );
      expect(torah.books, hasLength(2));
      expect(_child(catalog, _personalRoot), isNull);
      final officialTorah = _child(_child(catalog, 'תנ"ך')!, 'תורה')!;
      expect(officialTorah.books.every((b) => b.source.isOfficial), isTrue);
    },
  );

  test('מיזוג מסד רגיל שומר על תיקייה מוצהרת נפרדת', () async {
    final root = await attach(declaringFolder('מוצהר', 'ספריית רני'));
    final regularPath = attachedFixture('רגיל', SeforimFixtureVariant.full);
    final db = sqlite3.sqlite3.open(regularPath);
    db.execute("UPDATE category SET title='ספריית רני' WHERE parentId IS NULL");
    db.close();
    final regular = await attach(regularPath);
    await attached.setPlacement(
      regular,
      AttachedLibraryPlacement.mergeIntoLibrary,
    );
    final catalog = await buildCatalog();
    final roots = catalog.subCategories.where((c) => c.title == 'ספריית רני');
    expect(roots.map((c) => _booksUnder(c).map((b) => b.source).toSet()), [
      {root.source},
      {regular.source},
    ]);
  });

  test('קורא רואה את כל מפתחות המסד המצורף יחד', () async {
    final path = attachedFixture('מצורף', SeforimFixtureVariant.full);
    final db = sqlite3.sqlite3.open(path);
    db.execute('UPDATE book SET title = ? WHERE id = ?', [
      'א מצורף',
      SeforimFixtureIds.bereshitId,
    ]);
    db.execute('UPDATE book SET title = ? WHERE id = ?', [
      'ב מצורף',
      SeforimFixtureIds.rashiId,
    ]);
    db.close();
    await attach(path);
    await provider.initialize();
    final previousSlice = DatabaseLibraryProvider.catalogTreeSliceMs;
    DatabaseLibraryProvider.catalogTreeSliceMs = 0;
    addTearDown(
      () => DatabaseLibraryProvider.catalogTreeSliceMs = previousSlice,
    );

    final observed = Completer<List<bool>>();
    final metadata = _AttachedReadProbe((title) {
      if (title != 'א מצורף') return;
      Timer.run(
        () => observed.complete(
          Future.wait([
            provider.hasBook(
              'א מצורף',
              SeforimFixtureIds.torahCategoryId,
              'txt',
            ),
            provider.hasBook(
              'ב מצורף',
              SeforimFixtureIds.torahCategoryId,
              'txt',
            ),
          ]),
        ),
      );
    });
    await provider.buildLibraryCatalog(metadata, libraryPath);
    expect(await observed.future, [true, true]);
  });

  test('רענוני קטלוג מקבילים בונים שורשים נפרדים', () async {
    await attach(declaringFolder('מוצהר', 'ספריית רני'));
    await provider.initialize();
    final catalogs = await Future.wait([
      provider.buildLibraryCatalog({}, libraryPath),
      provider.buildLibraryCatalog({}, libraryPath),
    ]);
    final roots = catalogs
        .map((catalog) => _child(catalog, 'ספריית רני'))
        .toList();
    expect(roots.whereType<Category>(), hasLength(2));
    expect(roots[0]!.parent, same(catalogs[0]));
    expect(roots[1]!.parent, same(catalogs[1]));
    expect(roots.map((c) => _booksUnder(c!).length), [2, 2]);
  });

  test('הסתרת תיקייה מוצהרת אינה מסתירה קטגוריה באותו שם', () async {
    await attach(declaringFolder('מתנגש', 'תנ"ך'));
    final catalog = await buildCatalog();
    final matches = catalog.subCategories.where((c) => c.title == 'תנ"ך');
    expect(matches, hasLength(2));
    expect(matches.map((c) => c.path).toSet(), hasLength(2));
    expect(matches.map((c) => c.displayPath).toSet(), {'/תנ"ך'});
    final declared = matches.singleWhere(
      (category) => category.personalSource?.isAttached == true,
    );
    final regular = matches.singleWhere(
      (category) => !identical(category, declared),
    );
    final hidden = HiddenLibrarySelection(categoryPaths: {declared.path});
    final filtered = filterHiddenFromLibrary(catalog, hidden);
    expect(
      filtered.subCategories
          .singleWhere((category) => category.title == 'תנ"ך')
          .path,
      regular.path,
    );
    final filteredRegular = filterHiddenFromLibrary(
      catalog,
      HiddenLibrarySelection(categoryPaths: {regular.path}),
    );
    expect(
      filteredRegular.subCategories
          .singleWhere((category) => category.title == 'תנ"ך')
          .path,
      declared.path,
    );
  });

  test('שני מסדים שמצהירים על אותה תיקייה חולקים אותה', () async {
    await attach(declaringFolder('ראשון', 'ספריית רני'));
    await attach(declaringFolder('שני', 'ספריית רני'));

    final catalog = await buildCatalog();

    expect(
      catalog.subCategories.where((c) => c.title == 'ספריית רני'),
      hasLength(1),
    );
    final folder = _child(catalog, 'ספריית רני')!;
    expect(folder.subCategories.where((c) => c.title == 'תנ"ך'), hasLength(1));
    expect(
      {for (final b in _booksUnder(folder)) b.source},
      hasLength(2),
    );
  });

  test('תיקייה בשם קטגוריה רשמית אינה מתמזגת לתוכה', () async {
    final library = await attach(declaringFolder('מתנגש', 'תנך'));

    final catalog = await buildCatalog();

    final official = _child(catalog, 'תנ"ך')!;
    expect(_booksUnder(official).every((b) => b.source.isOfficial), isTrue);
    final folder = _child(catalog, 'תנך')!;
    expect(folder.parent, same(catalog));
    expect(
      _booksUnder(folder).map((b) => b.source),
      everyElement(library.source),
    );
  });

  test('מסד שצורף לפני התכונה נבדק שוב ומקבל את התיקייה', () async {
    final library = await attach(declaringFolder('ותיק', 'ספריית רני'));
    registry.update([
      library.copyWith(clearRootFolder: true, rootFolderProbed: false),
    ]);

    await attached.rescan();

    final refreshed = attached.libraries.single;
    expect(refreshed.rootFolder, 'ספריית רני');
    expect(refreshed.rootFolderProbed, isTrue);
  });

  test('מסד בלי טבלת קטגוריות — הספרים ישירות תחת שם המסד', () async {
    final library = await attach(
      attachedFixture('ללא-קטגוריות', SeforimFixtureVariant.missingCategory),
    );

    final catalog = await buildCatalog();

    final root = _child(_child(catalog, _personalRoot)!, library.displayName)!;
    expect(root.subCategories, isEmpty);
    expect(
      [for (final b in root.books) b.title],
      [
        SeforimFixtureIds.bereshitTitle,
        SeforimFixtureIds.rashiTitle,
      ],
    );
  });

  test('פתיחת ספר מצורף: טקסט ותוכן עניינים מהמסד שלו', () async {
    final library = await attach(
      attachedFixture('קריאה', SeforimFixtureVariant.full),
    );
    final minimal = await attach(
      attachedFixture('מינימלי', SeforimFixtureVariant.minimal),
    );
    final catalog = await buildCatalog();
    final books = _booksUnder(_child(catalog, _personalRoot)!);
    final book = books.firstWhere(
      (b) =>
          b.source == library.source &&
          b.title == SeforimFixtureIds.bereshitTitle,
    );
    final bare = books.firstWhere(
      (b) =>
          b.source == minimal.source &&
          b.title == SeforimFixtureIds.bereshitTitle,
    );
    final manager = LibraryProviderManager.instance..resetForTesting();

    final text = await manager.getBookText(
      book.title,
      categoryId: book.categoryId,
      fileType: 'txt',
      preferSource: book.source,
    );
    final officialText = await manager.getBookText(
      book.title,
      categoryId: book.categoryId,
      fileType: 'txt',
    );
    final toc = await manager.getBookToc(
      book.title,
      categoryId: book.categoryId,
      fileType: 'txt',
      preferSource: book.source,
    );
    final bareText = await manager.getBookText(
      bare.title,
      categoryId: bare.categoryId,
      fileType: 'txt',
      preferSource: bare.source,
    );
    final bareToc = await manager.getBookToc(
      bare.title,
      categoryId: bare.categoryId,
      fileType: 'txt',
      preferSource: bare.source,
    );

    expect(text!.split('\n'), hasLength(3));
    expect(text.split('\n').every((l) => l.startsWith('קריאה: ')), isTrue);
    expect(officialText, isNot(contains('קריאה: ')));
    expect([for (final e in toc!) e.text], ['פרק א']);
    expect(bareText!.split('\n').first, startsWith('מינימלי: '));
    expect(bareToc ?? const [], isEmpty);
    // המסלול של הקורא: טווח שורות מהמסד של הספר.
    final range = await TextBookRepository(
      fileSystem: FileSystemData.instance,
    ).getBookContentRange(book as TextBook, startLine: 1, endLine: 2);
    expect(range?.lines, ['קריאה: שורה ב', 'קריאה: שורה ג']);
    // בלי תוכן עניינים במסד, ה-fallback אינו לוקח את זה של הספר הרשמי.
    expect(await loadBookToc(bare as TextBook), isEmpty);
    expect(
      [for (final e in await loadBookToc(book)) e.text],
      ['פרק א'],
    );
  });

  test('מסד שהוסר מהרשימה — הספר אינו נפתח ואינו נופל לספר הרשמי', () async {
    final library = await attach(
      attachedFixture('הוסר', SeforimFixtureVariant.full),
    );
    await buildCatalog();
    await attached.remove(library);

    final text = await DatabaseLibraryProvider.instance.getBookText(
      SeforimFixtureIds.bereshitTitle,
      SeforimFixtureIds.torahCategoryId,
      'txt',
      preferSource: library.source!,
    );
    expect(text, isNull);
  });

  group('בידוד מסד איטי או מת בבניית העץ', () {
    Future<AttachedLibraryStatus> statusSettled(
      AttachedLibrary library,
      AttachedLibraryStatus expected,
    ) async {
      for (var i = 0; i < 100; i++) {
        final current = registry.libraries
            .firstWhere((l) => l.path == library.path)
            .status;
        if (current == expected) return current;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return registry.libraries
          .firstWhere((l) => l.path == library.path)
          .status;
    }

    test('מסד שנתקע: העץ נבנה בלעדיו, והוא מצטרף כשהקריאה מסתיימת', () async {
      final fast = await attach(
        attachedFixture('מהיר', SeforimFixtureVariant.full),
      );
      final slow = await attach(
        attachedFixture('איטי', SeforimFixtureVariant.full),
      );
      final release = Completer<void>();
      DatabaseLibraryProvider.attachedCatalogTimeout = const Duration(
        milliseconds: 100,
      );
      DatabaseLibraryProvider.attachedCatalogReader = (target) async {
        if (target.path == slow.path) await release.future;
        expect(target.untrusted, isTrue);
        return readAttachedCatalogSync(target);
      };

      final stopwatch = Stopwatch()..start();
      final catalog = await buildCatalog();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
      final personal = _child(catalog, _personalRoot)!;
      expect(_child(personal, fast.displayName), isNotNull);
      expect(_child(personal, slow.displayName), isNull);
      expect(
        await statusSettled(slow, AttachedLibraryStatus.unreachable),
        AttachedLibraryStatus.unreachable,
      );
      // בכרטיס: "נטען" ולא "לא זמין" כל עוד הקריאה רצה.
      expect(attached.loadingPaths.value, {slow.path});
      expect(
        attached.isLoading(
          attached.libraries.firstWhere((l) => l.path == slow.path),
        ),
        isTrue,
      );

      release.complete();
      expect(
        await statusSettled(slow, AttachedLibraryStatus.ok),
        AttachedLibraryStatus.ok,
      );
      await pumpEventQueue();
      expect(attached.loadingPaths.value, isEmpty);
      final rebuilt = await buildCatalog();
      expect(
        _child(_child(rebuilt, _personalRoot)!, slow.displayName),
        isNotNull,
      );
    });

    test('קובץ שנעלם: מסומן לא-זמין, ושאר המסדים נטענים', () async {
      final kept = await attach(
        attachedFixture('נשאר', SeforimFixtureVariant.full),
      );
      final gone = await attach(
        attachedFixture('נעלם', SeforimFixtureVariant.full),
      );
      await registry.closeAll();
      File(gone.path).deleteSync();

      final catalog = await buildCatalog();
      final personal = _child(catalog, _personalRoot)!;
      expect(_child(personal, kept.displayName), isNotNull);
      expect(_child(personal, gone.displayName), isNull);
      expect(
        await statusSettled(gone, AttachedLibraryStatus.unreachable),
        AttachedLibraryStatus.unreachable,
      );
      expect(attached.loadingPaths.value, isEmpty);
    });

    test('קריאה שנכשלה: המסד מדולג בלי להפיל את העץ', () async {
      final ok = await attach(
        attachedFixture('תקין', SeforimFixtureVariant.full),
      );
      final broken = await attach(
        attachedFixture('שבור', SeforimFixtureVariant.full),
      );
      DatabaseLibraryProvider.attachedCatalogReader = (target) async {
        if (target.path == broken.path) throw StateError('corrupt');
        return readAttachedCatalogSync(target);
      };

      final catalog = await buildCatalog();
      final personal = _child(catalog, _personalRoot)!;
      expect(_child(personal, ok.displayName), isNotNull);
      expect(_child(personal, broken.displayName), isNull);
    });

    test('הקריאה במסלול האמיתי רצה ב-isolate על חיבור מוקשח', () async {
      final library = await attach(
        attachedFixture('מבודד', SeforimFixtureVariant.full),
      );
      final path = library.path;
      final rows = await _readInIsolate(path);
      expect(rows.missing, isFalse);
      expect(rows.books, hasLength(2));
      expect(rows.authors, isNotEmpty);
    });
  });
}

/// top-level: closure בתוך הבדיקה היה לוכד את כל ה-scope (Future לא-שליח).
Future<AttachedCatalogRows> _readInIsolate(String path) => Isolate.run(
  () =>
      readAttachedCatalogSync((path: path, untrusted: true, immutable: false)),
);

class _AttachedReadProbe extends MapView<String, Map<String, dynamic>> {
  _AttachedReadProbe(this.onLookup) : super(const {});
  final void Function(Object?) onLookup;

  @override
  Map<String, dynamic>? operator [](Object? key) {
    onLookup(key);
    return null;
  }
}
