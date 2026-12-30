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
/// את הכרטיסיות שלו. כל פריט מריץ `otzaria://open/tab?window=<id>&key=<id>`,
/// והמארח מפנה את הקישור לחלון שבו הכרטיסיה נמצאת.
class WindowsJumpListService {
  WindowsJumpListService({
    JumpListSender? sender,
    bool? isSupported,
    bool waitForReveal = false,
  }) : _send = sender ?? _sendToRunner,
       _isSupported = isSupported ?? (!kIsWeb && Platform.isWindows),
       _started = !waitForReveal,
       _revealedWindows = waitForReveal ? {} : null;

  static final WindowsJumpListService instance = WindowsJumpListService(
    waitForReveal: true,
  );

  static const MethodChannel _channel = MethodChannel('otzaria/jumplist');
  static const _equality = DeepCollectionEquality();

  /// כותרת הקטגוריה כשיש חלון אחד בלבד עם כרטיסיות.
  static const String singleWindowCategory = 'טאבים פתוחים';

  final JumpListSender _send;
  final bool _isSupported;
  bool _started;

  /// רשימות הכרטיסיות לפי חלון, בסדר הרישום; הראשי תמיד ראשון.
  final Map<AppWindowId, List<OpenedTab>> _windows = {};
  final Set<AppWindowId>? _revealedWindows;
  final Set<AppWindowId> _hidden = {};

  List<Map<String, Object>>? _last;
  List<Map<String, Object>>? _sending;
  List<Map<String, Object>>? _queued;

  /// החשיפה הראשונה מפרסמת את המצב שהצטבר באתחול, גם ללא כרטיסיות.
  void windowRevealed(AppWindowId window) {
    if (!_isSupported) return;
    final added = _revealedWindows?.add(window) ?? false;
    if (_started && !added) return;
    _started = true;
    _schedule();
  }

  /// מעדכן את הכרטיסיות של [window], לפי הסדר שבו הן מוצגות.
  void updateWindow(AppWindowId window, List<OpenedTab> tabs) {
    if (!_isSupported) return;
    _windows[window] = tabs;
    _schedule();
  }

  /// מסיר חלון Dart שנסגר, לפני שאותה משבצת יכולה לשמש חלון אחר.
  void removeWindow(AppWindowId window) {
    if (!_isSupported) return;
    _revealedWindows?.remove(window);
    _hidden.remove(window);
    removeWindowTabs(window);
  }

  /// פירוק העץ מסיר את הכרטיסיות. החלון עצמו עשוי לשרוד ולבנות עץ חדש.
  void removeWindowTabs(AppWindowId window) {
    if (_windows.remove(window) != null) _schedule();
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
    final windows = <List<Map<String, String>>>[];
    for (final id in _orderedWindows()) {
      if (_hidden.contains(id) || _revealedWindows?.contains(id) == false) {
        continue;
      }
      final items = [
        for (final tab in _windows[id]!)
          if (tab.title.trim().isNotEmpty)
            {'title': tab.title, 'uri': _tabUri(id, tab.runtimeId)},
      ];
      if (items.isNotEmpty) windows.add(items);
    }
    return [
      for (final (position, items) in windows.indexed)
        {
          'title': windows.length == 1
              ? singleWindowCategory
              : 'חלון ${position + 1}',
          'items': items,
        },
    ];
  }

  /// הארגומנט נשאר קבוע בסידור מחדש, כדי לשמר גם הסרה דרך ה-Shell.
  static String _tabUri(AppWindowId window, String key) => Uri(
    scheme: 'otzaria',
    host: 'open',
    path: '/tab',
    queryParameters: {'window': window.value, 'key': key},
  ).toString();

  Iterable<AppWindowId> _orderedWindows() sync* {
    if (_windows.containsKey(AppWindowId.primary)) yield AppWindowId.primary;
    yield* _windows.keys.where((id) => id != AppWindowId.primary);
  }

  /// עדכון שמגיע בזמן ששליחה רצה מחליף את התור במקום להצטבר: פתיחת ספרים
  /// ברצף מייצרת עדכון לכל ספר, וכל שליחה בונה את הרשימה מחדש ב-Shell.
  void _schedule() {
    if (!_started) return;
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
          // הבא, במקום להיתקע על מצב שלא התקבל ב-runner.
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
