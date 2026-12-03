import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';

/// העדפת הקורא המעומד נפרדת מהעדפת הטורים ומשוחזרת לפי זהות הספר.
class FixedPagePreferences {
  static String _key(Book book) =>
      'reader-fixed-page:${PerBookSettings.bookKey(book)}';

  static bool? get(Book book) => Settings.getValue<bool>(_key(book));

  static Future<void> save(Book book, bool enabled) =>
      Settings.setValue<bool>(_key(book), enabled);
}
