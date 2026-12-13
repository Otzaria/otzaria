import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/personal_notes_book_filter.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Library library;
  late Category category;

  setUp(() async {
    expect(
      AppPaths.debugProfileDataRootPath,
      startsWith(p.join(Directory.systemTemp.path, 'otzaria_test_data_')),
    );
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_book_filter_');
    AppPaths.debugOverrideDataRootPath(root.path);
    final path = p.join(root.path, 'seforim.db');
    await Settings.setValue(SettingsRepository.keyDatabasesPath, root.path);
    await Settings.setValue(SettingsRepository.keyDbEffectivePath, path);
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'library'),
    );
    expect(await AppPaths.getDataRootPath(), root.path);
    expect(
      Settings.getValue<String>(SettingsRepository.keyDbEffectivePath),
      path,
    );
    expect(await AppPaths.resolveCacheDbPath(), p.join(root.path, 'cache.db'));
    // ReferenceBooksCache prunes in the background. Open its isolated cache
    // before warmUp so teardown can drain it before switching data roots.
    await CacheDatabaseHolder.instance.repository;
    final database = MyDatabase.withPath(path);
    await SeforimRepository(database).ensureInitialized();
    final db = await database.database;
    db.execute(
      "INSERT INTO book (id, categoryId, sourceId, title, isBaseBook) VALUES (1,1,1,'אחד',1),(2,1,1,'שניים',0),(3,1,1,'שלושה',1)",
    );
    db.execute(
      "INSERT OR REPLACE INTO author (id,name) VALUES (1,'מחבר א'),(2,'מחבר ב')",
    );
    db.execute(
      'INSERT INTO book_author (bookId,authorId) VALUES (1,1),(2,2),(3,2)',
    );
    db.execute(
      "INSERT OR REPLACE INTO generation (id,name) VALUES (1,'ראשונים'),(2,'אחרונים')",
    );
    db.execute(
      'INSERT INTO book_generation (bookId,generationId) VALUES (1,1),(2,2),(3,1)',
    );
    database.close();
    await UserBooksDatabaseHolder.instance.close();
    await SqliteDataProvider.instance.dispose();
    await SqliteDataProvider.instance.initialize();
    GenerationCache.instance.clear();
    BookFacetMetadataCache.instance.clear();
    ReferenceBooksCache.instance.clear();
    category = Category(
      title: 'מדף',
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: [],
      books: [],
      parent: null,
    );
    library = Library(categories: [category]);
    category.parent = library;
    category.books = [
      TextBook(id: 1, title: 'אחד', category: category),
      TextBook(id: 2, title: 'שניים', category: category),
      TextBook(id: 3, title: 'שלושה', category: category),
    ];
  });

  tearDown(() async {
    BookFacetMetadataCache.instance.clear();
    GenerationCache.instance.clear();
    ReferenceBooksCache.instance.clear();
    await CacheDatabaseHolder.instance.close();
    await UserBooksDatabaseHolder.instance.close();
    await SqliteDataProvider.instance.dispose();
    DbReadWorker.disposeForTesting();
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await Settings.setValue(SettingsRepository.keyDbEffectivePath, '');
    await Settings.setValue(SettingsRepository.keyLibraryPath, '');
    AppPaths.debugOverrideDataRootPath(null);
    if (!Platform.isWindows) await root.delete(recursive: true);
  });

  Future<Set<String>?> filter(List<String> facets, {Library? catalog}) =>
      personalNotesBooksForFacets(
        facets,
        catalog ?? library,
        cancellation: PersonalNotesSearchCancellation(),
      );

  test(
    'only an open scope includes general and unavailable-source notes',
    () async {
      expect(
        await personalNotesBooksForFacets(
          ['/'],
          null,
          cancellation: PersonalNotesSearchCancellation(),
        ),
        isNull,
      );
      expect(await filter([]), isEmpty);
      expect(await filter([FacetHelper.personalNotesFacet]), isNull);
      expect(await filter(['/missing']), isEmpty);
      await expectLater(
        personalNotesBooksForFacets(
          ['/מדף'],
          null,
          cancellation: PersonalNotesSearchCancellation(),
        ),
        throwsA(isA<PersonalNotesFilterUnavailable>()),
      );
    },
  );

  test('category and exact book use stable identity and source-qualified note keys', () async {
    final official = TextBook(id: 20, title: 'אותה כותרת', category: category);
    final user = TextBook(
      id: 20,
      title: 'אותה כותרת',
      category: category,
      source: BookSource.user,
    );
    final attached = TextBook(
      id: 20,
      title: 'אותה כותרת',
      category: category,
      source: BookSource.attached('local'),
    );
    category.books = [official, user, attached];
    expect(await filter(['/מדף']), {
      'אותה כותרת',
      'אותה כותרת|user',
      'אותה כותרת|db:local',
    });
    expect(await filter([FacetHelper.buildBookFacet('/מדף', user)]), {
      'אותה כותרת|user',
    });
    expect(await filter([FacetHelper.buildBookFacet('/מדף', attached)]), {
      'אותה כותרת|db:local',
    });
  });

  test('author OR is combined with era and base AND before SQL', () async {
    expect(
      await filter([
        '/',
        '/author/מחבר א',
        '/author/מחבר ב',
        '/era/ראשונים',
        '/base',
      ]),
      {'אחד', 'שלושה'},
    );
    expect(await filter(['/', '/author/מחבר א', '/era/אחרונים']), isEmpty);
    expect(await filter(['/author/מחבר ב']), {'שניים', 'שלושה'});
  });

  test(
    'base classification honors indexing categoryPath for off-tree books',
    () async {
      final alternate = TextBook(
        id: 4,
        title: 'שמות',
        category: category,
        categoryPath: 'תנ"ך, תורה',
      );
      library.offTreeBooks = [alternate];
      expect(await filter(['/', '/base']), contains('שמות'));
      expect(await filter([FacetHelper.buildBookFacet('/מדף', alternate)]), {
        'שמות',
      });
    },
  );

  test(
    'failed era warmup is unavailable and can retry after metadata loaded',
    () async {
      await BookFacetMetadataCache.instance.warmUp();
      expect(BookFacetMetadataCache.instance.isLoaded, isTrue);
      GenerationCache.instance.clear();
      await DbReadWorker.suspendForExternalWrite();
      try {
        await expectLater(
          filter(['/', '/era/ראשונים']),
          throwsA(isA<PersonalNotesFilterUnavailable>()),
        );
        expect(GenerationCache.instance.isLoaded, isFalse);
      } finally {
        await DbReadWorker.resumeAfterExternalWrite();
      }
      expect(await filter(['/', '/era/ראשונים']), {'אחד', 'שלושה'});
    },
  );

  test('catalog scanning yields and observes its own cancellation', () async {
    category.books = [
      for (var i = 0; i < 600; i++)
        TextBook(id: i, title: 'ספר $i', category: category),
    ];
    final token = PersonalNotesSearchCancellation();
    final pending = personalNotesBooksForFacets(
      ['/מדף'],
      library,
      cancellation: token,
    );
    scheduleMicrotask(token.cancel);
    await expectLater(pending, throwsA(isA<PersonalNotesSearchCancelled>()));
    expect(await filter(['/מדף']), hasLength(600));
  });
}
