import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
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
