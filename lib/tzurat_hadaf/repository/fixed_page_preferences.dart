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

  static String? _idKey(Book book) => book is TextBook && book.id != null
      ? '${_titleKey(book)}:id:${book.id}'
      : null;

  static bool? get(Book book) {
    final key = _key(book);
    final idKey = _idKey(book);
    if (idKey != null) {
      final byId = Settings.getValue<bool>(idKey);
      if (byId != null) return byId;
      final owner = Settings.getValue<int>('$key:id');
      if (owner != null && owner != book.id) return null;
    }
    final exact = Settings.getValue<bool>(key);
    if (exact != null || idKey != null) return exact;
    if (book.categoryId == null) {
      return Settings.getValue<bool>(_titleKey(book));
    }
    // רק בחירה שנשמרה ללא קטגוריה יכולה לשמש גיבוי לספר מזוהה בקטגוריה.
    final uncategorized = _titleKey(book).replaceFirst('__*__', '__x__');
    if (Settings.getValue<int>('$uncategorized:id') != null) return null;
    return Settings.getValue<bool>(uncategorized);
  }

  static Future<void> save(Book book, bool enabled) async {
    final key = _key(book);
    final idKey = _idKey(book);
    if (idKey != null) await Settings.setValue<bool>(idKey, enabled);
    await Settings.setValue<int?>('$key:id', book.id);
    await Settings.setValue<bool>(key, enabled);
    await Settings.setValue<bool>(_titleKey(book), enabled);
  }
}
