import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/core/windowing/multiview/view_window_registry.dart';
import 'package:win32/win32.dart';

/// החלון שדיאלוג מערכת (קבצים, הדפסה) צריך להיות מודאלי אליו. עם חלונות Dart
/// ה-runner מכיר רק את הראשי, שעשוי להיות מוסתר — ואז הדיאלוג חסר בעלים נכון.
abstract final class DialogOwner {
  static int? _mainWindowHwnd;
  static final _keyboardDialogs =
      Expando<List<WeakReference<ModalRoute<dynamic>>>>();

  /// ה-HWND של החלון הראשי; נקבע בעלייה, אחרי window_manager.
  static set mainWindowHwnd(int? hwnd) => _mainWindowHwnd = hwnd;

  /// החלון של [context], ובלעדיו — החלון הפעיל. מקור שנסגר אינו
  /// מוחלף בחלון אחר; `null` מציין שאין בעלים זמין.
  static int? hwnd({
    BuildContext? context,
    ViewWindowRegistry? registry,
    bool? isMainShown,
  }) {
    if (context != null && !context.mounted) return null;
    final id = context != null
        ? AppWindowKeys.of(context).id
        : AppWindowKeys.current.id;
    if (id != AppWindowId.primary) {
      final entry = (registry ?? ViewWindowRegistry.instance).windows
          .where((w) => w.id == id)
          .firstOrNull;
      if (context != null && (entry == null || entry.isClosing)) return null;
      final hwnd = entry?.handle.hwnd;
      if (hwnd != null) return hwnd;
      if (context != null) return null;
    }
    // ראשי מוסתר אינו בעלים: דיאלוג שלו לא היה מופיע מעל חלון שרואים.
    final mainShown = isMainShown ?? InProcessTabDrops.instance.isMainShown;
    return mainShown ? _mainWindowHwnd : null;
  }

  /// האם דיאלוג של המארח עדיין מבקש את המקלדת בחלון הזה.
  static bool hasCurrentKeyboardDialog(BuildContext context) =>
      _keyboardDialogs[AppWindowKeys.of(context)]?.any(
        (dialog) => dialog.target?.isCurrent ?? false,
      ) ??
      false;

  /// מפנה את מקלדת WebView2 לדיאלוג מארח בחלון שבחזית.
  static void reclaimWebViewKeyboard(
    BuildContext context,
    ModalRoute<dynamic> route,
  ) {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.windows ||
        !route.isCurrent ||
        !route.requestFocus) {
      return;
    }
    // SetFocus עשוי להפעיל resumed לפני ששדה הדיאלוג מקבל פוקוס ב-Flutter.
    final dialogs = _keyboardDialogs[AppWindowKeys.of(context)] ??= [];
    final dialog = WeakReference(route);
    dialogs.add(dialog);
    void forgetDialog() => dialogs.remove(dialog);
    unawaited(
      route.completed.then<void>(
        (_) => forgetDialog(),
        onError: (Object _, StackTrace _) => forgetDialog(),
      ),
    );
    if (!Platform.isWindows) return;
    final owner = GetForegroundWindow();
    if (owner.isNull || owner.address != hwnd(context: context)) return;
    final focused = GetFocus();
    if (focused.isNull || GetAncestor(focused, GA_ROOT) != owner) return;
    using((arena) {
      final flutterView = FindWindowEx(
        owner,
        null,
        arena.pcwstr('FLUTTERVIEW'),
        null,
      ).value;
      if (flutterView.isNull || !IsChild(flutterView, focused)) return;

      var child = focused;
      for (
        var parent = GetAncestor(child, GA_PARENT);
        parent != flutterView;
        parent = GetAncestor(child, GA_PARENT)
      ) {
        if (parent.isNull) return;
        child = parent;
      }
      final className = arena<Uint16>(256).cast<Utf16>();
      final length = GetClassName(child, PWSTR(className), 256).value;
      if (length > 0 &&
          className.toDartString(length: length) == 'CustomPlatformView') {
        SetFocus(flutterView);
      }
    });
  }

  @visibleForTesting
  static void resetForTest() => _mainWindowHwnd = null;
}
