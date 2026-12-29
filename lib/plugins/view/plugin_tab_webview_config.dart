import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/services/plugin_download_handler.dart';
import 'package:otzaria/plugins/services/plugin_webview_settings_updater.dart';

InAppWebViewSettings buildPluginTabWebViewSettings({
  required bool isDevelopment,
  List<ContentBlocker> contentBlockers = const [],
  List<ConsoleMessageLevel>? consoleMessageLevels =
      pluginWarningAndErrorConsoleLevels,
}) {
  return InAppWebViewSettings(
    contentBlockers: contentBlockers,
    consoleMessageLevels: consoleMessageLevels,
    allowFileAccessFromFileURLs: false,
    allowUniversalAccessFromFileURLs: false,
    useShouldOverrideUrlLoading: true,
    useShouldInterceptRequest: true,
    useOnDownloadStart: PluginDownloadHandler.isSupported,
    // ב-Windows ה-status bar של WebView2 מציג את ה-URI בריחוף על קישור
    // ומאפשר לתוסף לכתוב לשם טקסט חופשי (window.status).
    statusBarEnabled: false,
    // ה-WebView אטום ולבן עד שהדף נצבע, ומכסה את רקע הלוח שהמארח מצייר
    // מאחוריו (ColoredBox ב-ToolTabScreen): במצב כהה זה הבהוב לבן בפתיחה.
    // שקוף, כך שעד הצביעה רואים את רקע הלוח. דף שאינו צובע את הגוף יראה אותו.
    transparentBackground: true,
    // זום (צביטת מגע / Ctrl+גלגלת) משנה את סקאלת התוסף בלי דרך גלויה
    // לאיפוס — לכן חסום.
    supportZoom: false,
    pinchZoomEnabled: false,
    // ב-macOS מחוות אחורה/קדימה של WebKit בולעת החלקה אופקית לפני הדף,
    // ואז החלקה בין טאבים לא מגיעה ל-Flutter (issue #3161).
    allowsBackForwardNavigationGestures:
        defaultTargetPlatform != TargetPlatform.macOS,
    cacheEnabled: !isDevelopment,
    // הפורק מנתק והורס renderer מת ומשלים את בקשות ה-JavaScript הממתינות.
    useOnRenderProcessGone: true,
    isInspectable: isDevelopment || kDebugMode,
    resourceCustomSchemes: pluginAssetResourceSchemes,
  );
}

/// בלי recognizer אנכי, הגרירה האופקית של ה-PageView (במובייל, כשיש יותר
/// מטאב אחד) מעכבת את המגע עד השחרור — והתוסף לא נגלל.
Set<Factory<OneSequenceGestureRecognizer>>? pluginTabWebViewGestureRecognizers({
  required bool isTouchPlatform,
}) {
  if (!isTouchPlatform) return null;
  return {
    Factory<VerticalDragGestureRecognizer>(VerticalDragGestureRecognizer.new),
  };
}
