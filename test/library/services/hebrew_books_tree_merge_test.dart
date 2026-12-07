import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/services/hebrew_books_tree_merge.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

Category _category(
  String title, {
  List<Category>? subs,
  List<Book>? books,
  bool isOfficial = false,
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: subs ?? [],
    books: books ?? [],
    parent: null,
    isOfficial: isOfficial,
  );
  for (final sub in category.subCategories) {
    sub.parent = category;
  }
  return category;
}

PdfBook _hebrewBook(int id, {String topics = ""}) => PdfBook(
  id: id,
  title: 'ספר $id',
  path: '/hb/$id.pdf',
  topics: topics,
  externalLibraryId: 'hb:$id',
);

void main() {
  late Library library;
  late Category halachaSub;
  late TextBook mappedText;

  setUp(() {
    mappedText = TextBook(id: 42, title: 'משנה ברורה');
    halachaSub = _category('אחרונים', books: [mappedText]);
    library = Library(
      categories: [
        _category('הלכה', subs: [halachaSub]),
        _category('שו״ת'),
      ],
    );
    for (final category in library.subCategories) {
      category.parent = library;
    }
  });

  test('places a mapped book beside its Otzaria edition', () {
    final book = _hebrewBook(7);
    final merged = mergeHebrewBooksIntoLibrary(
      library,
      [book],
      {
        7: [42],
      },
    );

    final target = merged.subCategories.first.subCategories.single;
    expect(target.path, halachaSub.path);
    expect(target.books.first, same(mappedText));
    final mergedBook = target.books.last as PdfBook;
    expect(mergedBook.externalLibraryId, book.externalLibraryId);
    expect(mergedBook.categoryPath, target.path);
    expect(mergedBook.path, book.path);
    expect(book.categoryPath, isNull);
    // העץ המשותף אינו משתנה.
    expect(halachaSub.books, [mappedText]);
  });

  test('places an unmapped book by its catalog tags, ignoring quote style', () {
    final book = _hebrewBook(8, topics: 'אורח חיים, שו"ת');
    final merged = mergeHebrewBooksIntoLibrary(library, [book], const {});

    expect(merged.subCategories[1].title, 'שו״ת');
    expect(merged.subCategories[1].books.single.id, book.id);
  });

  test('collects books with no place under a HebrewBooks root folder', () {
    final book = _hebrewBook(9, topics: 'שבת');
    final merged = mergeHebrewBooksIntoLibrary(
      library,
      [book],
      {
        9: [999],
      },
    );

    final root = merged.subCategories.last;
    expect(root.title, kHebrewBooksRootTitle);
    expect(root.parent, same(merged));
    expect(root.books.single.id, book.id);
  });

  test('a mapping to a personal book with the same id is ignored', () {
    final personal = TextBook(
      id: 50,
      title: 'אישי',
      source: BookSource.user,
    );
    library.subCategories.first.books.add(personal);
    final book = _hebrewBook(10);
    final merged = mergeHebrewBooksIntoLibrary(
      library,
      [book],
      {
        10: [50],
      },
    );

    expect(merged.subCategories.last.title, kHebrewBooksRootTitle);
  });

  test('maps to an official PDF when there is no text edition', () {
    final pdf = PdfBook(id: 43, title: 'ספר רשמי', path: '/library/43.pdf');
    halachaSub.books.add(pdf);
    final hebrewBook = _hebrewBook(7);

    final merged = mergeHebrewBooksIntoLibrary(
      library,
      [hebrewBook],
      {
        7: [99999, 43],
      },
    );

    final books = merged.subCategories.first.subCategories.single.books;
    expect(books.take(2), [mappedText, pdf]);
    expect(books.last.externalLibraryId, hebrewBook.externalLibraryId);
  });

  test('tag placement prefers an official category with a shared title', () {
    final official = _category('תנ"ך', isOfficial: true);
    final attached = _category('תנ״ך');
    library.subCategories.addAll([official, attached]);
    final book = _hebrewBook(7, topics: 'בראשית');

    final merged = mergeHebrewBooksIntoLibrary(library, [book], const {});

    expect(merged.subCategories[2].books.single.id, book.id);
    expect(merged.subCategories[3].books, isEmpty);
  });

  test(
    'deduplicates PDF paths and HebrewBooks IDs, keeping distinct titles',
    () {
      final existing = PdfBook(path: '/hb/7.pdf', title: 'ספר שכבר בספרייה');
      library.books.add(existing);
      final a = _hebrewBook(8);
      final b = PdfBook(id: 9, title: a.title, path: '/hb/9.pdf');
      final c = PdfBook(id: 10, title: 'ספר נוסף', path: '/hb/sub/../8.pdf');

      final merged = mergeHebrewBooksIntoLibrary(library, [
        _hebrewBook(7),
        a,
        _hebrewBook(8),
        b,
        c,
      ], const {});

      expect(merged.books, [existing]);
      expect(merged.subCategories.last.books.map((book) => book.id), [
        a.id,
        b.id,
      ]);
    },
  );

  test('a personal folder sharing the fallback title keeps its own path', () {
    final personal = _category(kHebrewBooksRootTitle)..parent = library;
    library.subCategories.add(personal);
    final book = _hebrewBook(7);

    final merged = mergeHebrewBooksIntoLibrary(library, [book], const {});
    final fallback = merged.subCategories.last;

    expect(fallback.title, personal.title);
    expect(fallback.path, isNot(personal.path));
    expect(fallback.parent, same(merged));
    expect(fallback.books.single.id, book.id);
  });

  test('returns the same library when there is nothing to merge', () {
    expect(
      mergeHebrewBooksIntoLibrary(library, const [], const {}),
      same(library),
    );
  });

  test('maps catalog tags to top-level categories by rule order', () {
    expect(hebrewBooksTopCategoryForTags('ברכות, מסכת'), 'תלמוד בבלי');
    expect(hebrewBooksTopCategoryForTags('גאונים, הלכה'), 'הלכה');
    expect(hebrewBooksTopCategoryForTags('שבת'), isNull);
    expect(hebrewBooksTopCategoryForTags(null), isNull);
  });
}
