import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/utils/file/windows_library_preload.dart';
import 'package:otzaria_search/otzaria_search.dart' show SeforimNative;

/// טעינת הספרייה הנייטיבית של מנוע החיפוש לפני השימוש הראשון בה.
abstract final class SearchEngineLibrary {
  static Future<void>? _loading;

  /// ב-Windows סריקת אנטי-וירוס מעכבת את הטעינה בשניות (#3788), ולכן היא רצה
  /// ב-isolate עזר. כשל כאן אינו סופי: השימוש הראשון טוען ומדווח בעצמו.
  static Future<void> ensureLoaded() => _loading ??= !Platform.isWindows
      ? Future.value()
      : preloadOnHelperIsolate(SeforimNative.defaultFileName).catchError(
          (Object e) => debugPrint('Preloading the search engine failed: $e'),
        );

  /// FFI מאפשר ל-GC להמשיך בזמן טעינת ה-DLL; DynamicLibrary.open עוצר אותו.
  @visibleForTesting
  static Future<void> preloadOnHelperIsolate(String path) => Isolate.run(() {
    if (!preloadWindowsLibrary(path)) {
      throw StateError('LoadLibraryW("$path") failed');
    }
  });
}
