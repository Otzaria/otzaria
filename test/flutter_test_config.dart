import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/windowing/multiview/multiview_flag.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search_normalizer.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixel_text.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/search_repository.dart';

import 'support/profiler_signal.dart';
import 'support/recording_search_engine.dart';
import 'support/search_engine_test_init.dart';

/// אתחול גלובלי לכל חבילת הטסטים: פונקציות נרמול/טוקניזציה של החיפוש
/// (`sanitizeQuery`, `splitQueryWords`, `normalizeTextForIndexing` ...) מאצילות
/// למנוע ה-Rust דרך FFI, ולכן כל טסט (כולל widget tests שמפעילים אותן בעקיפין)
/// דורש שהספרייה הנייטיבית תיטען. כאן טוענים אותה פעם אחת. כשאין build זמין
/// (CI ללא Rust) הטעינה נכשלת בשקט וטסטים שתלויים במנוע ידווחו על כך.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // ב-CI הספרייה הנייטיבית חייבת להיטען: בלעדיה טסטי המנוע מדלגים על עצמם
  // והריצה ירוקה בלי לבדוק דבר.
  if (!await tryInitSearchEngine() &&
      Platform.environment['OTZARIA_REQUIRE_SEARCH_ENGINE'] == '1') {
    throw StateError(searchEngineSkipReason);
  }
  PersonalNotesSearchNormalizer.debugLibraryPath =
      searchEngineLoadedLibraryPath;
  ignoreProfilerSignalOnLinux();
  // The production index provider opens (and on first use builds) the seforim
  // library index; tests that need the index state install their own.
  TantivyDataProvider.instance = TantivyDataProvider.forTesting(open: false);
  // Searches through the app's own blocs get an empty engine (no seforim.db
  // under test); tests of real searches install their own.
  SearchRepository.debugEngine = () async => RecordingSearchEngine();
  // חלון יחיד כברירת מחדל; בדיקות של פתיחת חלונות מדליקות את הדגל בעצמן.
  MultiViewMode.debugOverride = false;
  // קורא צורת הדף נסגר עם המשתמש האחרון; בדיקת השמירה מגדירה זמן משלה.
  TalmudDafRepository.idleRetention = Duration.zero;
  // תלוי בהגדרת ClearType של המחשב; בדיקת תת־הפיקסלים מדליקה בעצמה.
  DafSubpixels.debugLoad = () async => null;
  // שורש נתונים זמני לכל קובץ בדיקה — אחרת לוג השגיאות והאינדקס נכתבים
  // לפרופיל האמיתי של המפתח.
  final profileRoot = Directory.systemTemp.createTempSync('otzaria_test_data_');
  AppPaths.debugProfileDataRootPath = profileRoot.path;
  tearDownAll(() async {
    try {
      await profileRoot.delete(recursive: true);
    } on FileSystemException {
      // קובץ שנשאר פתוח בסוף הריצה — תיקייה זמנית, לא חוסמים עליה.
    }
  });
  await testMain();
}
