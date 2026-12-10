import 'dart:ffi' show Pointer;
import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;

import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/main_window_binding.dart';
import 'package:otzaria/core/windowing/multiview/view_window_native.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:win32/win32.dart'
    show HWND, LPARAM, PostMessage, WM_CLOSE, WPARAM;
import 'package:window_manager/legacy.dart';

/// המימוש של החלון הראשי: מאציל ל-singleton הגלובלי `windowManager`.
///
/// `windowManager` מתאר תמיד את החלון הראשי, ולכן ה-[id] הוא תיוג ולא
/// ניתוב. חלון Dart נוסף מקבל `HostWindowAppWindowController`.
final class WindowManagerAppWindowController
    implements AppWindowController, AppWindowGeometry {
  const WindowManagerAppWindowController({this.id = AppWindowId.primary});

  @override
  final AppWindowId id;

  @override
  Future<void> show() => windowManager.show();

  @override
  Future<void> focus() => windowManager.focus();

  @override
  Future<void> minimize() => windowManager.minimize();

  @override
  Future<void> maximize() => windowManager.maximize();

  @override
  Future<void> unmaximize() => windowManager.unmaximize();

  @override
  Future<void> center() => Platform.isWindows
      ? const RunnerWindowChannel().centerMainWindow()
      : windowManager.center();

  @override
  Future<void> startDragging() => windowManager.startDragging();

  @override
  Future<void> close() async {
    final hwnd = _windowsHwnd;
    if (hwnd == null) return windowManager.close();
    // ה-runner מחזיק את WM_CLOSE ומעביר ל-Dart; close של 0.7 יוצא מהתהליך
    // כשבקשת הסגירה נכשלת.
    postWindowClose(hwnd);
  }

  @visibleForTesting
  static void Function(int hwnd) postWindowClose = (hwnd) => PostMessage(
    HWND(Pointer.fromAddress(hwnd)),
    WM_CLOSE,
    const WPARAM(0),
    const LPARAM(0),
  );

  @override
  Future<void> quitApplication() async {
    // ב-0.7 destroy סוגר רק את החלון, וב-macOS האפליקציה הייתה נשארת ב-Dock.
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      terminateMacOSApplication();
      return;
    }
    await windowManager.destroy();
  }

  /// `NSApp.terminate`, כמו `destroy` של 0.5.x ב-macOS.
  @visibleForTesting
  static void Function() terminateMacOSApplication = () =>
      nativeapi.Application.instance.quit(0);

  @override
  Future<bool> isVisible() => windowManager.isVisible();

  @override
  Future<bool> isMaximized() => windowManager.isMaximized();

  @override
  Future<bool> isMinimized() => windowManager.isMinimized();

  @override
  Future<bool> isFullScreen() => windowManager.isFullScreen();

  @override
  Listenable get stateChanges => _WindowManagerStateChanges.instance;

  /// Windows: ה-HWND שנקשר. דרכו הגבולות הם פיזי חלקי DPR, כמו בגבולות השמורים;
  /// המרחב הלוגי של nativeapi אחיד בין מסכים, ובמסכים ב-DPI שונה מזיז את הראשית.
  static int? get _windowsHwnd =>
      defaultTargetPlatform == TargetPlatform.windows
      ? debugHwndOverride ?? MainWindowBinding.handle
      : null;

  @visibleForTesting
  static int? debugHwndOverride;

  @visibleForTesting
  static ViewWindowNative physicalNative = const Win32ViewWindowNative();

  /// כמו `getDevicePixelRatio` של window_manager: ה-DPR של ה-implicit view.
  @visibleForTesting
  static double Function() devicePixelRatio = () =>
      PlatformDispatcher.instance.implicitView?.devicePixelRatio ?? 1.0;

  static double get _dpr {
    final dpr = devicePixelRatio();
    return dpr > 0 ? dpr : 1.0;
  }

  static Rect _scale(Rect r, double f) =>
      Rect.fromLTWH(r.left * f, r.top * f, r.width * f, r.height * f);

  @override
  Future<Rect> getBounds() async {
    final hwnd = _windowsHwnd;
    final rect = hwnd == null ? null : await physicalNative.windowRect(hwnd);
    if (rect == null) return windowManager.getBounds();
    return _scale(rect, 1 / _dpr);
  }

  @override
  Future<void> setBounds(Rect bounds) async {
    final hwnd = _windowsHwnd;
    if (hwnd == null) return windowManager.setBounds(bounds);
    final target = _scale(bounds, _dpr);
    await physicalNative.setWindowRect(hwnd, target);
    // מעבר למסך ב-DPI אחר משנה את הגודל ב-WM_DPICHANGED; מחילים שוב, כמו nativeapi.
    final actual = await physicalNative.windowRect(hwnd);
    if (actual != null && actual != _rounded(target)) {
      await physicalNative.setWindowRect(hwnd, target);
    }
  }

  static Rect _rounded(Rect r) => Rect.fromLTWH(
    r.left.roundToDouble(),
    r.top.roundToDouble(),
    r.width.roundToDouble(),
    r.height.roundToDouble(),
  );

  @override
  Future<void> setSize(Size size) => windowManager.setSize(size);

  @override
  Future<void> setMinimumSize(Size size) => windowManager.setMinimumSize(size);

  @override
  Future<void> setFullScreen(bool value) => windowManager.setFullScreen(value);

  @override
  Future<void> setTitleBarStyle(
    TitleBarStyle style, {
    required bool windowButtonVisibility,
  }) => windowManager.setTitleBarStyle(
    style,
    windowButtonVisibility: windowButtonVisibility,
  );

  @override
  Future<void> setProgressBar(double progress) =>
      windowManager.setProgressBar(progress);
}

/// מתרגם שינויי מצב תצוגה של `windowManager` ל-[Listenable]; נרשם
/// ל-singleton רק כל עוד יש מאזינים.
final class _WindowManagerStateChanges extends ChangeNotifier
    with WindowListener {
  _WindowManagerStateChanges._();

  static final instance = _WindowManagerStateChanges._();

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) windowManager.addListener(this);
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) windowManager.removeListener(this);
  }

  @override
  void onWindowMaximize() => notifyListeners();

  @override
  void onWindowUnmaximize() => notifyListeners();

  @override
  void onWindowEnterFullScreen() => notifyListeners();

  @override
  void onWindowLeaveFullScreen() => notifyListeners();
}
