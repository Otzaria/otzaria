import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_listing.dart';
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

  group('book.unlisted', () {
    BookCatalog unlisted() => BookCatalog({
      for (final (id, listing) in const [
        (1, BookListing.listed),
        (2, BookListing.unlisted),
        (3, BookListing.unlistedUnsearchable),
      ])
        id: CatalogBook(
          TextBook(id: id, title: 'book $id', listing: listing),
          'id:$id',
          ['/shelf/id:$id', '/era/x'],
        ),
    });
    List<int>? books(BookCatalog catalog, List<String> facets) =>
        catalog.booksFor(facets)?.where((id) => id < noteIdBase).toList();

    test('level 2 leaves the search, level 1 stays', () {
      for (final facets in [
        const <String>[],
        const ['/'],
        const ['/shelf'],
        const ['/era/x'],
      ]) {
        expect(books(unlisted(), facets), [1, 2], reason: '$facets');
      }
    });

    test('level 2 stays out of a scope that names it, as a saved one may', () {
      final catalog = unlisted();
      expect(books(catalog, const ['/shelf/id:3']), isEmpty);
      expect(books(catalog, const ['/shelf/id:1', '/shelf/id:3']), [1]);
      expect(books(catalog, const ['/shelf/id:2']), [2]);
    });

    test('a search inside the open book reads it, unless it is stale', () {
      final catalog = unlisted();
      List<int> inside(List<String> facets) => catalog
          .booksFor(facets, hidden: null)!
          .where((id) => id < noteIdBase)
          .toList();
      expect(inside(const ['/shelf/id:3']), [3]);
      expect(catalog.booksFor(const ['/'], hidden: null), isNull);
      catalog.staleBooks = {3};
      expect(inside(const ['/shelf/id:3']), isEmpty);
      expect(
        catalog.booksFor(const ['/'], hidden: null),
        isNot(contains(3)),
      );
    });
  });
}
