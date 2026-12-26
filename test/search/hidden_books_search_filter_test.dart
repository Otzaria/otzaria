import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria_search/seforim_db.dart' show noteIdBase;

/// Hidden books are left out of the library index search (Otzaria drops them
/// from its index; the seforim library index stays whole, so the search's
/// book filter skips them and their notes books).
void main() {
  Category category(String title, List<Category> sub) {
    final c = Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 1,
      subCategories: sub,
      books: [],
      parent: null,
    );
    for (final s in sub) {
      s.parent = c;
    }
    return c;
  }

  final shown = category('shown', []);
  final secret = category('secret', []);
  final library = Library(categories: [shown, secret]);
  for (final c in [shown, secret]) {
    c.parent = library;
  }
  TextBook bookIn(Category c, int id) {
    final b = TextBook(id: id, title: 'book $id', category: c);
    c.books.add(b);
    return b;
  }

  final a = bookIn(shown, 1), b = bookIn(shown, 2), c = bookIn(secret, 3);
  final catalog = BookCatalog(
    {
      for (final x in [a, b, c])
        x.id!: CatalogBook(x, 'id:${x.id}', ['/${x.category!.title}']),
    },
    null,
    library,
  );

  test('no hidden books: no filter (every book)', () {
    expect(catalog.booksFor(const []), isNull);
  });

  test('a hidden book and its notes leave the unfiltered search', () {
    final hidden = HiddenLibrarySelection(
      bookKeys: {PerBookSettings.bookKey(b)},
    );
    expect(catalog.booksFor(const [], hidden: hidden)!.toSet(), {
      1,
      noteIdBase + 1,
      3,
      noteIdBase + 3,
    });
  });

  test('a hidden category hides its books, also under a facet filter', () {
    final hidden = HiddenLibrarySelection(categoryPaths: {secret.path});
    expect(catalog.booksFor(const [], hidden: hidden)!.toSet(), {
      1,
      noteIdBase + 1,
      2,
      noteIdBase + 2,
    });
    expect(catalog.booksFor(const ['/secret'], hidden: hidden), isEmpty);
  });
}
