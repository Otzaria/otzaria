import 'package:flutter/widgets.dart';
import 'package:otzaria/app_report/services/app_report_capture_pointer_tracker.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/last_active_window.dart';
import 'package:otzaria/core/windowing/tab_drag_preview.dart';
import 'package:otzaria/core/windowing/tab_thumbnail_cache.dart';
import 'package:otzaria/tour/tour_target_keys.dart';

/// ה-GlobalKey-ים שיש מהם אחד בכל חלון, כדי שחלונות ב-isolate משותף לא יתנגשו.
/// נוצר מעל `RestartWidget` וחי כחלון, כך שה-State עובר הפעלה מחדש כמו קודם.
/// מפתחות של מסכי האפליקציה מוגדרים כ-extension ליד ה-widget שלהם, כדי שהקובץ
/// הזה לא ימשוך את כל גרף היבוא.
class AppWindowKeys {
  AppWindowKeys({this.id = AppWindowId.primary});

  /// החלון שהמפתחות שייכים לו; לפיו [activateWindow] מוצא אותם.
  final AppWindowId id;

  /// ה-Navigator של ה-MaterialApp. דרכו מוצגים דיאלוגים והודעות.
  final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();

  final GlobalKey enhancedSearchField = GlobalKey();

  /// גבול הציור של אזור התוכן. ⚠️ ה-[RepaintBoundary] שלו אינו רק לצילום:
  /// הוא מבודד את הצטיירות התוכן הכבד מסרגל הכרטיסיות שמעליו.
  final GlobalKey windowContentBoundary = GlobalKey();

  /// גבול הציור של החלון המלא ללכידת צילום והסרטת דיווח (fallback מחוץ ל-Windows).
  final GlobalKey captureBoundary = GlobalKey();

  /// מעקב סמן ולחיצות פר-חלון בזמן לכידת דיווח.
  final AppReportCapturePointerTracker capturePointerTracker =
      AppReportCapturePointerTracker();

  /// שכבת פס הבקרה של לכידת הדיווח, מעל [captureBoundary].
  final ValueNotifier<Widget?> captureOverlay = ValueNotifier<Widget?>(null);

  bool _disposed = false;

  /// האם החלון כבר בוטל (unregister) וה-notifiers שלו שוחררו.
  bool get isDisposed => _disposed;

  VoidCallback? _cancelReportCapture;

  /// שומר בעלות בלעדית עד סיום הלכידה; חלון סגור אינו מקבל פעולה חדשה.
  bool beginReportCapture(VoidCallback cancel) {
    if (_disposed || _cancelReportCapture != null) return false;
    _cancelReportCapture = cancel;
    return true;
  }

  /// מבטל לכידה פעילה, ומחזיר האם הייתה לכידה בחלון הזה.
  bool cancelReportCapture() {
    final cancel = _cancelReportCapture;
    if (cancel == null) return false;
    cancel();
    return true;
  }

  void endReportCapture(VoidCallback cancel) {
    if (identical(_cancelReportCapture, cancel)) _cancelReportCapture = null;
  }

  final TabContentBoundaries tabContentBoundaries = TabContentBoundaries();

  /// נשמר בחלון גם כשהרצועה אינה מוצגת, למשל בספרייה ובהגדרות.
  late final TabThumbnailCache tabThumbnails = TabThumbnailCache(
    capture: tabContentBoundaries.captureThumbnail,
    windowMetrics: () => tabContentBoundaries.windowMetrics,
  );

  /// הכרטיסייה שהעכבר מרחף על החלונית הממוזערת שלה: אזור הקריאה מציג את
  /// תוכנה בלי להחליף את הכרטיסייה הנוכחית (issue #7246).
  final ValueNotifier<Object?> tabPeek = ValueNotifier<Object?>(null);

  /// יעדי הסיור המודרך.
  final TourTargetKeys tour = TourTargetKeys();

  static final AppWindowKeys _primary = AppWindowKeys();
  static AppWindowKeys _current = _primary;
  static final Map<AppWindowId, AppWindowKeys> _windows = {
    AppWindowId.primary: _primary,
  };

  /// החלון הפעיל האחרון ([activateWindow]), למי שאין לו `BuildContext`.
  /// widget או bloc משתמשים ב-[of], כדי שבנייה בחלון ברקע לא תפנה לחלון שבפוקוס.
  static AppWindowKeys get current => _current;

  static void activate(AppWindowKeys keys) => _current = keys;

  /// המפתחות של החלון [id], אם הוא רשום.
  static AppWindowKeys? byId(AppWindowId id) => _windows[id];

  /// כל החלונות הרשומים, כולל הראשי.
  static Iterable<AppWindowKeys> get registered => _windows.values;

  /// רושם חלון כדי ש-[activateWindow] יוכל להפעיל אותו (שלב 1: יצירת חלון).
  static void register(AppWindowKeys keys) => _windows[keys.id] = keys;

  /// מבטל רישום; אם זה היה החלון הנוכחי, עובר לחלון רשום אחר.
  static void unregister(AppWindowKeys keys) {
    if (!identical(_windows[keys.id], keys)) return;
    keys._disposed = true;
    keys.cancelReportCapture();
    keys._cancelReportCapture = null;
    _windows.remove(keys.id);
    keys.tabThumbnails.dispose();
    keys.capturePointerTracker.dispose();
    keys.captureOverlay.dispose();
    if (identical(_current, keys) && _windows.isNotEmpty) {
      _current = _windows[AppWindowId.primary] ?? _windows.values.first;
    }
  }

  /// החלון [id] קיבל פוקוס: מסומן כפעיל אחרון, ואם הוא רשום — הופך ל-[current].
  static void activateWindow(AppWindowId id) {
    LastActiveWindow.markActive(id);
    final keys = _windows[id];
    if (keys != null) _current = keys;
  }

  /// מחזיר את הרישום ואת [current] לחלון הראשי — לבדיקות בלבד.
  @visibleForTesting
  static void resetForTest() {
    _windows
      ..clear()
      ..[AppWindowId.primary] = _primary;
    _current = _primary;
  }

  /// האם [context] יושב בחלון הפעיל. `HardwareKeyboard` מעביר מקשים מכל
  /// החלונות לכל המאזינים, ולכן מאזין גלובלי פועל רק כשזה נכון.
  static bool isActiveWindow(BuildContext context) =>
      identical(of(context), _current);

  /// מפתחות החלון ש-[context] יושב בו, או [current] אם אין scope מעליו.
  /// בלי רישום תלות: המפתחות קבועים לחיי החלון, וכך מותר לקרוא גם מ-callback.
  static AppWindowKeys of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppWindowScope>()?.keys ?? _current;
}
