import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/tabs/models/tab.dart';

/// שולח את הקטגוריות ל-runner. מחזיר `true` אם הן התקבלו.
typedef JumpListSender = Future<bool> Function(
  List<Map<String, Object>> categories,
);

/// מסנכרן את הכרטיסיות הפתוחות בכל החלונות ל-Jump List של שורת המשימות.
///
/// ה-Jump List הוא משאב **פר-תהליך**, ולכן השירות יחיד וכל חלון מדווח לו
/// את הכרטיסיות שלו. כל פריט מריץ `otzaria://open/tab/<index>?window=<id>`,
/// והמארח מפנה את הקישור לחלון שבו הכרטיסיה נמצאת.
class WindowsJumpListService {
  WindowsJumpListService({JumpListSender? sender, bool? isSupported})
    : _send = sender ?? _sendToRunner,
      _isSupported = isSupported ?? (!kIsWeb && Platform.isWindows);

  static final WindowsJumpListService instance = WindowsJumpListService();

  static const MethodChannel _channel = MethodChannel('otzaria/jumplist');
  static const _equality = DeepCollectionEquality();

  /// כותרת הקטגוריה כשיש חלון אחד בלבד עם כרטיסיות.
  static const String singleWindowCategory = 'טאבים פתוחים';

  final JumpListSender _send;
  final bool _isSupported;

  /// מפתח קצר לכותרת כרטיסיה (FNV-1a), שמוצמד לקישור.
  ///
  /// המיקום לבדו מצביע על כרטיסיה אחרת אחרי סידור מחדש, או כשחלון אחר
  /// קיבל את אותה משבצת; וגם פריט שהמשתמש הסיר מהרשימה מזוהה לפיו.
  static String tabKey(String title) {
    var hash = 0x811c9dc5;
    for (final unit in title.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// הכותרות לפי חלון, בסדר הרישום; הראשי תמיד ראשון.
  final Map<AppWindowId, List<String>> _windows = {};
  final Set<AppWindowId> _hidden = {};

  List<Map<String, Object>>? _last;
  List<Map<String, Object>>? _sending;
  List<Map<String, Object>>? _queued;

  /// מעדכן את הכרטיסיות של [window], לפי הסדר שבו הן מוצגות.
  void updateWindow(AppWindowId window, List<OpenedTab> tabs) {
    if (!_isSupported) return;
    _windows[window] = tabs.map((tab) => tab.title).toList(growable: false);
    _schedule();
  }

  /// מסיר חלון שנסגר; הכרטיסיות שלו כבר אינן יעד.
  void removeWindow(AppWindowId window) {
    if (!_isSupported) return;
    // הראשי נשאר מוסתר גם כשהעץ שלו נבנה מחדש; רק הצגה מחזירה אותו.
    final unhidden = window != AppWindowId.primary && _hidden.remove(window);
    if (_windows.remove(window) != null || unhidden) _schedule();
  }

  /// חלון מוסתר (הראשי, כשנסגר בזמן שחלון אחר פתוח) אינו מוצג ברשימה:
  /// לחיצה על כרטיסיה שלו הייתה מקפיצה חלון שהמשתמש סגר.
  void setWindowShown(AppWindowId window, {required bool shown}) {
    if (!_isSupported) return;
    final changed = shown ? _hidden.remove(window) : _hidden.add(window);
    if (changed) _schedule();
  }

  /// הקטגוריות שיישלחו, לפי המצב הנוכחי.
  @visibleForTesting
  List<Map<String, Object>> buildCategories() {
    final windows = [
      for (final id in _orderedWindows())
        if (!_hidden.contains(id) &&
            _windows[id]!.any((title) => title.trim().isNotEmpty))
          id,
    ];
    return [
      for (final (position, id) in windows.indexed)
        {
          'title': windows.length == 1
              ? singleWindowCategory
              : 'חלון ${position + 1}',
          'items': [
            // פריט בלי כותרת אינו מוצג ב-Jump List.
            for (final (index, title) in _windows[id]!.indexed)
              if (title.trim().isNotEmpty)
                {'title': title, 'uri': tabUri(id, index, title)},
          ],
        },
    ];
  }

  /// הקישור שפריט ברשימה מריץ.
  @visibleForTesting
  static String tabUri(AppWindowId window, int index, String title) => Uri(
    scheme: 'otzaria',
    host: 'open',
    path: '/tab/$index',
    queryParameters: {'window': window.value, 'key': tabKey(title)},
  ).toString();

  Iterable<AppWindowId> _orderedWindows() sync* {
    if (_windows.containsKey(AppWindowId.primary)) yield AppWindowId.primary;
    yield* _windows.keys.where((id) => id != AppWindowId.primary);
  }

  /// עדכון שמגיע בזמן ששליחה רצה מחליף את התור במקום להצטבר: פתיחת ספרים
  /// ברצף מייצרת עדכון לכל ספר, וכל שליחה בונה את הרשימה מחדש ב-Shell.
  void _schedule() {
    final categories = buildCategories();
    // ההשוואה היא מול היעד שאליו מתקדמים: חזרה למצב קודם בזמן שליחה
    // לא תיבלע, וה-Jump List לא יישאר על מצב שאינו קיים.
    final target = _queued ?? _sending ?? _last;
    if (target != null && _equality.equals(target, categories)) return;
    _queued = categories;
    if (_sending == null) unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (_queued != null) {
        final pending = _queued!;
        _queued = null;
        _sending = pending;
        try {
          // מעדכנים את הזיכרון רק בהצלחה: אחרת אותה רשימה תישלח שוב בשינוי
          // הבא, במקום להיתקע על מצב שלא נכתב בפועל.
          if (await _send(pending)) _last = pending;
        } catch (error, stackTrace) {
          if (kDebugMode) {
            debugPrint('עדכון ה-Jump List נכשל: $error\n$stackTrace');
          }
        }
      }
    } finally {
      _sending = null;
    }
  }

  /// ה-runner בונה את הרשימה על thread עובד וחוזר מיד (#1192).
  static Future<bool> _sendToRunner(
    List<Map<String, Object>> categories,
  ) async {
    try {
      return await _channel.invokeMethod<bool>('updateTabs', {
            'categories': categories,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }
}
