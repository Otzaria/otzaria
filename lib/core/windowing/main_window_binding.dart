import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:otzaria/core/windowing/multiview/multiview_flag.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:window_manager/legacy.dart';

/// קושר את `windowManager` לחלון הראשי של ה-runner, לפני כל קריאה אחרת אליו.
/// בלעדיו 0.7 מחפש "חלון נוכחי" (ב-Windows: הפעיל), ובעלייה המוסתרת עלול לטעות.
abstract final class MainWindowBinding {
  static nativeapi.Window? _window;
  static int? _handle;

  /// החלון הראשי כפי ש-nativeapi מכיר אותו; null עד הקישור או כשנכשל.
  static nativeapi.Window? get window => _window;

  /// הידית שנקשרה; null עד הקישור או כשנכשל.
  static int? get handle => _handle;

  /// הידית של החלון הראשי (HWND / `GtkWindow*` / `NSWindow*`); null כשאינה זמינה.
  static Future<int?> mainWindowHandle() async {
    if (kIsWeb) return null;
    if (Platform.isMacOS) {
      // בלי בעלי חלונות (ובבדיקות) אין ידית; נשאר החיפוש של הספרייה, שמוצא גם חלון מוסתר.
      return MultiViewMode.ownerInstalled ? implicitViewWindowHandle() : null;
    }
    if (Platform.isWindows || Platform.isLinux) {
      return const RunnerWindowChannel().mainWindowHandle();
    }
    return null;
  }

  /// מחזיר את הידית שנקשרה, או null כשנשאר החיפוש של הספרייה.
  static Future<int?> bind({
    Future<int?> Function()? handle,
    nativeapi.Window? Function(int handle)? wrap,
  }) async {
    final address = await (handle ?? mainWindowHandle)();
    if (address == null || address == 0) return null;
    final window = (wrap ?? _wrap)(address);
    if (window == null) return null;
    _window = window;
    _handle = address;
    windowManager.bindWindow(window);
    return address;
  }

  static nativeapi.Window? _wrap(int address) {
    try {
      return nativeapi.Window.createWithNativeWindow(
        Pointer.fromAddress(address),
      );
    } on ArgumentError {
      // הספרייה הנייטיבית לא נטענה (פלטפורמה מדולגת או סביבת בדיקה).
      return null;
    }
  }

  @visibleForTesting
  static void debugReset() {
    _window = null;
    _handle = null;
    windowManager.bindWindow(null);
  }
}
