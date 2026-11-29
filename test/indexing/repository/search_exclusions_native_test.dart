import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('FFI: החרגה מחיפוש שומרת ספירות, אתחול וחפיפה עם הסתרה כללית', () async {
    expect(await tryInitSearchEngine(), isTrue, reason: searchEngineSkipReason);
    expect(searchEngineLoadedLibraryPath, isNotNull);
    final root = await Directory.systemTemp.createTemp('search_exclusions_');
    final indexPath = '${root.path}/index';
    Directory(indexPath).createSync();
    var engine = await SearchEngine.newInstance(path: indexPath);
    final provider = TantivyDataProvider.forTesting(Future.value(engine))
      ..activeIndexPath = indexPath;
    final cache = MemoryCacheProvider();
    await Settings.init(cacheProvider: cache);
    const general = HiddenLibraryStore();
    const search = HiddenLibraryStore.searchOnly();
    await general.resetRuntimeStateForAppRestart();
    addTearDown(() async {
      engine.dispose();
      await general.resetRuntimeStateForAppRestart();
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await root.delete(recursive: true);
    });

    final hidden = TextBook(id: 1, title: 'מוסתר מהספרייה');
    final excluded = TextBook(id: 2, title: 'מוחרג מחיפוש');
    final visible = TextBook(id: 3, title: 'ספר גלוי');
    final library = Library(categories: []);
    Category shelf(String title, List<Book> books) => Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 0,
      subCategories: [],
      books: books,
      parent: library,
    );
    final excludedCategory = shelf('מהדורות כפולות', [hidden, excluded]);
    library.subCategories.addAll([
      excludedCategory,
      shelf('מהדורה ראשית', [visible]),
    ]);
    var repository = _InlineTextRepository(provider);

    Future<void> expectIndex(Map<String, int> counts) async {
      expect(await engine.countDocumentsByFilePath(), counts);
      expect(
        await engine.countExact(
          query: 'משותפת',
          facets: ['/'],
          matchNikud: false,
          matchTaamim: false,
        ),
        counts.values.fold<int>(0, (sum, count) => sum + count),
      );
    }

    final initial = await repository.runIndexing(
      library,
      onProgress: (_, _) {},
    );
    expect(initial.isClean, isTrue, reason: initial.failures.toString());
    expect(initial.indexedBooks, 3);
    await expectIndex({'id:1': 2, 'id:2': 2, 'id:3': 2});

    await general.save(
      HiddenLibrarySelection(bookKeys: {PerBookSettings.bookKey(hidden)}),
    );
    await search.save(
      HiddenLibrarySelection(categoryPaths: {excludedCategory.path}),
    );
    expect(repository.eligibleBookCount(library), 1);
    expect(await repository.dropHiddenIndexEntries(library), isTrue);
    await expectIndex({'id:3': 2});
    expect(
      filterHiddenFromLibrary(library, general.load()).getAllBooks(),
      [excluded, visible],
    );

    // פתיחת האינדקס מחדש והעדפות שמורות: אין יצירה מחדש של המסמכים המוחרגים.
    engine.dispose();
    engine = await SearchEngine.newInstance(path: indexPath);
    provider.engine = Future.value(engine);
    await provider.engine;
    provider.indexedFilePaths
      ..clear()
      ..addAll(await engine.getIndexedFilePaths());
    await Settings.init(cacheProvider: cache);
    await general.resetRuntimeStateForAppRestart();
    repository = _InlineTextRepository(provider);
    expect(search.load().categoryPaths, {excludedCategory.path});
    final restarted = await repository.runIndexing(
      library,
      onProgress: (_, _) {},
    );
    expect(restarted.isClean, isTrue, reason: restarted.failures.toString());
    expect(restarted.indexedBooks, 0);
    expect(await repository.hasUnindexedBooks(library), isFalse);
    await expectIndex({'id:3': 2});

    // הספר עדיין שייך לקטגוריה המוחרגת, גם אחרי ביטול ההסתרה הכללית שלו.
    final beforeUnhide = general.loadForIndex();
    await general.save(const HiddenLibrarySelection());
    expect(
      hiddenIndexDelta(
        library,
        beforeUnhide,
        general.loadForIndex(),
      ).newlyVisible,
      isEmpty,
    );
    final stillExcluded = await repository.runIndexing(
      library,
      onProgress: (_, _) {},
    );
    expect(stillExcluded.isClean, isTrue);
    expect(stillExcluded.indexedBooks, 0);
    await expectIndex({'id:3': 2});

    // הסרת הקטגוריה מחזירה רק את הספר שאינו מוסתר בנפרד.
    await general.save(
      HiddenLibrarySelection(bookKeys: {PerBookSettings.bookKey(hidden)}),
    );
    final beforeSearchClear = general.loadForIndex();
    await search.save(const HiddenLibrarySelection());
    final searchDelta = hiddenIndexDelta(
      library,
      beforeSearchClear,
      general.loadForIndex(),
    );
    expect(searchDelta.newlyVisible, [excluded]);
    expect(searchDelta.newlyHidden, isEmpty);
    final restored = await repository.runIndexing(
      library,
      books: searchDelta.newlyVisible,
      onProgress: (_, _) {},
    );
    expect(restored.isClean, isTrue, reason: restored.failures.toString());
    expect(restored.indexedBooks, 1);
    await expectIndex({'id:2': 2, 'id:3': 2});

    final beforeGeneralClear = general.loadForIndex();
    await general.save(const HiddenLibrarySelection());
    final generalDelta = hiddenIndexDelta(
      library,
      beforeGeneralClear,
      general.loadForIndex(),
    );
    expect(generalDelta.newlyVisible, [hidden]);
    final allVisible = await repository.runIndexing(
      library,
      books: generalDelta.newlyVisible,
      onProgress: (_, _) {},
    );
    expect(allVisible.isClean, isTrue, reason: allVisible.failures.toString());
    expect(allVisible.indexedBooks, 1);
    await expectIndex({'id:1': 2, 'id:2': 2, 'id:3': 2});
    final repeated = await repository.runIndexing(
      library,
      onProgress: (_, _) {},
    );
    expect(repeated.isClean, isTrue);
    expect(repeated.indexedBooks, 0);
    await expectIndex({'id:1': 2, 'id:2': 2, 'id:3': 2});
  });
}

/// תוכן קצר וקבוע במקום קריאת ספר מהמסד; סינון, כתיבה, מחיקה וחיפוש הם אמיתיים.
class _InlineTextRepository extends IndexingRepository {
  _InlineTextRepository(super.provider);

  @override
  Future<
    ({
      Uint8List? bytes,
      String? text,
      int? libraryDbBookId,
      int? userBooksDbBookId,
      int? attachedDbBookId,
      Uint32List? dataUriLines,
    })
  >
  loadTextBookSource(TextBook book) async => (
    bytes: null,
    text: 'משותפת ראשונה\nמשותפת שנייה',
    libraryDbBookId: null,
    userBooksDbBookId: null,
    attachedDbBookId: null,
    dataUriLines: null,
  );
}
