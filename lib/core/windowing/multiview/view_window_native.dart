import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/windowing/multiview/cocoa_view_window_native.dart';
import 'package:otzaria/core/windowing/multiview/gtk_view_window_native.dart';
import 'package:otzaria/core/windowing/multiview/multiview_flag.dart';
import 'package:win32/win32.dart';
import 'package:window_manager/window_manager.dart' show ResizeEdge;

/// מה שחלון Dart צריך מהמערכת ואין לו בבקר של המסגרת. ב-Windows/Linux בפיקסלים פיזיים; ב-macOS בנקודות מסך.
/// `hwnd` הוא `ViewWindowHandle.nativeHandle`: HWND ב-Windows, `GtkWindow*` ב-Linux,
/// `NSWindow*` ב-macOS. FutureOr: ב-macOS הכול עובר בערוץ, ובשאר סינכרוני.
abstract interface class ViewWindowNative {
  /// המימוש של הפלטפורמה הנוכחית.
  factory ViewWindowNative.platform() => Platform.isLinux
      ? const GtkViewWindowNative()
      : Platform.isMacOS
      ? const CocoaViewWindowNative()
      : const Win32ViewWindowNative();

  /// מלבן החלון כולו (כולל המסגרת); null כשאינו זמין.
  FutureOr<Rect?> windowRect(int hwnd);
  FutureOr<void> setWindowRect(int hwnd, Rect rect);
  FutureOr<bool> isVisible(int hwnd);
  FutureOr<void> show(int hwnd);
  FutureOr<void> hide(int hwnd);

  /// מביא לחזית בלי לשנות את מצב ה-maximize.
  FutureOr<void> focus(int hwnd);
  FutureOr<void> startDragging(int hwnd);

  /// לולאת שינוי הגודל של המערכת מ-[edge], כמו `windowManager.startResizing`.
  FutureOr<void> startResizing(int hwnd, ResizeEdge edge);

  /// הגדלה לגובה המסך, כמו לחיצה כפולה על הקצה העליון.
  FutureOr<void> maximizeVertically(int hwnd);

  /// אזור העבודה של המסך שהחלון עליו.
  FutureOr<Rect?> workArea(int hwnd);

  /// החלון שבחזית; null כשאין.
  FutureOr<int?> foregroundWindow();

  /// המסגרת הרגילה (גם כשהחלון ממוקסם), המיקסום וה-DPI; null כשאינם זמינים.
  FutureOr<({Rect normal, bool maximized, int dpi})?> placement(int hwnd);

  /// תיקוני הקלט של ה-runner (#1441, #1645) לתצוגה של החלון.
  Future<void> installViewHooks(int hwnd);

  /// מסיר את כותרת המערכת, כמו `TitleBarStyle.hidden` בחלון הראשי.
  Future<void> makeFrameless(int hwnd);

  /// אחרי הפריים הראשון: GTK מציג ו-macOS מסיר את ההסתרה של ה-runner.
  Future<void> reveal(int hwnd);
}

/// המימוש האמיתי: win32 ישירות, והערוץ של ה-runner להתקנת התיקונים.
class Win32ViewWindowNative implements ViewWindowNative {
  const Win32ViewWindowNative();

  static const MethodChannel _channel = MethodChannel('otzaria/multiwindow');

  static HWND _h(int hwnd) => HWND(Pointer.fromAddress(hwnd));

  static Rect _rect(RECT r) => Rect.fromLTRB(
    r.left.toDouble(),
    r.top.toDouble(),
    r.right.toDouble(),
    r.bottom.toDouble(),
  );

  @override
  Rect? windowRect(int hwnd) {
    final rect = calloc<RECT>();
    try {
      if (!GetWindowRect(_h(hwnd), rect).value) return null;
      return _rect(rect.ref);
    } finally {
      calloc.free(rect);
    }
  }

  @override
  void setWindowRect(int hwnd, Rect rect) {
    SetWindowPos(
      _h(hwnd),
      null,
      rect.left.round(),
      rect.top.round(),
      rect.width.round(),
      rect.height.round(),
      SET_WINDOW_POS_FLAGS(SWP_NOZORDER | SWP_NOACTIVATE),
    );
  }

  @override
  bool isVisible(int hwnd) => IsWindowVisible(_h(hwnd));

  @override
  void show(int hwnd) => ShowWindow(_h(hwnd), SW_SHOW);

  @override
  void hide(int hwnd) => ShowWindow(_h(hwnd), SW_HIDE);

  @override
  void focus(int hwnd) => SetForegroundWindow(_h(hwnd));

  /// הפקודה ש-`windowManager.startDragging` שולח לחלון הראשי.
  @visibleForTesting
  static const int dragCommand = SC_MOVE | HTCAPTION;

  @override
  void startDragging(int hwnd) {
    // כמו window_manager: SC_MOVE ישר ללולאה, בלי זיהוי הלחיצה של WM_NCLBUTTONDOWN.
    // ב-Post ולא ב-Send: לולאה מודאלית בתוך קריאת FFI הייתה חוסמת את ה-isolate.
    ReleaseCapture();
    PostMessage(
      _h(hwnd),
      WM_SYSCOMMAND,
      const WPARAM(dragCommand),
      const LPARAM(0),
    );
  }

  static const Map<ResizeEdge, int> _hitTest = {
    ResizeEdge.top: HTTOP,
    ResizeEdge.topLeft: HTTOPLEFT,
    ResizeEdge.topRight: HTTOPRIGHT,
    ResizeEdge.left: HTLEFT,
    ResizeEdge.right: HTRIGHT,
    ResizeEdge.bottom: HTBOTTOM,
    ResizeEdge.bottomLeft: HTBOTTOMLEFT,
    ResizeEdge.bottomRight: HTBOTTOMRIGHT,
  };

  // הודעת WM_NC* (מחוץ לאזור הלקוח) במיקום הסמן, כמו ב-window_manager.
  static void _postAtCursor(int hwnd, int message, int hitTest) {
    final point = calloc<POINT>();
    try {
      GetCursorPos(point);
      final x = point.ref.x & 0xFFFF;
      final y = point.ref.y & 0xFFFF;
      PostMessage(_h(hwnd), message, WPARAM(hitTest), LPARAM(x | (y << 16)));
    } finally {
      calloc.free(point);
    }
  }

  @override
  void startResizing(int hwnd, ResizeEdge edge) {
    ReleaseCapture();
    _postAtCursor(hwnd, WM_NCLBUTTONDOWN, _hitTest[edge]!);
  }

  @override
  void maximizeVertically(int hwnd) =>
      _postAtCursor(hwnd, WM_NCLBUTTONDBLCLK, HTTOP);

  @override
  Rect? workArea(int hwnd) {
    final monitor = MonitorFromWindow(_h(hwnd), MONITOR_DEFAULTTONEAREST);
    final info = calloc<MONITORINFO>()..ref.cbSize = sizeOf<MONITORINFO>();
    try {
      if (!GetMonitorInfo(monitor, info)) return null;
      return _rect(info.ref.rcWork);
    } finally {
      calloc.free(info);
    }
  }

  /// כל המסכים בפיקסלים פיזיים: המסך כולו, אזור העבודה וקנה המידה.
  static List<({Rect screen, Rect workArea, double scale})> monitors() {
    final found = _monitors = [];
    try {
      EnumDisplayMonitors(
        null,
        null,
        Pointer.fromFunction<MONITORENUMPROC>(_collectMonitor, 0),
        const LPARAM(0),
      );
      return found;
    } finally {
      _monitors = null;
    }
  }

  // נאסף בזמן קריאה סינכרונית אחת ל-EnumDisplayMonitors.
  static List<({Rect screen, Rect workArea, double scale})>? _monitors;

  static int _collectMonitor(
    Pointer monitor,
    Pointer hdc,
    Pointer<RECT> clip,
    int data,
  ) {
    final handle = HMONITOR(monitor);
    final info = calloc<MONITORINFO>()..ref.cbSize = sizeOf<MONITORINFO>();
    final dpiX = calloc<Uint32>();
    final dpiY = calloc<Uint32>();
    try {
      if (!GetMonitorInfo(handle, info)) return TRUE;
      var scale = 1.0;
      try {
        GetDpiForMonitor(handle, MDT_EFFECTIVE_DPI, dpiX, dpiY);
        if (dpiX.value > 0) scale = dpiX.value / 96;
      } on WindowsException {
        // בלי DPI ידוע נשאר 1; משמש רק לסבולת ההתאמה מעל שורת המשימות.
      }
      _monitors?.add((
        screen: _rect(info.ref.rcMonitor),
        workArea: _rect(info.ref.rcWork),
        scale: scale,
      ));
      return TRUE;
    } finally {
      calloc.free(info);
      calloc.free(dpiX);
      calloc.free(dpiY);
    }
  }

  @override
  int? foregroundWindow() {
    final hwnd = GetForegroundWindow().address;
    return hwnd == 0 ? null : hwnd;
  }

  @override
  ({Rect normal, bool maximized, int dpi})? placement(int hwnd) {
    final h = _h(hwnd);
    final placement = calloc<WINDOWPLACEMENT>()
      ..ref.length = sizeOf<WINDOWPLACEMENT>();
    final info = calloc<MONITORINFO>()..ref.cbSize = sizeOf<MONITORINFO>();
    try {
      if (!GetWindowPlacement(h, placement).value) return null;
      final maximized = IsZoomed(h);
      var normal = windowRect(hwnd);
      if (maximized || IsIconic(h)) {
        // כמו ב-runner: rcNormalPosition יחסית לאזור העבודה, לא למסך.
        normal = _rect(placement.ref.rcNormalPosition);
        final style = GetWindowLongPtr(h, GWL_EXSTYLE).value;
        final monitor = MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST);
        if (style & WS_EX_TOOLWINDOW == 0 && GetMonitorInfo(monitor, info)) {
          normal = normal.translate(
            (info.ref.rcWork.left - info.ref.rcMonitor.left).toDouble(),
            (info.ref.rcWork.top - info.ref.rcMonitor.top).toDouble(),
          );
        }
      }
      if (normal == null) return null;
      final dpi = GetDpiForWindow(h);
      return (normal: normal, maximized: maximized, dpi: dpi > 0 ? dpi : 96);
    } finally {
      calloc.free(placement);
      calloc.free(info);
    }
  }

  @override
  Future<void> installViewHooks(int hwnd) async {
    if (!Platform.isWindows) return;
    try {
      final installed = await _channel.invokeMethod<bool>(
        'installViewHooks',
        {'hwnd': hwnd},
      );
      if (installed != true) debugPrint('installViewHooks: not installed');
    } catch (e) {
      // החלון עובד גם בלי התיקונים; רק מגע ו-Shift תקוע חוזרים.
      debugPrint('installViewHooks failed: $e');
    }
  }

  @override
  Future<void> makeFrameless(int hwnd) async {
    if (!Platform.isWindows) return;
    try {
      final state = await _channel.invokeMethod<Object?>('makeFrameless', {
        'hwnd': hwnd,
      });
      _reportFrame('makeFrameless', frameProblem(state, applying: true), state);
    } catch (e, st) {
      // בלי זה החלון נשאר עם מסגרת מערכת וכפתורים כפולים, אבל עובד.
      _reportFrame('makeFrameless', 'channel error: $e', null, st);
    }
  }

  /// פעם אחת לכל בעיה: כל חלון חדש היה מוסיף אותה רשומה.
  static final Set<String> _reportedFrameProblems = {};

  static void _reportFrame(
    String stage,
    String? problem,
    Object? state, [
    StackTrace? stackTrace,
  ]) {
    if (problem == null) return;
    if (!_reportedFrameProblems.add('$stage $problem')) return;
    debugPrint('$stage: $problem');
    ErrorLogFile.appendInBackground(
      title: 'View window frame ($stage)',
      error: problem,
      stackTrace: stackTrace,
      details: {'State': state?.toString()},
    );
  }

  /// מזהה כשל בהתקנה או מרווח שמתאים לכותרת מערכת (#6970).
  @visibleForTesting
  static String? frameProblem(
    Object? state, {
    bool applying = false,
    bool requireHook = true,
  }) {
    if (state is! Map) return 'unexpected reply: $state';
    // מפה ריקה: החלון כבר נהרס, ואין מה לבדוק.
    if (state.isEmpty && !applying) return null;
    if (applying && state['applied'] != true) {
      return 'not applied: ${state['reason'] ?? 'unknown'}';
    }
    if (state['measurementError'] case final String error) {
      return 'measurement failed: $error';
    }
    if (!state.containsKey('clientTop')) return null;
    if (requireHook && state['subclassed'] != true) {
      return 'frame hook missing';
    }
    final clientTop = state['clientTop'];
    final caption = state['captionHeight'];
    if (clientTop is int && caption is int && caption > 0) {
      if (clientTop >= caption) return 'caption-sized top inset';
    }
    return null;
  }

  static Timer? _mainFrameCheck;

  /// החלון הראשי (#7011): המסגרת שלו של window_manager, בלי ה-hook שלנו.
  /// אחרי שינוי גודל או מצב נבדק פעם אחת, כשהחלון נרגע.
  static void scheduleMainFrameCheck() {
    // בלי בעלים אמיתי (בבדיקות) אין runner שיענה.
    if (!Platform.isWindows || !MultiViewMode.ownerInstalled) return;
    _mainFrameCheck?.cancel();
    _mainFrameCheck = Timer(const Duration(seconds: 1), () async {
      try {
        final state = await _channel.invokeMethod<Object?>('frameState');
        _reportFrame(
          'main window',
          frameProblem(state, requireHook: false),
          state,
        );
      } catch (e, st) {
        _reportFrame('main window', 'channel error: $e', null, st);
      }
    });
  }

  /// ב-Windows אין כאן מה לחשוף; רק בודקים שכותרת המערכת הוסרה בפועל.
  @override
  Future<void> reveal(int hwnd) async {
    if (!Platform.isWindows) return;
    unawaited(_checkViewFrame(hwnd));
  }

  Future<void> _checkViewFrame(int hwnd) async {
    try {
      final state = await _channel.invokeMethod<Object?>('frameState', {
        'hwnd': hwnd,
      });
      _reportFrame('reveal', frameProblem(state), state);
    } catch (e, st) {
      _reportFrame('reveal', 'channel error: $e', null, st);
    }
  }
}
