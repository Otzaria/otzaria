import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_match_filter.dart';
import 'package:otzaria/library/models/library_search_scope.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../helpers/memory_settings_cache.dart';

Category _category(String title, Category parent, {String? pathSegment}) {
  final category = Category(
    title: title,
    pathSegment: pathSegment,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: parent,
  );
  parent.subCategories.add(category);
  return category;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Library library;
  late Category category;
  late Category descendant;
  late Category otherCategory;
  late List<Book> books;
  late LibraryBloc bloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    library = Library(categories: []);
    category = _category('פירושים', _category('תנ״ך', library));
    descendant = _category('הרחבות', category);
    otherCategory = _category('פירושים', _category('מדרש', library));
    books = [
      TextBook(title: 'בראשית חיצוני', category: otherCategory, author: 'אחר'),
      TextBook(
        title: 'בראשית ראשון',
        category: category,
        author: 'רש"י',
        topics: 'הלכה',
      ),
      TextBook(
        title: 'בראשית נוסף',
        category: descendant,
        authorNames: ['רש"י', 'נוסף'],
        topics: 'אגדה',
      ),
      TextBook(
        title: 'בראשית שני',
        category: otherCategory,
        author: 'רש"י',
        topics: 'הלכה',
      ),
    ];
    for (final book in books) {
      book.category!.books.add(book);
    }
    final repository = DataRepository()
      ..library = Future.value(library)
      ..localHebrewBooks = Future.value(const []);
    bloc = LibraryBloc(repository: repository)
      ..emit(
        LibraryState(
          library: library,
          currentCategory: library,
          searchQuery: 'בראשית',
          searchResults: books,
          searchCategoryResults: [category, descendant, otherCategory],
          previewBook: books.first,
        ),
      );
  });

  tearDown(() => bloc.close());

  Future<LibraryState> send(LibraryEvent event) {
    final changed = bloc.stream.first.timeout(const Duration(seconds: 5));
    bloc.add(event);
    return changed;
  }

  List<Book> visible(LibraryState state) =>
      state.searchResults!.where(state.matchesSearchBook).toList();

  test(
    'author filtering uses structured names and keeps a comma inside one name',
    () {
      final scope = const LibrarySearchScope().withAuthor('  לוי, משה  ');
      expect(
        scope.matchesBook(TextBook(title: 'A', author: 'לוי, משה')),
        isTrue,
      );
      expect(
        scope.matchesBook(
          TextBook(title: 'B', authorNames: ['אחר', ' לוי, משה ']),
        ),
        isTrue,
      );
      expect(scope.matchesBook(TextBook(title: 'C', author: 'לוי')), isFalse);
      expect(scope.matchesBook(TextBook(title: 'D')), isFalse);
      expect(scope.withAuthor(' ').isActive, isFalse);
    },
  );

  test('category filtering includes descendants without matching sibling prefixes or names', () {
    final similar = _category('פירושים נוספים', category.parent!);
    final attached = _category(
      'תנ״ך',
      library,
      pathSegment: Category.attachedRootPathSegment('תנ״ך'),
    );
    final attachedCategory = _category('פירושים', attached);
    final scope = const LibrarySearchScope().withCategory(category);
    expect(scope.matchesBook(books[1]), isTrue);
    expect(scope.matchesBook(books[2]), isTrue);
    expect(scope.matchesBook(books[3]), isFalse);
    expect(
      scope.matchesBook(TextBook(title: 'Similar', category: similar)),
      isFalse,
    );
    expect(
      scope.matchesBook(
        TextBook(title: 'Attached', category: attachedCategory),
      ),
      isFalse,
    );
    expect(scope.matchesBook(TextBook(title: 'Unknown')), isFalse);
    expect(scope.matchesCategory(descendant), isTrue);
    expect(scope.matchesCategory(otherCategory), isFalse);
  });

  test('category scope survives replacement of the catalog objects', () {
    final scope = const LibrarySearchScope().withCategory(category);
    final replacement = Library(categories: []);
    final replacementCategory = _category(
      'פירושים',
      _category('תנ״ך', replacement),
    );
    expect(
      scope.matchesBook(
        TextBook(title: 'Reloaded', category: replacementCategory),
      ),
      isTrue,
    );
    expect(scope.category!.label, '/תנ״ך/פירושים');
  });

  test('scope intersects with topics and match-kind filters', () {
    final state = bloc.state.copyWith(
      searchResults: books,
      searchScope: const LibrarySearchScope()
          .withAuthor('רש"י')
          .withCategory(category),
      selectedTopics: ['הלכה'],
      selectedMatchFilters: {LibraryMatchFilter.title},
      searchMatchKinds: {
        books[1]: BookMatchKind.title.bit,
        books[2]: BookMatchKind.title.bit,
        books[3]: BookMatchKind.author.bit,
      },
    );
    expect(visible(state), [books[1]]);
  });

  test(
    'scope chips clear independently without replacing results or the query',
    () async {
      final author = await send(const SelectSearchAuthor('רש"י'));
      expect(visible(author), books.sublist(1));
      expect(author.previewBook, same(books[1]));
      final combined = await send(SelectSearchCategory(category));
      expect(visible(combined), [books[1], books[2]]);
      expect(combined.searchScope.matchesCategory(category), isFalse);
      expect(combined.searchResults, same(books));
      expect(combined.searchQuery, 'בראשית');
      final categoryOnly = await send(const SelectSearchAuthor(null));
      expect(visible(categoryOnly), [books[1], books[2]]);
      expect(categoryOnly.searchScope.matchesCategory(category), isTrue);
      final cleared = await send(const SelectSearchCategory(null));
      expect(visible(cleared), books);
      expect(cleared.searchResults, same(books));
      expect(cleared.searchQuery, 'בראשית');
    },
  );

  test('a matching selected preview stays while an empty scope clears stale previews', () async {
    await send(SelectBookForPreview(books[3]));
    final matching = await send(const SelectSearchAuthor('רש"י'));
    expect(matching.previewBook, same(books[3]));
    final empty = await send(const SelectSearchAuthor('אינו קיים'));
    expect(empty.previewBook, isNull);
    expect(visible(empty), isEmpty);
    await send(SelectCategoryForPreview(otherCategory));
    final noFolder = await send(SelectSearchCategory(category));
    expect(noFolder.previewCategory, isNull);
  });

  test(
    'query edits preserve scope and clearing the query removes it',
    () async {
      await send(const SelectSearchAuthor('רש"י'));
      final edited = await send(const UpdateSearchQuery('בראשית פרק'));
      expect(edited.searchScope.author, 'רש"י');
      final cleared = await send(const UpdateSearchQuery(''));
      expect(cleared.searchScope.isActive, isFalse);
    },
  );

  test('category navigation leaves search scope behind', () async {
    await send(const SelectSearchAuthor('רש"י'));
    final navigated = await send(NavigateToCategory(otherCategory));
    expect(navigated.searchScope.isActive, isFalse);
    expect(navigated.currentCategory, same(otherCategory));
  });

  test('show all author books keeps its existing separate behavior', () async {
    await send(SelectSearchCategory(category));
    final all = await send(const ShowAuthorBooks('רש"י'));
    expect(all.searchScope.isActive, isFalse);
    expect(all.searchQuery, '');
    expect(all.authorFilter, 'רש"י');
    expect(all.searchResults, books.sublist(1));
  });

  test('a repeated search keeps scope and applies it to the new complete result list', () async {
    await send(SelectSearchCategory(category));
    final searched = bloc.stream.firstWhere(
      (state) => !state.isSearching && state.searchMatchKinds != null,
    );
    bloc.add(const SearchBooks(keepPreview: true));
    final state = await searched.timeout(const Duration(seconds: 10));
    expect(state.searchResults, unorderedEquals(books));
    expect(visible(state), unorderedEquals([books[1], books[2]]));
    expect(state.previewBook, same(books[1]));
    expect(state.searchQuery, 'בראשית');
  });
}
