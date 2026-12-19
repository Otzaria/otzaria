import 'dart:async';
import 'dart:convert';

import 'package:otzaria/book_common/utils/category_settings_utils.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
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

  static String _bookKey(Book book, String field) {
    final identity = switch (book) {
      TextBook(:final id?, :final versionTitle) => [
        book.source.wireKey,
        id,
        book.title,
        versionTitle,
      ],
      TextBook(:final filePath?) when filePath.isNotEmpty => [
        book.source.wireKey,
        filePath,
      ],
      _ => [PerBookSettings.bookKey(book)],
    };
    return categorySettingsStorageKey(
      '$prefix$field:',
      'book:${jsonEncode(identity)}',
    );
  }

  static String? _read(Book book, String field) {
    if (!Settings.isInitialized) return null;
    final scopedKey = _key(book, field);
    return (scopedKey == null ? null : Settings.getValue<String>(scopedKey)) ??
        Settings.getValue<String>(_bookKey(book, field));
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

  /// חלופת הטורים כשצורת הדף אינה זמינה.
  static bool? fallbackColumnsOf(Book book) =>
      kindOf(book) == ReaderViewKind.fixedPage
      ? Settings.getValue<bool>(_bookKey(book, 'fallback-columns')) ??
            PageShapeSettingsManager.getViewModePreference(book.title)
      : columnsOf(book);

  /// מיקום שנשמר לקבוצת הספר או לספר בלי קבוצה.
  static bool? positionOf(Book book) => switch (_read(book, 'position')) {
    'beside' => true,
    'below' => false,
    _ => null,
  };

  static bool splitViewOf(Book book) =>
      positionOf(book) ??
      Settings.getValue<bool>(SettingsRepository.keySplitedView) ??
      true;

  /// שומר את סוג התצוגה לקבוצה, וגם לספר עצמו כדי שפתיחה בלי קטגוריה
  /// (מקישור, לפי שם) תמצא את אותה בחירה.
  static void rememberKind(Book book, ReaderViewKind kind) {
    if (!Settings.isInitialized) return;
    final key = _key(book, 'kind');
    unawaited(Settings.setValue<String>(_bookKey(book, 'kind'), kind.name));
    if (kind != ReaderViewKind.fixedPage) {
      unawaited(
        Settings.setValue<bool>(
          _bookKey(book, 'fallback-columns'),
          kind == ReaderViewKind.columns,
        ),
      );
    }
    if (key == null) return;
    unawaited(Settings.setValue<String>(key, kind.name));
    if (TalmudDafAvailability.isCandidate(book)) {
      unawaited(
        FixedPagePreferences.save(book, kind == ReaderViewKind.fixedPage),
      );
    }
    if (kind != ReaderViewKind.fixedPage) {
      unawaited(
        PageShapeSettingsManager.saveViewModePreference(
          book.title,
          kind == ReaderViewKind.columns,
        ),
      );
    }
  }

  /// שומר את מיקום המפרשים לקבוצה, ולספר בלי קבוצה — לספר עצמו.
  static void rememberPosition(Book book, {required bool beside}) {
    if (!Settings.isInitialized) return;
    unawaited(
      Settings.setValue<String>(
        _key(book, 'position') ?? _bookKey(book, 'position'),
        beside ? 'beside' : 'below',
      ),
    );
  }
}
