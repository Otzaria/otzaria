import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/services/hebrew_books_tree_merge.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

Category _category(String title, {List<Category>? subs, List<Book>? books}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: subs ?? [],
    books: books ?? [],
    parent: null,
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
    final merged = mergeHebrewBooksIntoLibrary(library, [book], {7: 42});

    final target = merged.subCategories.first.subCategories.single;
    expect(target.path, halachaSub.path);
    expect(target.books, [mappedText, book]);
    // העץ המשותף אינו משתנה.
    expect(halachaSub.books, [mappedText]);
  });

  test('places an unmapped book by its catalog tags, ignoring quote style', () {
    final book = _hebrewBook(8, topics: 'אורח חיים, שו"ת');
    final merged = mergeHebrewBooksIntoLibrary(library, [book], const {});

    expect(merged.subCategories[1].title, 'שו״ת');
    expect(merged.subCategories[1].books, [book]);
  });

  test('collects books with no place under a HebrewBooks root folder', () {
    final book = _hebrewBook(9, topics: 'שבת');
    final merged = mergeHebrewBooksIntoLibrary(library, [book], {9: 999});

    final root = merged.subCategories.last;
    expect(root.title, kHebrewBooksRootTitle);
    expect(root.parent, same(merged));
    expect(root.books, [book]);
  });

  test('a mapping to a personal book with the same id is ignored', () {
    final personal = TextBook(
      id: 50,
      title: 'אישי',
      source: BookSource.user,
    );
    library.subCategories.first.books.add(personal);
    final book = _hebrewBook(10);
    final merged = mergeHebrewBooksIntoLibrary(library, [book], {10: 50});

    expect(merged.subCategories.last.title, kHebrewBooksRootTitle);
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
