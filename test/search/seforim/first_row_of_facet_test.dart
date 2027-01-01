import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/app_seforim_db.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_search_engine_operations.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria_search/seforim_db.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/search_engine_test_init.dart';

/// #7625: לחיצה על קטגוריה בעץ התוצאות גוללת אליה. המנוע מחזיק את כל
/// התוצאות ונותן כל חלון מהן, ולכן צריך רק לדעת באיזו שורה מתחילה הקטגוריה,
/// בלי לטעון את העמודים שלפניה. כאן משווים את השורה שנמצאה לשורה הראשונה של
/// הקטגוריה ברשימה המלאה, על המנוע האמיתי.
void main() async {
  final ready = await tryInitSearchEngine();
  if (!ready) {
    test('first row of a facet', () {}, skip: searchEngineSkipReason);
    return;
  }

  const gateway = SearchEngineGateway();
  const categories = ['ראשונה', 'שנייה', 'שלישית'];
  const booksPerCategory = 3;
  late Directory dir;
  late SeforimLibrary library;
  late SeforimSearchEngineOperations engine;

  int categoryOf(int book) => (book - 1) ~/ booksPerCategory;
  String facetOf(int c) => '/${categories[c]}';
  // דור הפוך לסדר הקטלוג בכל קטגוריה, וקטגוריה אחרונה בדור הראשון
  int generationOf(int book) =>
      (categoryOf(book) + 1) % categories.length * 10 +
      (booksPerCategory - (book - 1) % booksPerCategory);

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    dir = await Directory.systemTemp.createTemp('first-row-of-');
    final dbPath = '${dir.path}/seforim.db';
    final db = sqlite3.sqlite3.open(dbPath)
      ..execute(
        'CREATE TABLE category (id INTEGER PRIMARY KEY, parentId INTEGER, '
        'title TEXT, level INTEGER, orderIndex INTEGER)',
      )
      ..execute(
        'CREATE TABLE book (id INTEGER PRIMARY KEY, categoryId INTEGER, '
        'title TEXT, orderIndex INTEGER, contentHash INTEGER)',
      )
      ..execute(
        'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, '
        'lineIndex INTEGER, content, heRef TEXT, tocEntryId INTEGER)',
      );
    final insert = db.prepare('INSERT INTO line VALUES (?, ?, ?, ?, ?, NULL)');
    db.execute('BEGIN');
    var id = 1;
    for (final (c, title) in categories.indexed) {
      db.execute('INSERT INTO category VALUES (?, NULL, ?, 0, ?)', [
        c + 1,
        title,
        c + 1,
      ]);
    }
    for (var book = 1; book <= categories.length * booksPerCategory; book++) {
      db.execute('INSERT INTO book VALUES (?, ?, ?, ?, ?)', [
        book,
        categoryOf(book) + 1,
        'ספר $book',
        book,
        book,
      ]);
      // מספר שונה של תוצאות בכל ספר, כדי שהספירה תהיה משמעותית
      for (var k = 0; k < 4 + book; k++) {
        final text = k.isEven ? 'אמר רבי יוחנן $k' : 'תניא נמי הכי $k';
        insert.execute([id++, book, k, text, 'ספר $book $k']);
      }
    }
    db.execute('COMMIT');
    insert.close();
    db.close();

    final index = '${dir.path}/index';
    await SeforimLibrary.buildOrUpdateIndex(
      appSeforimOpener(dbPath),
      index,
      options: SeforimBackend.indexOptions,
    ).drain<void>();
    library = await SeforimLibrary.open(
      index,
      source: AppSeforimDb(dbPath, openAppSeforimConnection),
      opener: appSeforimOpener(dbPath),
      closeSource: true,
    );
    final catalog = BookCatalog({
      for (var book = 1; book <= categories.length * booksPerCategory; book++)
        book: CatalogBook(TextBook(id: book, title: 'ספר $book'), 'id:$book', [
          '${facetOf(categoryOf(book))}/ספר $book',
        ]),
    });
    catalog.setOrder([
      for (var book = 1; book <= categories.length * booksPerCategory; book++)
        BookOrderEntry(
          filePath: 'id:$book',
          catalogueOrder: book,
          generationOrder: generationOf(book),
        ),
    ]);
    engine = SeforimSearchEngineOperations(library, catalog, 'test');
  });

  tearDownAll(() async {
    await library.close();
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Windows may still hold the index files briefly.
    }
  });

  SearchEngineRequest request(ResultsOrder order, {ResultGrouping? grouping}) =>
      SearchEngineRequest(
        query: 'אמר',
        facets: const ['/'],
        limit: 1000,
        order: order,
        searchMode: SearchMode.advanced,
        grouping: grouping,
      );

  /// השורה הראשונה של הקטגוריה ברשימה המלאה, מכל העמודים.
  Future<int> firstRowInFullList(ResultsOrder order, int category) async {
    final all = await gateway.search(engine, request(order));
    return all.indexWhere(
      (r) =>
          categoryOf(int.parse(r.filePath.substring('id:'.length))) == category,
    );
  }

  for (final order in [ResultsOrder.catalogue, ResultsOrder.generation]) {
    test('השורה הראשונה של כל קטגוריה, בסדר ${order.name}', () async {
      for (var c = 0; c < categories.length; c++) {
        final expected = await firstRowInFullList(order, c);
        expect(expected, greaterThanOrEqualTo(0));
        expect(
          await engine.firstRowOf(request(order), facetOf(c)),
          expected,
          reason: 'קטגוריה ${categories[c]}',
        );
      }
    });
  }

  test('בסדר הדורות הקטגוריה האחרונה בקטלוג מתחילה ראשונה', () async {
    expect(
      await engine.firstRowOf(request(ResultsOrder.generation), facetOf(2)),
      0,
    );
  });

  test('ברלוונטיות ובאיחוד אין שורה מדויקת מהספירה', () async {
    expect(
      await engine.firstRowOf(request(ResultsOrder.relevance), facetOf(1)),
      isNull,
    );
    for (final grouping in ResultGrouping.values) {
      expect(
        await engine.firstRowOf(
          request(ResultsOrder.catalogue, grouping: grouping),
          facetOf(1),
        ),
        isNull,
      );
    }
  });

  test('קטגוריה בלי תוצאות', () async {
    expect(
      await engine.firstRowOf(request(ResultsOrder.catalogue), '/אין כזאת'),
      isNull,
    );
  });
}
