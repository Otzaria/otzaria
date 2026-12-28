import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/hidden/hidden_titles.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/library/models/library.dart';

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
