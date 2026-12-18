import 'dart:async';

import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';

/// סוג התצוגה של ספר טקסט. מיקום המפרשים בטקסט נשמר בנפרד.
enum ReaderViewKind { text, columns, fixedPage }

/// התצוגה נשמרת לקבוצת הספר: קבוצת המהדורות של צורת הדף, ובלעדיה תיקיית
/// הספר. קדימות: קבוצה > בחירה שנשמרה לספר > ברירת המחדל הכללית.
abstract final class ViewModePreferences {
  static const prefix = 'reader-view-mode:';

  /// הקבוצה של [book]; null לספר בלי קבוצה ובלי תיקייה ידועה.
  static String? scopeOf(Book book) {
    if (book is! TextBook) return null;
    final group = TalmudDafAvailability.groupIdOf(book);
    if (group != null) return 'group:$group';
    final folder = parseBookCategories(bookCategoriesSource(book)).lastOrNull;
    return folder == null ? null : 'folder:$folder';
  }

  static String? _key(Book book, String field) => switch (scopeOf(book)) {
    final scope? => categorySettingsStorageKey('$prefix$field:', scope),
    null => null,
  };

  /// ספר בלי קבוצה שומר את מיקום המפרשים לעצמו, לא בהגדרה הכללית.
  static String _positionKey(Book book) =>
      _key(book, 'position') ??
      categorySettingsStorageKey('${prefix}position:', 'book:${book.title}');

  static String? _read(Book book, String field) {
    if (!Settings.isInitialized) return null;
    final key = field == 'position' ? _positionKey(book) : _key(book, field);
    return key == null ? null : Settings.getValue<String>(key);
  }

  /// סוג התצוגה שנבחר לקבוצה של [book], או null.
  static ReaderViewKind? kindOf(Book book) {
    final name = _read(book, 'kind');
    return ReaderViewKind.values.where((k) => k.name == name).firstOrNull;
  }

  /// האם לפתוח בצורת הדף; null — אין בחירה, וצורת הדף נבחרת כשהיא זמינה.
  static bool? fixedPageOf(Book book) => switch (kindOf(book)) {
    final kind? => kind == ReaderViewKind.fixedPage,
    null => FixedPagePreferences.get(book),
  };

  /// האם לפתוח בתצוגת טורים; null — אין בחירה.
  static bool? columnsOf(Book book) => switch (kindOf(book)) {
    final kind? => kind == ReaderViewKind.columns,
    null => PageShapeSettingsManager.getViewModePreference(book.title),
  };

  /// מפרשים בצד (true) או מתחת, לפי הקבוצה ובלעדיה ההגדרה הכללית.
  static bool splitViewOf(Book book) => switch (_read(book, 'position')) {
    'beside' => true,
    'below' => false,
    _ => Settings.getValue<bool>(SettingsRepository.keySplitedView) ?? true,
  };

  /// שומר את סוג התצוגה לקבוצה, וגם לספר עצמו כדי שפתיחה בלי קטגוריה
  /// (מקישור, לפי שם) תמצא את אותה בחירה.
  static void rememberKind(Book book, ReaderViewKind kind) {
    if (!Settings.isInitialized) return;
    final key = _key(book, 'kind');
    if (key != null) unawaited(Settings.setValue<String>(key, kind.name));
    if (TalmudDafAvailability.isCandidate(book)) {
      unawaited(
        FixedPagePreferences.save(book, kind == ReaderViewKind.fixedPage),
      );
    }
    unawaited(
      PageShapeSettingsManager.saveViewModePreference(
        book.title,
        kind == ReaderViewKind.columns,
      ),
    );
  }

  /// שומר את מיקום המפרשים לקבוצה, ולספר בלי קבוצה — לספר עצמו.
  static void rememberPosition(Book book, {required bool beside}) {
    if (!Settings.isInitialized) return;
    unawaited(
      Settings.setValue<String>(
        _positionKey(book),
        beside ? 'beside' : 'below',
      ),
    );
  }
}
