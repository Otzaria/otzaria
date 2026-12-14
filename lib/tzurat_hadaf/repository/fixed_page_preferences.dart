import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';

/// העדפת הקורא המעומד נפרדת מהעדפת הטורים ומשוחזרת לפי זהות הספר.
class FixedPagePreferences {
  static String _key(Book book) =>
      'reader-fixed-page:${PerBookSettings.bookKey(book)}';

  /// ספר שנפתח בלי קטגוריה (מקישור, מחיפוש) נמצא לפי שמו; נשמר יחד עם המפתח המלא.
  static String _titleKey(Book book) => _key(book).replaceFirst(
    '__${book.categoryId?.toString() ?? 'x'}__',
    '__*__',
  );

  static bool? get(Book book) => Settings.getValue<bool>(
    book is TextBook && book.categoryId == null ? _titleKey(book) : _key(book),
  );

  static Future<void> save(Book book, bool enabled) async {
    await Settings.setValue<bool>(_key(book), enabled);
    if (book is TextBook) {
      await Settings.setValue<bool>(_titleKey(book), enabled);
    }
  }
}
