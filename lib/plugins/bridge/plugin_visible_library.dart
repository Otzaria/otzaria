import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/hidden/hidden_titles.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/services/hebrew_books_tree_merge.dart';
import 'package:otzaria/models/books.dart';

Library? _source;
HiddenLibrarySelection? _selection;
Library? _visible;

/// העץ שתוסף רואה: אותו סינון שחל על מסך הספרייה. אותו מופע חוזר עד
/// שהספרייה או ההסתרות משתנות, כדי שהסמנים של `library.getBooksPage` יישארו
/// תקפים בין מנה למנה.
Library visibleLibraryForPlugins(Library library) {
  final selection = const HiddenLibraryStore().load();
  if (!identical(library, _source) || selection != _selection) {
    _visible = filterHiddenFromLibrary(library, selection);
    _source = library;
    _selection = selection;
  }
  return _visible!;
}

({
  Library library,
  LocalHebrewBooksForTree hebrew,
  HiddenLibrarySelection selection,
  Set<String> ids,
})?
_hiddenHebrewBooks;

Future<List<Book>> findVisibleBooksForPlugins(
  Library library,
  String query,
) async {
  final data = DataRepository.instance;
  final visible = visibleLibraryForPlugins(library);
  if (query.trim().isEmpty) return visible.getAllBooks();

  final selection = const HiddenLibraryStore().load();
  if (selection.isEmpty) return data.findBooks(query, visible);

  var pending = data.localHebrewBooksForTree;
  var hebrew = await pending;
  while (!identical(pending, data.localHebrewBooksForTree)) {
    pending = data.localHebrewBooksForTree;
    hebrew = await pending;
  }
  final cached = _hiddenHebrewBooks;
  Set<String> ids;
  if (cached != null &&
      identical(cached.library, library) &&
      identical(cached.hebrew.books, hebrew.books) &&
      cached.selection == selection) {
    ids = cached.ids;
  } else {
    final merged = mergeHebrewBooksIntoLibrary(
      library,
      hebrew.books,
      hebrew.mapping,
    );
    final hiddenByCategory = selection.booksHiddenByCategory(merged);
    ids = {
      for (final book in merged.getAllBooks())
        if (book.externalLibraryId case final id?
            when id.startsWith('hb:') &&
                (hiddenByCategory.contains(book) ||
                    selection.isBookHidden(book)))
          id,
    };
    _hiddenHebrewBooks = (
      library: library,
      hebrew: hebrew,
      selection: selection,
      ids: ids,
    );
  }

  return (await data.findBooksAndCategories(
    query,
    visible,
    hiddenHebrewBookIds: ids,
  )).books;
}

Library? _linkSource;
HiddenLibrarySelection? _linkSelection;
PluginLinkVisibility? _linkVisibility;

PluginLinkVisibility pluginLinkVisibility(Library library) {
  final selection = const HiddenLibraryStore().load();
  if (selection.isEmpty) return const PluginLinkVisibility({}, {});
  if (!identical(library, _linkSource) || selection != _linkSelection) {
    final categoryHidden = selection.booksHiddenByCategory(library);
    final categoryMemo = Expando<bool>();
    final ids = <BookSource, Set<int>>{};
    for (final book in library.getIndexableBooks()) {
      if (book.id case final int id
          when selection.excludesFromIndex(
            book,
            categoryHiddenBooks: categoryHidden,
            categoryMemo: categoryMemo,
          )) {
        ids.putIfAbsent(book.source, () => {}).add(id);
      }
    }
    _linkVisibility = PluginLinkVisibility(
      ids,
      hiddenBookTitlesForSelection(library, selection),
    );
    _linkSource = library;
    _linkSelection = selection;
  }
  return _linkVisibility!;
}

class PluginLinkVisibility {
  const PluginLinkVisibility(this._ids, this._titles);

  final Map<BookSource, Set<int>> _ids;
  final Set<String> _titles;

  bool get isEmpty => _ids.isEmpty && _titles.isEmpty;

  Map<BookSource, Set<int>> get hiddenIdsBySource => _ids;

  Set<int> hiddenIds(BookSource source) => _ids[source] ?? const {};

  // יעד ותיק שאין לו מזהה מוסתר רק כשכל העותקים בכותרת מוסתרים.
  bool hidesTargets(String title, Iterable<LinkTargetIdentity> targets) =>
      targets.isEmpty
      ? _titles.contains(title)
      : targets.every(
          (target) => hiddenIds(target.source).contains(target.bookId),
        );

  bool hidesTarget(String title, BookSource source, int? id) =>
      id == null ? _titles.contains(title) : hiddenIds(source).contains(id);
}
