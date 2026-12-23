import 'dart:async';
import 'dart:io' show Platform;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:win32/win32.dart';

/// גבול זמן לקריאה נייטיבית. ה-flush רץ תחת מנעול ה-lifecycle של הדיספצ'ר,
/// וקריאה תקועה הייתה מקפיאה גם השהיה/החייאה של תוספים.
const Duration _focusCallTimeout = Duration(seconds: 3);

/// האם הפלטפורמה זקוקה להעברת פוקוס מפורשת אל ה-WebView של תוסף.
///
/// במגע הפוקוס עובר בנגיעה עצמה, והעברה מפורשת בפתיחת טאב הייתה פותחת
/// מקלדת רכה שהמשתמש לא ביקש. בעיית ה-visual hosting היא של שולחן העבודה.
bool supportsPluginKeyboardFocusHandoff(TargetPlatform platform) =>
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.linux ||
    platform == TargetPlatform.macOS;

/// האם להעביר עכשיו את פוקוס המקלדת אל מופע של תוסף.
///
/// [isBackground] - מופע רקע (WebView בלתי-נראה)
/// [hasController] - ה-WebView נרשם וחי
/// [isVisible] - המופע מוצג בטאב העיון הפעיל
/// [isSuspended] - ה-WebView מוקפא (המשתמש עזב את הטאב)
/// [readerScreenVisible] - מסך העיון עצמו גלוי
/// [platformNeedsHandoff] - ראה [supportsPluginKeyboardFocusHandoff]
/// [appIsActive] - חלון האפליקציה בחזית
/// [flutterOwnsKeyboard] - ראה [flutterOwnsKeyboardNow]
///
/// מופע רקע חי בחלון בלתי-נראה, ומופע שאינו מוצג היה חוטף את המקלדת מהטאב
/// שהמשתמש רואה בפועל. פוקוס נייטיבי אינו מכבד scope של דיאלוג או של חלונית
/// אחרת, ולכן כשה-UI של Flutter מחזיק את המקלדת אין לגעת בה.
bool shouldMoveKeyboardFocusToPlugin({
  required bool isBackground,
  required bool hasController,
  required bool isVisible,
  required bool isSuspended,
  required bool readerScreenVisible,
  required bool platformNeedsHandoff,
  required bool appIsActive,
  required bool flutterOwnsKeyboard,
}) {
  if (isBackground || !hasController || !platformNeedsHandoff) return false;
  if (!appIsActive || flutterOwnsKeyboard) return false;
  return isVisible && readerScreenVisible && !isSuspended;
}

/// האם כדאי לזכור בקשת פוקוס שלא ניתן לבצע כרגע.
///
/// המופע הנכון אך עדיין לא מוכן (ה-WebView נוצר אחרי פתיחת הטאב, ו-resume
/// מתרחש תחת מנעול אסינכרוני) — הבקשה תתבצע ברגע שיהיה מוכן. מופע רקע או
/// מופע שאינו מוצג לא יקבל פוקוס גם בהמשך, ולכן אין מה לזכור.
bool shouldRememberKeyboardFocusRequest({
  required bool isBackground,
  required bool isVisible,
  required bool readerScreenVisible,
  required bool platformNeedsHandoff,
}) {
  if (isBackground || !platformNeedsHandoff) return false;
  return isVisible && readerScreenVisible;
}

/// האם [context] יושב בתוך שדה טקסט. הפוקוס של `TextField` יורד ל-`Focus`
/// פנימי, ולכן `EditableText` נמצא בשרשרת האבות ולא ב-widget עצמו.
@visibleForTesting
bool contextIsInsideTextInput(BuildContext? context) =>
    context?.findAncestorWidgetOfExactType<EditableText>() != null;

/// האם [context] יושב בתוך חלון קופץ — דיאלוג או תפריט. דיאלוג של כפתורים
/// בלבד אינו מחזיק שדה טקסט, אבל Esc/Enter/Tab שלו מתים אם המקלדת תעבור.
@visibleForTesting
bool contextIsInsidePopupRoute(BuildContext? context) =>
    context != null && ModalRoute.of(context) is PopupRoute;

/// האם ה-UI של Flutter מחזיק כרגע את המקלדת — שדה טקסט פעיל או חלון קופץ.
bool flutterOwnsKeyboardNow() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  return contextIsInsideTextInput(context) ||
      contextIsInsidePopupRoute(context);
}

/// מחזיר את המקלדת של המערכת ל-Flutter כשה-UI שלו לוקח אותה, תוך [window].
///
/// קיצור שהועבר מתוסף (Ctrl+L) פותח דיאלוג, אבל הפוקוס הנייטיבי נשאר
/// ב-WebView וההקשות לא מגיעות לשדה עד קליק (#3759).
void returnKeyboardToFlutterWhenItOwnsIt({
  Duration window = const Duration(seconds: 2),
  @visibleForTesting VoidCallback? returnKeyboard,
}) {
  final reclaim =
      returnKeyboard ??
      (!kIsWeb && Platform.isWindows ? _focusFlutterViewWin32 : null);
  if (reclaim == null) return;
  final focusManager = FocusManager.instance;
  Timer? timeout;
  late final VoidCallback check;
  check = () {
    if (!flutterOwnsKeyboardNow()) return;
    focusManager.removeListener(check);
    timeout?.cancel();
    reclaim();
  };
  focusManager.addListener(check);
  timeout = Timer(window, () => focusManager.removeListener(check));
  check();
}

/// להחלפה בבדיקות של [returnKeyboardToFlutter].
@visibleForTesting
VoidCallback? debugReturnKeyboardToFlutter;

/// מחזיר עכשיו את המקלדת של המערכת ל-Flutter, אם WebView מחזיק אותה (Windows).
/// חלון של Flutter שנפתח לוקח את המקלדת (#8051); בלי זה ההקשות הולכות לתוסף.
void returnKeyboardToFlutter() {
  final reclaim =
      debugReturnKeyboardToFlutter ??
      (!kIsWeb && Platform.isWindows ? _focusFlutterViewWin32 : null);
  reclaim?.call();
}

/// הפוקוס של ה-WebView יושב בחלון-בן של החלון העליון; מעבירים אותו ל-view.
void _focusFlutterViewWin32() {
  final focused = GetFocus();
  if (focused.isNull) return;
  using((arena) {
    final view = FindWindowEx(
      GetAncestor(focused, GA_ROOT),
      null,
      arena.pcwstr('FLUTTERVIEW'),
      null,
    ).value;
    if (!view.isNull && view.address != focused.address) SetFocus(view);
  });
}

@visibleForTesting
const MethodChannel macKeyboardFocusChannel = MethodChannel(
  'otzaria/keyboard_focus',
);

/// מחזיר את המקלדת של המערכת ל-Flutter בחלון [viewId] אחרי שהתוסף ירד מהמסך.
///
/// ב-macOS ה-WKWebView נשאר first responder, ו-⌘W נבלע עד קליק (#2945). הצד
/// הנייטיבי נוגע רק ב-responder של WebView, ולכן שדה טקסט של Flutter לא נפגע.
void returnKeyboardFromHiddenPluginWebView(int viewId) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return;
  unawaited(
    macKeyboardFocusChannel
        .invokeMethod<void>('reclaimFromWebView', {'viewId': viewId})
        .catchError((Object e) {
          debugPrint('returnKeyboardFromHiddenPluginWebView failed: $e');
        }),
  );
}

/// האם חלון האפליקציה בחזית. Alt-Tab בזמן טעינת תוסף לא יגרור העברת פוקוס.
bool appIsActiveNow() {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

/// שם ערוץ ה-platform view של `flutter_inappwebview_windows` עבור [viewId].
@visibleForTesting
String customPlatformViewChannelName(Object viewId) =>
    'com.pichillilorenzo/custom_platform_view_$viewId';

/// בווינדוס `InAppWebViewController.requestFocus` אינו ממומש (זורק
/// `UnimplementedError`, וגם אין לו מטפל נייטיבי בערוץ ה-controller) —
/// המימוש שם חי על ערוץ ה-platform view.
@visibleForTesting
bool usesPlatformViewFocusChannel(TargetPlatform platform) =>
    platform == TargetPlatform.windows;

/// שם המתודה הנייטיבית שמעבירה את הפוקוס אל ה-WebView.
@visibleForTesting
const String kPlatformViewRequestFocusMethod = 'requestFocus';

/// שם המתודה הנייטיבית שמעבירה את הפוקוס רק אם פוקוס המקלדת של Win32 אינו
/// כבר בחלון הקלט של אותו מופע. מחזירה האם נשלח MoveFocus.
@visibleForTesting
const String kPlatformViewRequestFocusIfNeededMethod = 'requestFocusIfNeeded';

/// מעביר את פוקוס המקלדת של המערכת אל ה-WebView של תוסף.
///
/// ה-WebView של תוסף אינו חלק מעץ הפוקוס של Flutter: בווינדוס הוא מוצג
/// ב-visual hosting, והקשות מגיעות אליו רק אחרי העברת פוקוס נייטיבית
/// (`MoveFocus`) — שקורית מעצמה רק בלחיצת עכבר. בלי הקריאה כאן, פתיחת תוסף
/// משאירה את המקלדת מחוץ לדף ואי אפשר להקליד בו עד קליק.
class PluginWebViewFocus {
  const PluginWebViewFocus._();

  /// מבקש פוקוס מקלדת ל-[controller]. מחזיר האם הבקשה הועברה בהצלחה —
  /// לא האם הפוקוס אכן עבר (הצד הנייטיבי בולע HRESULT כושל).
  /// כשל אינו נזרק: פוקוס הוא נוחות, לא תקינות.
  ///
  /// [trustPageFocus] - האם מותר לדלג על ההעברה כשהמופע כבר ממוקד.
  /// MoveFocus שמגיע אחרי קליק מבטל את הפוקוס שהקליק נתן, וההקלדה נשברת
  /// (upstream #2736) — ולכן כברירת מחדל מדלגים.
  ///
  /// בווינדוס הבדיקה נייטיבית ולכל מופע: האם פוקוס המקלדת של Win32 נמצא
  /// בחלון הקלט ש-WebView2 יצר תחת חלון המארח של **אותו** מופע. עדות הדף על
  /// עצמו אינה קבילה שם: אחרי שה-WebView הוסתר והוצג שוב (השהיה והחייאה —
  /// מעבר טאב, יציאה ממסך העיון) הדף מקבל `focus`, `document.hasFocus()`
  /// מחזיר `true` ו-WebView2 אף מדווח GotFocus, אבל הפוקוס נשאר על חלון
  /// המארח עצמו ואף הקשה אינה מגיעה עד MoveFocus או קליק. קליק שהועבר
  /// ל-WebView מחזיר את הפוקוס לחלון הקלט עוד לפני שהקריאה שלו חוזרת, ולכן
  /// הבדיקה מבחינה בין השניים בכל תזמון של ההחייאה. הבדיקה וההעברה נעשות
  /// יחד, ב-thread של הפלטפורמה.
  ///
  /// בשאר הפלטפורמות נשאלת עדות הדף (`document.hasFocus()`).
  ///
  /// אחרי שחלון האפליקציה חוזר ממיזעור מעבירים בלי בדיקה (false): נמדד
  /// שהדף מדווח פוקוס ואף הקשה אינה מגיעה אליו, והבדיקה הנייטיבית עוד לא
  /// נמדדה במסלול הזה.
  static Future<bool> request(
    InAppWebViewController controller, {
    bool trustPageFocus = true,
  }) async {
    final viaPlatformView = usesPlatformViewFocusChannel(defaultTargetPlatform);
    if (!viaPlatformView &&
        trustPageFocus &&
        await _pageAlreadyHasFocus(controller)) {
      return true;
    }
    try {
      if (viaPlatformView) {
        final viewId = controller.getViewId();
        // ערוץ ה-platform view נקרא תמיד על ה-textureId, שהוא מספר. עם
        // keepAlive/headless ה-viewId הוא מזהה אחר — ואז אין ערוץ כזה.
        if (viewId is! int) return false;
        await MethodChannel(customPlatformViewChannelName(viewId))
            .invokeMethod<Object?>(
              trustPageFocus
                  ? kPlatformViewRequestFocusIfNeededMethod
                  : kPlatformViewRequestFocusMethod,
            )
            .timeout(_focusCallTimeout);
        return true;
      }
      final took = await controller.requestFocus().timeout(_focusCallTimeout);
      return took ?? false;
    } catch (e) {
      debugPrint('PluginWebViewFocus: request failed: $e');
      return false;
    }
  }

  static Future<bool> _pageAlreadyHasFocus(
    InAppWebViewController controller,
  ) async {
    try {
      final result = await controller
          .evaluateJavascript(source: 'document.hasFocus()')
          .timeout(_focusCallTimeout);
      return result == true;
    } catch (e) {
      // לא ידוע — ממשיכים להעברה; ההנחה השמרנית היא שהדף אינו במיקוד.
      return false;
    }
  }
}
