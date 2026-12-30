import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_titles.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_listing.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';

/// עץ בדיקה: תנ"ך › תורה › {בראשית, שמות}, ומדרש › {תנחומא}.
Library _buildLibrary() {
  final tanach = Category(
    title: 'תנ"ך',
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: [],
    books: [],
    parent: null,
  );
  final tora = Category(
    title: 'תורה',
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: [],
    books: [],
    parent: tanach,
  );
  tanach.subCategories.add(tora);
  tora.books.addAll([
    TextBook(title: 'בראשית', categoryId: 10),
    TextBook(title: 'שמות', categoryId: 10),
  ]);

  final midrash = Category(
    title: 'מדרש',
    description: '',
    shortDescription: '',
    order: 2,
    subCategories: [],
    books: [],
    parent: null,
  );
  midrash.books.add(TextBook(title: 'תנחומא', categoryId: 20));

  final library = Library(categories: [tanach, midrash]);
  tanach.parent = library;
  midrash.parent = library;
  return library;
}

List<String> _titles(Library library) =>
    library.getAllBooks().map((b) => b.title).toList()..sort();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ספר מוסתר נעלם מהעץ המסונן (issue #1448)', () {
    final library = _buildLibrary();
    final hidden = HiddenLibrarySelection(
      bookKeys: {
        PerBookSettings.bookKey(TextBook(title: 'שמות', categoryId: 10)),
      },
    );

    final filtered = filterHiddenFromLibrary(library, hidden);

    expect(_titles(filtered), ['בראשית', 'תנחומא']);
  });

  test('קטגוריה מוסתרת נעלמת על כל תוכנה (issue #1448)', () {
    final library = _buildLibrary();
    final hidden = HiddenLibrarySelection(categoryPaths: {'/תנ"ך'});

    final filtered = filterHiddenFromLibrary(library, hidden);

    expect(_titles(filtered), ['תנחומא']);
    expect(
      filtered.subCategories.map((c) => c.title),
      ['מדרש'],
      reason: 'הקטגוריה עצמה יורדת, לא רק ספריה',
    );
  });

  test('תת-קטגוריה מוסתרת אינה מפילה את ההורה (issue #1448)', () {
    final library = _buildLibrary();
    final hidden = HiddenLibrarySelection(categoryPaths: {'/תנ"ך/תורה'});

    final filtered = filterHiddenFromLibrary(library, hidden);

    expect(_titles(filtered), ['תנחומא']);
    expect(filtered.subCategories.map((c) => c.title), ['תנ"ך', 'מדרש']);
  });

  test('בלי הסתרות העץ חוזר שלם (issue #1448)', () {
    final filtered = filterHiddenFromLibrary(
      _buildLibrary(),
      const HiddenLibrarySelection(),
    );

    expect(_titles(filtered), ['בראשית', 'שמות', 'תנחומא']);
  });

  test('הסינון אינו נוגע בעץ המקורי (issue #1448)', () {
    final library = _buildLibrary();
    final hidden = HiddenLibrarySelection(categoryPaths: {'/תנ"ך'});

    filterHiddenFromLibrary(library, hidden);

    expect(
      _titles(library),
      ['בראשית', 'שמות', 'תנחומא'],
      reason:
          'העץ של DataRepository משותף עם גשר התוספים ועם קוד התחזוקה — '
          'ההסתרה היא של הממשק בלבד',
    );
  });

  test('ההורים בעץ המסונן מצביעים על העותק המסונן (issue #1448)', () {
    final library = _buildLibrary();
    final hidden = HiddenLibrarySelection(
      bookKeys: {
        PerBookSettings.bookKey(TextBook(title: 'שמות', categoryId: 10)),
      },
    );

    final filtered = filterHiddenFromLibrary(library, hidden);
    final tanach = filtered.subCategories.firstWhere((c) => c.title == 'תנ"ך');

    expect(identical(tanach.parent, filtered), isTrue);
    expect(identical(tanach.subCategories.single.parent, tanach), isTrue);
  });

  test('כותרות מפרשים נסרקות בלי לשכפל עץ וקטגוריית אב מסתירה צאצאים', () {
    final library = _buildLibrary();
    final originalCategory = library.subCategories.first;
    final hidden = HiddenLibrarySelection(categoryPaths: {'/תנ"ך'});

    expect(hiddenBookTitlesForSelection(library, hidden), {'בראשית', 'שמות'});
    expect(identical(library.subCategories.first, originalCategory), isTrue);
    expect(hiddenBookTitlesForSelection(library, hidden), {'בראשית', 'שמות'});
  });

  test('שם כפול נשאר גלוי אם לפחות אחד הספרים גלוי', () {
    final library = _buildLibrary();
    library.subCategories.last.books.add(
      TextBook(title: 'בראשית', categoryId: 20),
    );

    expect(
      hiddenBookTitlesForSelection(
        library,
        HiddenLibrarySelection(categoryPaths: {'/תנ"ך'}),
      ),
      {'שמות'},
    );
    expect(
      hiddenBookTitlesForSelection(library, const HiddenLibrarySelection()),
      isEmpty,
    );
  });

  test('מפתח ספר מסתיר כותרת אחת בלבד, בלי קטגוריה', () {
    final library = _buildLibrary();
    final hidden = HiddenLibrarySelection(
      bookKeys: {
        PerBookSettings.bookKey(TextBook(title: 'שמות', categoryId: 10)),
      },
    );

    expect(hiddenBookTitlesForSelection(library, hidden), {'שמות'});
  });

  // העותק המסונן נשלח לאינדוקס ("אפס ועדכן", "עדכן", "בנה אינדקס"); בלי
  // offTreeBooks הגרסאות האישיות של ספרים שלא הוסתרו נופלות מהאינדקס.
  test('העותק המסונן שומר גרסאות מחוץ לעץ, והאינדוקס מסנן רק מוסתרות', () {
    final library = _buildLibrary();
    final visibleVersion = TextBook(title: 'בראשית (אישי)', categoryId: 10);
    final hiddenVersion = TextBook(title: 'שמות (אישי)', categoryId: 10);
    library.offTreeBooks = [visibleVersion, hiddenVersion];
    final hidden = HiddenLibrarySelection(
      bookKeys: {
        PerBookSettings.bookKey(TextBook(title: 'תנחומא', categoryId: 20)),
        PerBookSettings.bookKey(hiddenVersion),
      },
    );

    final filtered = filterHiddenFromLibrary(library, hidden);
    final indexed = IndexingRepository.booksForIndexing(
      filtered.getIndexableBooks(),
      includePdfBooks: true,
      hidden: hidden,
      library: filtered,
    ).map((b) => b.title);

    expect(filtered.offTreeBooks, [visibleVersion, hiddenVersion]);
    expect(indexed, contains('בראשית (אישי)'));
    expect(indexed, isNot(contains('שמות (אישי)')));
  });

  group('ספר שהספרייה הגדירה כלא מוצג (book.unlisted)', () {
    test('יורד מהעץ גם בלי הסתרות של המשתמש, והמקור אינו משתנה', () {
      final library = _buildLibrary();
      library.subCategories.first.subCategories.first.books.add(
        TextBook(title: 'הערות', listing: BookListing.unlisted),
      );
      final filtered = filterHiddenFromLibrary(
        library,
        const HiddenLibrarySelection(),
      );
      expect(_titles(filtered), ['בראשית', 'שמות', 'תנחומא']);
      expect(_titles(library), contains('הערות'));
      // פתיחה מהערה אישית מחפשת בעץ המסונן, כולל הספרים שמחוץ לעץ.
      expect(filtered.offTreeBooks.map((book) => book.title), ['הערות']);
      expect(library.offTreeBooks, isEmpty);
    });

    test('קטגוריה שכל ספריה אינם מוצגים יורדת עם קטגוריית האב שלה', () {
      final library = _buildLibrary();
      final outer = Category(
        title: 'נספחים',
        description: '',
        shortDescription: '',
        order: 3,
        subCategories: [],
        books: [],
        parent: library,
      );
      outer.subCategories.add(
        Category(
          title: 'הערות',
          description: '',
          shortDescription: '',
          order: 1,
          subCategories: [],
          books: [
            TextBook(title: 'א', listing: BookListing.unlisted),
            TextBook(title: 'ב', listing: BookListing.unlistedUnsearchable),
          ],
          parent: outer,
        ),
      );
      library.subCategories.add(outer);
      final filtered = filterHiddenFromLibrary(
        library,
        const HiddenLibrarySelection(),
      );
      expect(filtered.subCategories.map((c) => c.title), ['תנ"ך', 'מדרש']);
      expect(filtered.offTreeBooks.map((book) => book.title), ['א', 'ב']);
    });

    test('בלי הסתרות ובלי ספרים כאלה חוזרת אותה ספרייה', () {
      final library = _buildLibrary();
      expect(
        filterHiddenFromLibrary(library, const HiddenLibrarySelection()),
        same(library),
      );
    });

    test('מדף עם ספר כזה ועם ספר שהמשתמש הסתיר נשאר, כמו בלי הסימון', () {
      final library = _buildLibrary();
      final midrash = library.subCategories.last;
      midrash.books.add(
        TextBook(title: 'הערות', listing: BookListing.unlisted),
      );
      Library hide(Set<String> books, [Set<String> categories = const {}]) =>
          filterHiddenFromLibrary(
            library,
            HiddenLibrarySelection(
              bookKeys: {
                for (final book in midrash.books)
                  if (books.contains(book.title)) PerBookSettings.bookKey(book),
              },
              categoryPaths: categories,
            ),
          );
      expect(hide({'תנחומא'}).subCategories.last.title, 'מדרש');
      expect(hide({'תנחומא'}).offTreeBooks.map((b) => b.title), ['הערות']);
      // ספר ששתי הסיבות חלות עליו אינו משאיר מדף ריק.
      midrash.books.removeWhere((book) => book.title == 'תנחומא');
      expect(hide({'הערות'}).subCategories.map((c) => c.title), ['תנ"ך']);
      expect(hide({}, {'/מדרש'}).subCategories.map((c) => c.title), ['תנ"ך']);
    });

    test('אינו נחשב מוסתר בידי המשתמש, ולכן נשאר במפרשים', () {
      final library = _buildLibrary();
      library.subCategories.last.books.add(
        TextBook(title: 'הערות', listing: BookListing.unlistedUnsearchable),
      );
      final selection = HiddenLibrarySelection(
        bookKeys: {
          PerBookSettings.bookKey(TextBook(title: 'שמות', categoryId: 10)),
        },
      );
      expect(hiddenBookTitlesForSelection(library, selection), {'שמות'});
    });
  });
}
