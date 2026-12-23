import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/services/plugin_webview_focus.dart';

/// מייצג owner של הפוקוס שמסוגל לשחזר אותו לאחר אירועי חלון.
///
/// [restore]    — קריאת שחזור הפוקוס.
/// [canRestore] — האם ה-owner עדיין תקף ויכול לקבל פוקוס כרגע.
class FocusRestorer {
  final VoidCallback restore;
  final bool Function() canRestore;

  const FocusRestorer({required this.restore, required this.canRestore});
}

/// מנהל מרכזי של שחזור פוקוס לאחר אירועי חלון (maximize, fullscreen, resize).
///
/// ## מודל שתי שכבות
///
/// **שכבת מסך** ([setScreenRestorer]): נקבע כשמנווטים למסך חדש.
/// מוחלף כשמנווטים שוב — אחת אחד.
///
/// **שכבת דיאלוג** ([registerActiveRestorer] / [unregisterActiveRestorer]):
/// מוסיף dialog/overlay מעל המסך. כשה-dialog נסגר ומבוטל רישומו, החזרה
/// אוטומטית לבעלים של שכבת המסך (או ל-dialog הקודם, אם היו כמה).
///
/// ## בחירת owner פעיל
///
/// [_effectiveRestorer] עובר מהcstack מלמעלה למטה — dialog קודם מנצח,
/// ובהיעדר dialog תקף: בעלים של המסך.
///
/// לכל [AppWindowKeys] מופע משלו. [of] — לפי החלון של ה-context; [current]
/// (וגם `FocusRepository()`) — לפי [AppWindowKeys.current], למי שאין context.
class FocusRepository {
  static final Expando<FocusRepository> _perWindow = Expando('FocusRepository');

  factory FocusRepository() => current;
  FocusRepository._internal();

  /// המופע של החלון [keys]; נוצר בשימוש הראשון וחי כמו המפתחות.
  static FocusRepository forWindow(AppWindowKeys keys) =>
      _perWindow[keys] ??= FocusRepository._internal();

  /// המופע של החלון הנוכחי, למי שאין לו `BuildContext`.
  static FocusRepository get current => forWindow(AppWindowKeys.current);

  /// המופע של החלון ש-[context] יושב בו. בלי רישום תלות, כמו [AppWindowKeys.of].
  static FocusRepository of(BuildContext context) =>
      forWindow(AppWindowKeys.of(context));

  final FocusNode librarySearchFocusNode = FocusNode();
  final FocusNode findRefSearchFocusNode = FocusNode();

  final TextEditingController librarySearchController = TextEditingController();
  final TextEditingController findRefSearchController = TextEditingController();

  FocusNode? _currentBookContentFocusNode;
  VoidCallback? _settingsFocusRequester;

  // שכבת מסך — owner יחיד, מוחלף בכל ניווט למסך
  FocusRestorer? _screenRestorer;

  // שכבת דיאלוג — stack; כל dialog מוסיף ומסיר את עצמו
  final List<FocusRestorer> _dialogRestorers = [];

  // מניעת קריאות scheduleRestore כפולות באותו frame
  bool _hasScheduledRestore = false;

  // debounce לשחזור בזמן resize רציף
  Timer? _resizeDebounceTimer;

  // ── Effective restorer ─────────────────────────────────────────────────────

  /// מחזיר את ה-owner הפעיל הנוכחי — dialog (top-to-bottom), ואז מסך.
  ///
  /// **לא** צולם ב-snapshot — תמיד מחשב מחדש, כך שסגירת dialog
  /// מחזירה אוטומטית לבעלים של המסך.
  FocusRestorer? get _effectiveRestorer {
    for (int i = _dialogRestorers.length - 1; i >= 0; i--) {
      if (_dialogRestorers[i].canRestore()) return _dialogRestorers[i];
    }
    final screen = _screenRestorer;
    if (screen != null && screen.canRestore()) return screen;
    return null;
  }

  // ── Screen-level registration ──────────────────────────────────────────────

  /// קובע את בעלים ברמת המסך. קרא בעת ניווט למסך חדש.
  ///
  /// - מחליף את בעלי המסך הקודם.
  /// - **אינו** נוגע ב-dialog stack.
  /// - מבטל debounce ממתין (ששייך לבעלים הישן).
  void setScreenRestorer({
    required VoidCallback restore,
    required bool Function() canRestore,
  }) {
    _screenRestorer = FocusRestorer(restore: restore, canRestore: canRestore);
    _resizeDebounceTimer?.cancel();
  }

  // ── Dialog/overlay registration ────────────────────────────────────────────

  /// מוסיף בעלים של dialog מעל בעלי המסך הנוכחי.
  ///
  /// מחזיר token — שמור ותעביר ל-[unregisterActiveRestorer] כשה-dialog נסגר.
  /// מבטל debounce ממתין (כדי שלא יחזיר פוקוס לבעלים הישן).
  ///
  /// כל חלון שמקבל פוקוס עובר כאן, ולכן כאן המקלדת של המערכת חוזרת ל-Flutter
  /// כש-WebView של תוסף מחזיק אותה (#8051).
  FocusRestorer registerActiveRestorer({
    required VoidCallback restore,
    required bool Function() canRestore,
  }) {
    _resizeDebounceTimer?.cancel();
    returnKeyboardToFlutter();
    final restorer = FocusRestorer(restore: restore, canRestore: canRestore);
    _dialogRestorers.add(restorer);
    return restorer;
  }

  /// מסיר בעלים של dialog (לפי זהות אובייקט).
  ///
  /// לאחר ההסרה, [_effectiveRestorer] חוזר אוטומטית לבעלי המסך
  /// (או ל-dialog הבא בstack, אם היו כמה).
  void unregisterActiveRestorer(FocusRestorer restorer) {
    _dialogRestorers.removeWhere((r) => identical(r, restorer));
    final pending = _pendingTabContentFocus;
    final requester = _tabContentFocusRequesters[pending];
    if (pending != null && requester != null) {
      registerTabContentFocusRequester(pending, requester);
    }
  }

  // ── Screen focus requests ──────────────────────────────────────────────────

  void requestLibrarySearchFocus({bool selectAll = false}) {
    librarySearchFocusNode.requestFocus();
    if (selectAll) {
      librarySearchController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: librarySearchController.text.length,
      );
    }
    setScreenRestorer(
      restore: () {
        if (librarySearchFocusNode.canRequestFocus) {
          librarySearchFocusNode.requestFocus();
        }
      },
      canRestore: () => librarySearchFocusNode.canRequestFocus,
    );
  }

  // ── בית הספרייה ────────────────────────────────────────────────────────────
  // הספרייה נבנית בעצלתיים (רק כשמבקשים אותה), ולכן בקשת "בית" שמגיעה לפני
  // שנבנתה נזכרת ומתבצעת ברגע שהספרייה נרשמת.

  VoidCallback? _libraryHomeHandler;
  bool _libraryHomePending = false;

  /// הספרייה רושמת כאן את פעולת הבית שלה. בקשה ממתינה תתבצע אחרי ה-frame
  /// הנוכחי, כשהספרייה כבר בעץ.
  void registerLibraryHomeHandler(VoidCallback handler) {
    _libraryHomeHandler = handler;
    if (!_libraryHomePending) return;
    _libraryHomePending = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_libraryHomeHandler == handler) handler();
    });
    // הרישום קורה בדרך כלל באמצע בנייה; ההבטחה שיהיה frame לא תלויה בכך.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void unregisterLibraryHomeHandler(VoidCallback handler) {
    // `==` ולא `identical`: tear-off של מתודת מופע הוא אובייקט חדש בכל גישה.
    if (_libraryHomeHandler == handler) _libraryHomeHandler = null;
  }

  /// מפעיל את פעולת הבית של הספרייה — אותה תוצאה כמו לחיצה על כפתור הבית.
  /// אם הספרייה עוד לא נבנתה, הבקשה ממתינה לרישום שלה.
  void requestLibraryHome() {
    final handler = _libraryHomeHandler;
    if (handler == null) {
      _libraryHomePending = true;
      return;
    }
    _libraryHomePending = false;
    handler();
  }

  void requestFindRefSearchFocus({bool selectAll = false}) {
    findRefSearchFocusNode.requestFocus();
    if (selectAll) {
      findRefSearchController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: findRefSearchController.text.length,
      );
    }
    setScreenRestorer(
      restore: () {
        if (findRefSearchFocusNode.canRequestFocus) {
          findRefSearchFocusNode.requestFocus();
        }
      },
      canRestore: () => findRefSearchFocusNode.canRequestFocus,
    );
  }

  // ── מיקוד תוכן הטאב הפעיל (per-tab) ────────────────────────────────────────
  // ממופתח לפי זהות הטאב כי הטאבים נשמרים חיים (KeepAlive); כל מסך קריאה רושם
  // פונקציה שממקדת את אזור הגלילה שלו, ו-reading_screen קורא ל-
  // [requestTabContentFocus] עם הטאב הפעיל בכל מעבר.
  final Map<Object, VoidCallback> _tabContentFocusRequesters = {};

  // בקשת מיקוד שהגיעה לפני שאזור הקריאה נרשם (פתיחת ספר מתוך דיאלוג איתור/
  // חיפוש) — תבוצע ברגע הרישום, אחרת הקיצורים (Ctrl+F) מתים עד קליק.
  Object? _pendingTabContentFocus;

  void registerTabContentFocusRequester(Object tabKey, VoidCallback requester) {
    _tabContentFocusRequesters[tabKey] = requester;
    if (_pendingTabContentFocus != tabKey) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // בין התזמון להרצה הטאב עלול להיות מוחלף/מוסר או טאב אחר ביקש פוקוס.
      // טאב שסיים להיטען מתחת לחלון פתוח לא לוקח ממנו את הסמן (#8051);
      // הבקשה נשארת עד שהחלון נסגר.
      if (_pendingTabContentFocus != tabKey || _dialogOwnsFocus) return;
      final current = _tabContentFocusRequesters[tabKey];
      if (current == null) return;
      _pendingTabContentFocus = null;
      current();
    });
  }

  /// חלון (חיפוש, איתור...) פתוח ומחזיק את הפוקוס.
  bool get _dialogOwnsFocus => _dialogRestorers.any((r) => r.canRestore());

  void unregisterTabContentFocusRequester(Object tabKey) {
    _tabContentFocusRequesters.remove(tabKey);
    if (_pendingTabContentFocus == tabKey) _pendingTabContentFocus = null;
  }

  /// מבטל בקשת מיקוד ממתינה. חובה בעזיבת מסך העיון: בלי זה הבקשה שורדת עד
  /// שאזור הקריאה נרשם, ואז חוטפת את הפוקוס משדה קלט שהמשתמש כבר מקליד בו
  /// במסך אחר (בולט בתוסף — ה-WebView הוא חלון OS ש-Flutter אינו רואה).
  void cancelPendingTabContentFocus() {
    _pendingTabContentFocus = null;
  }

  /// ממקד את אזור הקריאה של הטאב הפעיל (אם נרשם). מחזיר true אם נמצא ומופעל.
  /// אם התוכן עדיין לא נרשם, הבקשה נזכרת ותבוצע ברגע הרישום.
  /// מתחת לחלון פתוח הבקשה נזכרת ומבוצעת כשהחלון נסגר: הסמן נשאר בחלון (#8051).
  bool requestTabContentFocus(Object tabKey) {
    final requester = _tabContentFocusRequesters[tabKey];
    if (requester == null || _dialogOwnsFocus) {
      _pendingTabContentFocus = tabKey;
      return false;
    }
    _pendingTabContentFocus = null;
    requester();
    return true;
  }

  /// רישום FocusNode של תוכן ספר (נקרא מ-TextBookViewerBloc)
  void registerBookContentFocusNode(FocusNode focusNode) {
    _currentBookContentFocusNode = focusNode;
  }

  /// ביטול רישום FocusNode של תוכן ספר
  void unregisterBookContentFocusNode(FocusNode focusNode) {
    if (_currentBookContentFocusNode == focusNode) {
      _currentBookContentFocusNode = null;
    }
  }

  void requestBookContentFocus({bool requestFocus = true}) {
    final node = _currentBookContentFocusNode;
    if (node == null) return;
    // ספר שעוד נטען: Flutter שומר בקשה על צומת בלי הורה ומבצע אותה כשהספר
    // נבנה, גם מתחת לחלון פתוח (#8051). אחרי הטעינה מסך הספר ממקד את עצמו.
    if (requestFocus && node.parent != null && !_dialogOwnsFocus) {
      node.requestFocus();
    }
    setScreenRestorer(
      restore: () {
        final n = _currentBookContentFocusNode;
        if (n != null && !n.hasFocus && n.canRequestFocus) n.requestFocus();
      },
      canRestore: () => _currentBookContentFocusNode?.canRequestFocus ?? false,
    );
  }

  void registerSettingsFocusRequester(VoidCallback requester) {
    _settingsFocusRequester = requester;
  }

  void unregisterSettingsFocusRequester(VoidCallback requester) {
    if (_settingsFocusRequester == requester) _settingsFocusRequester = null;
  }

  void requestSettingsFocus() {
    // setScreenRestorer מטופל בתוך _requestSettingsFocus עצמה
    _settingsFocusRequester?.call();
  }

  // ── Restore scheduling ─────────────────────────────────────────────────────

  /// השחזור האוטומטי נועד לאירועי חלון של שולחני. במובייל אין אירועים כאלה,
  /// והשחזור רק היה מחזיר פוקוס לשדה טקסט שהמשתמש עזב — ופותח שוב את המקלדת.
  static bool get _autoRestoreEnabled =>
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS;

  /// שחזור לאחר frame אחד — עבור אירועי חלון דיסקרטיים (maximize, fullscreen, restore).
  ///
  /// קריאות מרובות באותו frame מתאחדות לcallback אחד.
  /// השחזור מחשב את [_effectiveRestorer] **בזמן הריצה** (לא snapshot),
  /// כך שאם dialog נסגר לפני שה-callback ירה, הוא ישחזר לבעלי המסך.
  void scheduleRestore() {
    if (!_autoRestoreEnabled) return;
    if (_hasScheduledRestore) return;
    if (_effectiveRestorer == null) return;
    _hasScheduledRestore = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _hasScheduledRestore = false;
      final r = _effectiveRestorer;
      if (r != null && r.canRestore()) r.restore();
    });
  }

  /// שחזור עם debounce — עבור resize רציף.
  ///
  /// מבטל את הטיימר הקודם בכל קריאה וממתין 150ms ללא resize נוסף.
  /// גם כאן [_effectiveRestorer] מחושב **בזמן ריצת הטיימר**, לא בזמן הקריאה.
  void scheduleRestoreDebounced() {
    if (!_autoRestoreEnabled) return;
    _resizeDebounceTimer?.cancel();
    if (_effectiveRestorer == null) return;
    _resizeDebounceTimer = Timer(const Duration(milliseconds: 150), () {
      final r = _effectiveRestorer;
      if (r != null && r.canRestore()) r.restore();
    });
  }

  /// מאפס את כל מצב ה-restorers לצורך בדיקות בלבד.
  ///
  /// אין לקרוא לזה מחוץ לקבצי test.
  // ignore: invalid_use_of_visible_for_testing_member
  void resetForTesting() {
    _screenRestorer = null;
    _dialogRestorers.clear();
    _tabContentFocusRequesters.clear();
    _pendingTabContentFocus = null;
    _libraryHomeHandler = null;
    _libraryHomePending = false;
    _hasScheduledRestore = false;
    _resizeDebounceTimer?.cancel();
    _resizeDebounceTimer = null;
  }

  /// מחזיר את תוצאת canRestore של ה-screen restorer הנוכחי — לצורך בדיקות בלבד.
  // ignore: invalid_use_of_visible_for_testing_member
  bool? screenCanRestoreForTesting() => _screenRestorer?.canRestore();

  /// מריץ שחזור פוקוס סינכרוני מיידי — לצורך בדיקות בלבד.
  ///
  /// מקביל לתוצאה של [scheduleRestore] אחרי frame אחד, ללא צורך ב-pump.
  // ignore: invalid_use_of_visible_for_testing_member
  void restoreNowForTesting() {
    final r = _effectiveRestorer;
    if (r != null && r.canRestore()) r.restore();
  }
}

/// Mixin לדיאלוגים עם שדה קלט: שומר את הפוקוס בשדה לאחר אירועי חלון
/// (maximize/resize). בלעדיו, ה-screen restorer חוטף את הפוקוס למסך שמאחור.
///
/// שימוש: `with DialogFocusRestorerMixin<MyDialog>` + קריאה ל-
/// [registerDialogFocusRestorer] מ-initState. ביטול הרישום אוטומטי ב-dispose.
mixin DialogFocusRestorerMixin<T extends StatefulWidget> on State<T> {
  FocusRestorer? _dialogFocusRestorer;
  late final FocusRepository _dialogFocusRepository = FocusRepository.of(
    context,
  );

  /// רושם את [focusNode] כ-owner של שכבת הדיאלוג. קרא מ-initState.
  void registerDialogFocusRestorer(FocusNode focusNode) {
    _dialogFocusRestorer = _dialogFocusRepository.registerActiveRestorer(
      restore: () {
        if (mounted && focusNode.canRequestFocus) focusNode.requestFocus();
      },
      canRestore: () =>
          mounted &&
          focusNode.canRequestFocus &&
          (ModalRoute.of(context)?.isCurrent ?? false),
    );
  }

  @override
  void dispose() {
    final restorer = _dialogFocusRestorer;
    if (restorer != null) {
      _dialogFocusRepository.unregisterActiveRestorer(restorer);
    }
    super.dispose();
  }
}
