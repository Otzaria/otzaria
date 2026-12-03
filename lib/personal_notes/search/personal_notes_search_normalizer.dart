import 'package:flutter/foundation.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_engine_library.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

/// אותם ניקוי ניקוד/טעמים ונרמול שאילתה המשמשים בחיפוש הכללי.
/// המקור נשאר ב-content_plain; השדה הנגזר אינו חלק מייצוא או מגיבוי.
String normalizePersonalNotesSearchText(String text) =>
    SearchQueryBuilder.sanitizeQuery(
      text_utils.removeVolwels(text_utils.removeSearchInvisibles(text)),
    ).toLowerCase();

abstract final class PersonalNotesSearchNormalizer {
  static String? _loadedTestLibraryPath;

  static String? get workerLibraryPath => _loadedTestLibraryPath;

  /// בדיקות טוענות עותק מבודד של הספרייה; מעבירים את אותו נתיב ל-isolate.
  @visibleForTesting
  static set debugLibraryPath(String? path) => _loadedTestLibraryPath = path;

  static Future<void> ensureLoaded() async {
    if (_loadedTestLibraryPath == null) {
      await SearchEngineLibrary.ensureLoaded();
    }
  }

  /// רק למיגרציה ברקע. אין כאן פתיחת אינדקס ספרים או טעינת מודל.
  static Future<bool> initializeInWorker(String? libraryPath) async {
    await RustLib.init(
      externalLibrary: libraryPath == null
          ? null
          : ExternalLibrary.open(libraryPath),
    );
    return true;
  }

  static void disposeInWorker() => RustLib.dispose();
}
