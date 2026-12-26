import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

import '../../support/search_engine_test_init.dart';
import '../../support/small_seforim_library.dart';

/// המנוע ממספר ספרים אישיים לפי סדר הכתיבה; התוצאות לפי סדר הקטלוג.
void main() {
  late bool engine;
  late SmallSeforimLibrary library;
  setUpAll(() async => engine = await tryInitSearchEngine());
  setUp(() async {
    if (!engine) return;
    // ספרי הספרייה במקומות 10, 20, 30 על המדף
    library = await SmallSeforimLibrary.create(books: 0);
    library.edit((db) {
      for (final id in [1, 2, 3]) {
        SmallSeforimLibrary.writeBook(db, id, ['מילה $id'], order: id * 10);
      }
    });
  });
  tearDown(() async {
    if (engine) await library.dispose();
  });

  Future<void> write(Iterable<Book> books) async {
    final writer = await SeforimBackend.instance.indexWriter();
    for (final book in books) {
      await writer.addTextBookBytes(
        title: book.title,
        topics: 'מדף',
        filePath: BookIdentity.indexedFilePath(book),
        text: utf8.encode('מילה ${book.title}'),
        textStorage: TextStorage.inIndex,
      );
    }
    await writer.commit();
  }

  /// הספרים האישיים שעל המדף, לפי הסדר שבו הספרייה מונה אותם.
  Future<List<Book>> shelve(List<Book Function(Category shelf)> books) async {
    final made = <Book>[];
    for (final book in books) {
      library.personal.add((shelf) {
        made.add(book(shelf));
        return made.last;
      });
    }
    await library.loadLibrary();
    await library.buildIndex();
    return made;
  }

  Book Function(Category) file(
    String name,
    int order, [
    BookSource source = BookSource.official,
  ]) =>
      (shelf) => TextBook(
        title: name,
        filePath: '/personal/$name.txt',
        source: source,
        category: shelf,
        order: order,
      );
  Book Function(Category) user(int id) =>
      (shelf) => TextBook(
        id: id,
        title: 'אישי$id',
        source: BookSource.user,
        category: shelf,
      );

  Future<List<String>> titles(
    ResultsOrder order, {
    List<String> facets = const ['/'],
    SearchMode mode = SearchMode.exact,
    String query = 'מילה',
  }) async => [
    for (final r in await library.search(
      query,
      order: order,
      facets: facets,
      mode: mode,
    ))
      r.title,
  ];

  test('personal books keep their catalogue place in every order', () async {
    if (!engine) return markTestSkipped(searchEngineSkipReason);
    final books = await shelve([
      user(9),
      user(4),
      file('ראשון', 5),
      file('באמצע', 25, BookSource.user),
      file('אחרון', 40),
      user(6),
      (shelf) => PdfBook(
        title: 'סרוק',
        path: '/personal/scan.pdf',
        category: shelf,
        order: 15,
      ),
      (shelf) => TextBook(
        id: 2,
        title: 'מצורף',
        source: BookSource.attached('lib'),
        category: shelf,
        order: 1,
      ),
    ]);
    await write(books);
    // ספר ששונה מקבל במנוע מספר חדש, אחרי כל האחרים
    await write([books[2]]);

    const expected = [
      'ראשון',
      'ספר1',
      'סרוק',
      'ספר2',
      'באמצע',
      'ספר3',
      'אחרון',
      'מצורף',
      'אישי4',
      'אישי6',
      'אישי9',
    ];
    expect(await titles(ResultsOrder.catalogue), expected);
    expect(
      await titles(ResultsOrder.catalogue, mode: SearchMode.fuzzy),
      expected,
    );
    expect(
      await titles(ResultsOrder.catalogue, query: '/מיל.?ה/'),
      expected,
    );
    // במיון לפי דורות ספר ממקור אישי בא אחרי הספרייה, וסדר הקטלוג מכריע בדור
    expect(await titles(ResultsOrder.generation), [
      'ראשון',
      'ספר1',
      'סרוק',
      'ספר2',
      'ספר3',
      'אחרון',
      'באמצע',
      'אישי4',
      'אישי6',
      'אישי9',
      'מצורף',
    ]);
  });
}
