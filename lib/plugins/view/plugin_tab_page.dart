import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_manifest_validator.dart';

import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:collection';

import 'package:path/path.dart' as p;
import 'package:otzaria/core/messages/plugin_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/services/plugin_fonts.dart';
import 'package:otzaria/plugins/services/plugin_page_launcher.dart';
import 'package:otzaria/plugins/services/plugin_process_recovery.dart';
import 'package:otzaria/plugins/services/plugin_restore_state_store.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/widgets/misc/middle_click_autoscroll.dart';
import 'package:otzaria/plugins/view/plugin_dev_error_view.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/services/plugin_crash_guard.dart';
import 'package:otzaria/plugins/services/plugin_deep_link_policy.dart';
import 'package:otzaria/plugins/services/plugin_host_shortcuts.dart';
import 'package:otzaria/plugins/services/plugin_webview_focus.dart';
import 'package:otzaria/plugins/services/plugin_webview_failure_log.dart';
import 'package:otzaria/plugins/view/plugin_crashed_view.dart';
import 'package:otzaria/plugins/view/plugin_data_folder_unwritable_view.dart';
import 'package:otzaria/plugins/view/plugin_webview2_missing_view.dart';
import 'package:otzaria/plugins/view/plugin_webview_failed_view.dart';
import 'package:otzaria/plugins/services/windows_arch_info.dart';
import 'package:otzaria/plugins/view/plugin_drop_guard_script.dart';
import 'package:otzaria/plugins/view/plugin_webrtc_block_script.dart';
import 'package:otzaria/plugins/view/plugin_sdk_scripts.dart';
import 'package:otzaria/plugins/view/plugin_webview_host.dart';
import 'package:otzaria/plugins/view/plugin_linkify_script.dart';
import 'package:otzaria/plugins/view/plugin_load_generation.dart';
import 'package:otzaria/plugins/view/widgets/plugin_webview_focus_restorer.dart';
import 'package:otzaria/plugins/services/plugin_download_handler.dart';
import 'package:otzaria/plugins/services/plugin_webview_permission_gate.dart';
import 'package:otzaria/plugins/view/plugin_runtime_permission_prompt.dart';
import 'package:otzaria/plugins/services/plugin_webview_settings_updater.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/utils/ui/fullscreen_helper.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/view/tab_swipe_detector.dart';
import 'package:otzaria/plugins/services/plugin_text_reader_registry.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';

/// קוד JS שמעדכן בתוסף את רשימת קיצורי התוכנה שהוא מעביר חזרה.
@visibleForTesting
String buildSetHostShortcutsScript(List<PluginHostShortcut> shortcuts) =>
    'window.__otzariaSetHostShortcuts && window.__otzariaSetHostShortcuts('
    '${jsonEncode(shortcuts.map((s) => s.toJson()).toList())});';

/// האם אירוע כשל היצירה שייך לטאב הזה.
@visibleForTesting
bool shouldHandleCreationFailure({
  required Key? failureKey,
  required Key expectedKey,
  required String? failureUrl,
  required String expectedUrl,
  required bool isCreated,
  required bool alreadyFailed,
}) {
  if (isCreated || alreadyFailed) return false;
  if (failureKey != null) return failureKey == expectedKey;
  if (failureUrl == null || failureUrl.isEmpty) return true;
  return failureUrl == expectedUrl;
}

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

/// ה-WebView ומעליו מחוון טעינה. רשימת הילדים קבועה, כך שהסתרת המחוון אינה
/// מחליפה את ההורה של ה-WebView — החלפה כזו הורסת אותו וטוענת מאפס.
///
/// ב-Windows וב-Linux ה-WebView מקבל את הקלט דרך Listener ואינו משתתף בזירת
/// המחוות, ולכן גלילה אופקית בתפריט של תוסף העבירה גם כרטיסייה (issue #3640).
/// בתחילת מחוות מגע או לוח מגע נשאל הדף ([scrollsHorizontallyAt]) אם מתחת
/// לנקודה יש אלמנט שנגלל לרוחב. ההחלקה אינה ממתינה לתשובה; "כן" על מחווה
/// שעדיין נמשכת מחזיר אותה לכרטיסייה ([TabSwipeDetector.yieldToContent]).
@visibleForTesting
Widget buildPluginTabBody({
  required Widget webView,
  required bool loading,
  bool creationDelayed = false,
  Future<bool> Function(Offset position)? scrollsHorizontallyAt,
}) => Stack(
  fit: StackFit.passthrough,
  children: [
    switch ((defaultTargetPlatform, scrollsHorizontallyAt)) {
      (TargetPlatform.windows || TargetPlatform.linux, final query?) => Builder(
        builder: (context) {
          void ask(int pointer, Offset position) => query(position).then(
            (scrolls) {
              if (scrolls && context.mounted) {
                TabSwipeDetector.yieldToContent(context, pointer);
              }
            },
            onError: (_) {},
          );
          return Listener(
            onPointerDown: (event) {
              if (event.kind == PointerDeviceKind.touch) {
                ask(event.pointer, event.localPosition);
              }
            },
            onPointerPanZoomStart: (event) =>
                ask(event.pointer, event.localPosition),
            child: webView,
          );
        },
      ),
      _ => webView,
    },
    Visibility(
      visible: loading || creationDelayed,
      child: LoadingIndicator(
        message: creationDelayed
            ? 'הפעלת התוסף מתעכבת. אפשר להמשיך להשתמש בשאר התוכנה בזמן ההמתנה.'
            : null,
      ),
    ),
  ],
);

class PluginTabPage extends StatefulWidget {
  final InstalledPlugin plugin;
  final TextBookTab? readerTab;

  /// מזהה המופע של הטאב (ToolTab.instanceId) — מזהה את הרישום של הדף הזה
  /// אצל PluginRuntimeDispatcher, לצד מופעים נוספים של אותו תוסף.
  final String instanceId;

  /// `false` במופע נוסף (`plugin.openSelf` עם `newTab`): אינו יעד של פתיחה רגילה.
  final bool isPrimary;

  const PluginTabPage({
    super.key,
    required this.plugin,
    required this.instanceId,
    this.isPrimary = true,
    this.readerTab,
  });

  @override
  State<PluginTabPage> createState() => _PluginTabPageState();
}

/// תוצאת בדיקת התנאים המוקדמים ל-WebView לפני הצגת התוסף.
enum _WebViewPrereqStatus {
  /// סביבת ה-WebView מוכנה — אפשר לבנות את ה-WebView.
  ready,

  /// WebView2 Runtime אינו מותקן (Windows) — יש להציג מסך הכוונה להתקנה.
  runtimeMissing,

  /// תיקיית הנתונים של WebView2 חסומה לכתיבה — יש להציג הסבר במקום לתת
  /// ל-WebView2 להעלות דיאלוג מערכת של Edge.
  dataFolderNotWritable,
}

class _PluginTabPageState extends State<PluginTabPage> with PluginWebViewHost {
  // future של בדיקת התנאים המוקדמים. שמור ברמת המופע (לא static) כדי
  // שכפתור "בדוק שוב" יוכל לאפסו (setState(() => _prereqFuture = null))
  // ולהריץ בדיקה מחדש לאחר שהמשתמש התקין את WebView2.
  Future<_WebViewPrereqStatus>? _prereqFuture;

  @override
  InstalledPlugin get plugin => widget.plugin;
  @override
  String get instanceId => widget.instanceId;
  @override
  String get logTag => 'Plugin';
  @override
  BuildContext? get dialogContext => mounted ? context : null;

  int? _viewId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewId = View.of(context).viewId;
  }

  late String localHtmlPath;

  /// נבדק פעם אחת, אסינכרונית (null עד לתשובה): existsSync על דיסק איטי עוצר את
  /// ה-UI לשניות, וכשל חולף בכל build היה מפיל את ה-WebView.
  bool? _entrypointMissing;

  /// צורת העץ של build ננעלת לכל חיי ה-State: מעבר FutureBuilder ↔ ישיר
  /// היה מייצר הורה חדש ל-WebView והורס אותו.
  late final bool _usePrereqGate = _needsWebViewPrerequisites;

  /// GlobalKey ל-InAppWebView — שורד החלפת הורה באותו פריים בלי טעינה מחדש.
  /// מוחלף רק כשה-WebView משוחרר, כדי שהבא ייווצר מאפס.
  GlobalKey _webViewKey = GlobalKey();

  /// ה-WebView שסימון הטעינה שלו כבר בדיסק; רק הוא נבנה.
  GlobalKey? _crashGuardArmedKey;
  bool _crashGuardArming = false;
  Object? _crashGuardOwner;

  /// ה-WebView שוחרר (פינוי או נפילה) וייווצר מחדש כשהמופע יוצג.
  bool _webViewReleased = false;
  PluginRestoreReason? _releaseReason;
  final PluginProcessRecovery _recovery = PluginProcessRecovery();
  bool _crashGaveUp = false;
  bool _crashLostUnsavedChanges = false;
  bool _bootedOnce = false;
  late final _TabInstanceHost _host = _TabInstanceHost(this);

  /// רק לפתיחה הראשונה: בטעינה מחדש הדף הקודם נשאר מוצג עד שהחדש מצויר.
  bool _awaitingFirstBoot = true;
  final _loadGeneration = PluginLoadGeneration();
  bool _hasError = false;

  /// הסיבה לשגיאת הטעינה, להצגה במסך השגיאה (מקל על אבחון בדיווחי משתמשים).
  String? _loadErrorDetails;
  String? _devErrorMessage;

  // השעון מציג חיווי ורושם ללוג אם onWebViewCreated מתעכב.
  Timer? _creationWatchdog;
  bool _creationDelayed = false;

  // כשל היצירה מגיע מהפלאגין כאירוע גלובלי (אין callback על ה-widget).
  StreamSubscription<WindowsWebViewCreationFailure>? _creationFailureSub;
  StreamSubscription<SettingsState>? _settingsSub;
  StreamSubscription<bool>? _fullscreenSub;

  /// קיצורי הניווט שהוזרקו לתוסף, לפי המזהה שה-JS מחזיר.
  Map<String, PluginHostShortcut> _hostShortcuts = const {};
  String? _creationFailure;

  @override
  void initState() {
    super.initState();
    _settingsSub = context.read<SettingsBloc>().stream.listen((state) {
      final controller = webViewController;
      if (controller != null && !mapEquals(state.shortcuts, _lastShortcuts)) {
        unawaited(_pushHostShortcuts(controller));
      }
    });
    if (!DeviceChrome.isMobile) {
      _fullscreenSub = context.read<WindowFullscreenCubit?>()?.stream.listen((
        _,
      ) {
        final controller = webViewController;
        if (controller != null) unawaited(_pushHostShortcuts(controller));
      });
    }
    // For localhost_dev the dev server root IS the entrypoint (e.g. http://localhost:5173/).
    // The manifest entrypoint (e.g. dist/index.html) is the production-build path only.
    localHtmlPath = widget.plugin.isLocalhostDev
        ? widget.plugin.devRootPath!.replaceAll(RegExp(r'/+$'), '')
        : '${widget.plugin.resolvedRootPath}/${widget.plugin.entrypointPath}';
    if (widget.plugin.isLocalhostDev) {
      _entrypointMissing = false;
    } else {
      unawaited(_resolveEntrypointMissing());
    }
    final pluginId = widget.plugin.pluginId;
    final instanceId = widget.instanceId;
    final dispatcher = PluginRuntimeDispatcher.instance;
    // דף שמחליף דף חי של אותו מופע (עדכון התוסף) הוא טעינה חוזרת, לא חדשה.
    _bootedOnce =
        dispatcher.runtimeOf(pluginId, instanceId: instanceId) != null;
    initPluginHost(
      onReload: _reloadFromDisk,
      readerTab: widget.readerTab,
      onWorkStarted: () =>
          dispatcher.beginInstanceWork(pluginId, instanceId: instanceId),
    );
    dispatcher
      ..ensureLifecycleObserver()
      ..registerInstanceHost(
        pluginId,
        _host,
        instanceId: instanceId,
        token: this,
      );
  }

  Future<void> _resolveEntrypointMissing() async {
    final plugin = widget.plugin;
    final entryFile = localHtmlPath;
    final exists = await File(entryFile).exists();
    // ריענון פיתוח שהסתיים בינתיים כבר קבע ערך עדכני.
    if (!mounted || _entrypointMissing != null) return;
    if (!exists && !plugin.isDevelopment) {
      unawaited(logPluginEntrypointMissing(plugin, entryFile));
    }
    setState(() => _entrypointMissing = !exists);
  }

  /// מוריד את ה-WebView מהעץ. המופע נשאר רשום, והבא ייווצר במפתח חדש.
  void _releaseWebView(PluginRestoreReason reason) {
    if (!mounted || _webViewReleased) return;
    adapter.releaseRuntime();
    _creationWatchdog?.cancel();
    _creationWatchdog = null;
    setState(() {
      _webViewReleased = true;
      _releaseReason = reason;
      _webViewKey = GlobalKey();
      webViewController = null;
    });
  }

  /// מקים WebView חדש למופע שהשתחרר. נקרא רק כשהמופע מוצג.
  void _restoreWebView() {
    if (!mounted || !_webViewReleased || _crashGaveUp) return;
    final crashed = _releaseReason == PluginRestoreReason.crashed;
    if (crashed && !_recovery.consume()) {
      setState(() => _crashGaveUp = true);
      return;
    }
    if (crashed) {
      UiSnack.show(
        PluginMessages.pluginRecoveredAfterCrash(
          widget.plugin.name,
          hadUnsavedChanges: _crashLostUnsavedChanges,
        ),
      );
      _crashLostUnsavedChanges = false;
    }
    setState(() {
      _webViewReleased = false;
      _awaitingFirstBoot = true;
    });
  }

  /// התהליך שמריץ את ה-WebView נפל. [kind] — לרישום בלבד.
  void _onWebViewGone(InAppWebViewController controller, String kind) {
    if (!mounted || !isCurrentWebView(controller)) return;
    logPluginWebViewGoneOnce(kind);
    final pluginId = widget.plugin.pluginId;
    final instanceId = widget.instanceId;
    final key = (pluginId: pluginId, instanceId: instanceId);
    _crashLostUnsavedChanges =
        _crashLostUnsavedChanges ||
        PluginUnsavedChangesRegistry.instance.hasUnsavedChanges(key);
    // התהליך של האפליקציה חי — אין כאן קריסה נייטיבית לחסום בהפעלה הבאה.
    _finishCrashGuardLoad(_crashGuardOwner);
    final dispatcher = PluginRuntimeDispatcher.instance;
    final shown = dispatcher.isInstanceShown(key);
    dispatcher.markInstanceReleased(
      pluginId,
      instanceId: instanceId,
      reason: PluginRestoreReason.crashed,
    );
    _releaseWebView(PluginRestoreReason.crashed);
    if (shown) _restoreWebView();
  }

  void _retryAfterCrash() {
    if (!mounted) return;
    _recovery.reset();
    setState(() => _crashGaveUp = false);
    _restoreWebView();
  }

  Future<void> _reloadFromDisk() async {
    if (!mounted) return;
    if (!widget.plugin.isDevelopment) return;

    // במסך שגיאה ה-WebView ירד מהעץ וה-controller מת — ניקוי הדגל בונה
    // WebView חדש שטוען מחדש את נקודת הכניסה, במקום reload על controller מת.
    if (_hasError) {
      setState(() {
        _hasError = false;
        _crashGuardArmedKey = null;
      });
      return;
    }

    // localhost_dev: HMR handles JS/CSS changes automatically.
    // A manual reload clears the cache and reloads the page.
    if (widget.plugin.isLocalhostDev) {
      // במסך שגיאת חיבור אין WebView חי (ה-controller מת) — ניקוי השגיאה בונה
      // WebView חדש שטוען את כתובת השרת מחדש, במקום reload על controller מת.
      if (_devErrorMessage != null) {
        setState(() {
          _devErrorMessage = null;
          _crashGuardArmedKey = null;
        });
        return;
      }
      try {
        await InAppWebViewController.clearAllCache();
      } catch (_) {}
      await webViewController?.reload();
      return;
    }

    try {
      await ensurePackageInfo();
      final manifestFile = File(
        p.join(widget.plugin.resolvedRootPath, 'manifest.json'),
      );
      final manifestExists = await manifestFile.exists();
      if (!mounted) return;
      if (!manifestExists) {
        setState(() => _devErrorMessage = 'קובץ manifest.json חסר בתיקייה.');
        return;
      }
      final manifestStr = await manifestFile.readAsString();
      final manifestJson = jsonDecode(manifestStr);

      // Perform strict manifest validation
      final manifest = PluginManifest.fromJson(manifestJson);

      // תוסף פיתוח פטור מבדיקת תאימות גרסה — כמו במסלול הטעינה
      // (PluginDevLoaderService), כדי לאפשר בדיקה מול גרסאות עתידיות.
      await PluginManifestValidator.validateManifest(
        manifest: manifest,
        directoryPath: widget.plugin.resolvedRootPath,
        skipAppVersionValidation: true,
      );

      if (manifest.id != widget.plugin.pluginId) {
        setState(
          () => _devErrorMessage =
              'מזהה התוסף (id) השתנה.\nמצופה: ${widget.plugin.pluginId}\nנמצא: ${manifest.id}\nשינוי ID דורש התקנה מחדש.',
        );
        return;
      }

      final wasInError = _devErrorMessage != null;

      try {
        await InAppWebViewController.clearAllCache();
      } catch (_) {}

      localHtmlPath = p.join(
        widget.plugin.resolvedRootPath,
        manifest.entrypoint,
      );
      final exists = await File(localHtmlPath).exists();
      if (!mounted) return;
      if (!exists) {
        setState(
          () => _devErrorMessage =
              'קובץ נקודת הכניסה חסר בתיקייה: $localHtmlPath',
        );
        return;
      }
      // אחרי שגיאה יש לבנות WebView חדש (עם סימון חדש), ולא לטעון ב-controller המת.
      final rebuild = wasInError || webViewController == null;
      setState(() {
        _devErrorMessage = null;
        _entrypointMissing = false;
        if (rebuild) _crashGuardArmedKey = null;
      });

      if (rebuild) {
        webViewController = null;
        return;
      }

      await webViewController?.loadUrl(
        urlRequest: URLRequest(url: _entrypointUri),
      );
    } catch (e) {
      webViewController = null;
      if (mounted) {
        setState(() {
          _devErrorMessage = 'שגיאה בלתי צפויה בריענון התוסף: $e';
          _crashGuardArmedKey = null;
        });
      }
    }
  }

  void _onCreationFailure(WindowsWebViewCreationFailure failure) {
    if (!mounted ||
        !shouldHandleCreationFailure(
          failureKey: failure.creationKey,
          expectedKey: _webViewKey,
          failureUrl: failure.requestedUrl,
          expectedUrl: _expectedCreationUrl(),
          isCreated: webViewController != null,
          alreadyFailed: _creationFailure != null,
        )) {
      return;
    }
    _creationWatchdog?.cancel();
    _creationWatchdog = null;
    logPluginWebViewFailure(
      'Plugin WebView creation failed',
      failure.error,
      stackTrace: failure.stackTrace,
      details: {
        'Plugin': widget.plugin.pluginId,
        'EmulatedOnArm': WindowsArchInfo.isEmulatedOnArm ? 'true' : 'false',
      },
      creationFailure: true,
    );
    // הכשל דווח מ-Dart, כלומר התהליך חי; "נסה שוב" יסמן מחדש.
    _finishCrashGuardLoad(_crashGuardOwner);
    setState(() {
      _creationFailure = failure.error.toString();
      _crashGuardArmedKey = null;
    });
  }

  /// הסימון נשמר לפני יצירת ה-WebView, כך שקריסה native ביצירה או בטעינה
  /// משאירה אותו. false כל עוד השמירה בדרך; בסיומה הטאב נבנה מחדש.
  bool _crashGuardArmed() {
    if (_crashGuardArmedKey == _webViewKey) return true;
    if (_crashGuardArming) return false;
    final previousOwner = _crashGuardOwner;
    if (previousOwner != null) {
      _webViewKey = GlobalKey();
      webViewController = null;
      _creationWatchdog?.cancel();
      _creationWatchdog = null;
    }
    final key = _webViewKey;
    final owner = _crashGuardOwner = Object();
    final persisted = PluginCrashGuard.markLoadAttemptIfInitialized(
      widget.plugin.pluginId,
      owner: owner,
    );
    _finishCrashGuardLoad(previousOwner);
    if (persisted == null) {
      _crashGuardArmedKey = key;
      return true;
    }
    _crashGuardArming = true;
    unawaited(
      persisted.then((_) {
        _crashGuardArming = false;
        // אם הטאב נסגר בינתיים, dispose כבר ניקה את הסימון של המופע.
        if (mounted) setState(() => _crashGuardArmedKey = key);
      }),
    );
    return false;
  }

  void _finishCrashGuardLoad(Object? owner) {
    if (owner == null) return;
    unawaited(
      PluginCrashGuard.markLoadSuccess(widget.plugin.pluginId, owner: owner),
    );
  }

  static const _blockedWebsiteNoticeInterval = Duration(seconds: 6);
  DateTime? _lastBlockedWebsiteNoticeAt;

  /// בחלון של הלשונית, לא בחלון שבפוקוס. דף שמנווט בלולאה לאתר חסום לא יציף
  /// בהודעות, ושני השערים (ניווט ובקשה) לא יציגו אותה פעמיים.
  void _showBlockedWebsiteNotice(Uri uri) {
    if (!mounted) return;
    final now = DateTime.now();
    final last = _lastBlockedWebsiteNoticeAt;
    if (last != null && now.difference(last) < _blockedWebsiteNoticeInterval) {
      return;
    }
    _lastBlockedWebsiteNoticeAt = now;
    UiSnack.show(
      PluginMessages.websiteBlocked(uri.host),
      duration: _blockedWebsiteNoticeInterval,
      window: AppWindowKeys.of(context),
    );
  }

  /// מסמך שהשער ביטל עם 204. ב-Windows ה-fork מדווח על הביטול (WebErrorStatus
  /// ConnectionAborted) ככשל במסגרת הראשית של דף התוסף שנשאר, ובלי הסימון הזה
  /// מסך השגיאה היה מחליף תוסף חי.
  DateTime? _blockedDocumentAt;

  void _onBlockedDocument(Uri uri) {
    _blockedDocumentAt = DateTime.now();
    _showBlockedWebsiteNotice(uri);
  }

  /// הכשל הראשון מסוג ביטול אחרי ביטול של השער הוא אותו ביטול, ולא כשל טעינה.
  bool _consumeBlockedDocumentAbort(WebResourceError error) {
    final at = _blockedDocumentAt;
    if (at == null ||
        (error.type != WebResourceErrorType.CONNECTION_ABORTED &&
            error.type != WebResourceErrorType.CANCELLED)) {
      return false;
    }
    _blockedDocumentAt = null;
    return DateTime.now().difference(at) < _blockedWebsiteNoticeInterval;
  }

  WebUri get _entrypointUri =>
      pluginEntrypointUriFor(widget.plugin, localHtmlPath);

  /// ה-URL שהטאב הזה ביקש ליצור — מפתח ההתאמה מול אירוע כשל.
  String _expectedCreationUrl() => _entrypointUri.toString();

  Map<String, String>? _lastShortcuts;

  /// מזריק לתוסף את קיצורי הניווט לפי ההגדרה הנוכחית של המשתמש.
  Future<void> _pushHostShortcuts(InAppWebViewController controller) async {
    final shortcuts = context.read<SettingsBloc>().state.shortcuts;
    final list = PluginHostShortcuts.build(
      shortcuts,
      includeFullscreenToolbarShortcut:
          !DeviceChrome.isMobile &&
          context.read<WindowFullscreenCubit?>()?.state == true,
    );
    _hostShortcuts = {for (final s in list) s.id: s};
    _lastShortcuts = Map.of(shortcuts);
    try {
      await controller.evaluateJavascript(
        source: buildSetHostShortcutsScript(list),
      );
    } catch (e) {
      debugPrint('PluginTabPage: host shortcuts inject failed: $e');
    }
  }

  @override
  void dispose() {
    // סגירת טאב אינה קריסה. סגירת האפליקציה לא מריצה dispose; אותה מכסה
    // PluginCrashGuard.markCleanShutdown ב-onWindowClose.
    _finishCrashGuardLoad(_crashGuardOwner);
    _creationWatchdog?.cancel();
    unawaited(_creationFailureSub?.cancel());
    unawaited(_settingsSub?.cancel());
    unawaited(_fullscreenSub?.cancel());
    final pluginId = widget.plugin.pluginId;
    final instanceId = widget.instanceId;
    final viewId = _viewId;
    disposePluginHost(
      onOwnerClosed: () => PluginPageLauncher.instance.markPageClosed(
        pluginId,
        instanceId: instanceId,
        viewId: viewId,
      ),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.plugin.enabled) {
      return const OtzariaEmptyState(
        icon: FluentIcons.plug_disconnected_24_regular,
        title: 'התוסף כבוי על ידי המשתמש ולא ניתן להציגו.',
      );
    }

    if (_devErrorMessage != null) {
      return PluginDevErrorView(
        plugin: widget.plugin,
        errorMessage: _devErrorMessage!,
      );
    }

    if (_hasError) {
      final details = _loadErrorDetails;
      // הנתיב בבידוד LTR: נתיב עם מקטע עברי בתוך משפט עברי מתהפך.
      return OtzariaErrorState(
        title: 'שגיאה בטעינת הקובץ',
        details:
            '\u2066$localHtmlPath\u2069${details == null ? '' : '\n$details'}',
      );
    }

    if (_entrypointMissing == null) return const SizedBox.shrink();
    if (_entrypointMissing!) {
      return OtzariaErrorState(
        title: 'קובץ הפתיחה של התוסף חסר',
        details: widget.plugin.isDevelopment
            ? '\u2066$localHtmlPath\u2069'
            : '\u2066$localHtmlPath\u2069\n'
                  'אפשר להסיר את התוסף ולהתקין אותו מחדש.',
      );
    }

    // אם בהפעלה הקודמת התוסף הזה הקריס את התוכנה (נשאר ב-PluginCrashGuard),
    // אנחנו לא טוענים אותו אוטומטית — מציגים מסך הסבר עם כפתור "נסה שוב".
    // כשהבאג יתוקן (upstream או דרך עדכון WebView2), הטעינה הראשונה
    // המוצלחת תקרא ל-markLoadSuccess ותסיר את הסימון לבד.
    if (PluginCrashGuard.isBlocked(widget.plugin.pluginId)) {
      return PluginCrashedView(
        pluginId: widget.plugin.pluginId,
        pluginName: widget.plugin.name,
        onRetry: () {
          if (mounted) setState(() {});
        },
      );
    }

    if (_usePrereqGate) {
      return FutureBuilder<_WebViewPrereqStatus>(
        future: _prereqFuture ??= _resolveWebViewPrerequisites(),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LoadingIndicator();
          }
          if (snapshot.hasError) {
            debugPrint('WebView prerequisites init error: ${snapshot.error}');
            return OtzariaErrorState(
              title: 'שגיאה באתחול סביבת הדפדפן',
              details: snapshot.error,
            );
          }
          if (snapshot.data == _WebViewPrereqStatus.dataFolderNotWritable) {
            return PluginDataFolderUnwritableView(
              folderPath: WebViewEnvironmentHolder.unwritableDataFolder ?? '',
              onRetry: () {
                if (!mounted) return;
                setState(() => _prereqFuture = null);
              },
            );
          }
          if (snapshot.data == _WebViewPrereqStatus.runtimeMissing) {
            return PluginWebView2MissingView(
              onRetry: () {
                if (!mounted) return;
                // מרעננים גם את מערכת התוספים: אם WebView2 הותקן בינתיים,
                // הסנכרון מחדש מאפשר למופעי הרקע העצלים לקום בלי הפעלה מחדש.
                pluginSystemBloc.add(RefreshPlugins());
                setState(() => _prereqFuture = null);
              },
            );
          }
          return _buildWebView();
        },
      );
    }

    return _buildWebView();
  }

  /// משגר קישור `otzaria://` שנלחץ בדף התוסף — רק בלחיצת משתמש אמיתית.
  Future<void> _dispatchPluginDeepLink(
    Uri uri,
    NavigationAction navigationAction,
  ) async {
    if (!mounted) return;
    final target = PluginDeepLinkPolicy.dispatchUriForUserNavigation(
      uri,
      navigationAction,
    );
    if (target == null) return;
    final sourceWindow = context
        .getInheritedWidgetOfExactType<AppWindowScope>()
        ?.keys;
    await sourceWindow?.mainWindowScreen.currentState?.handleInternalDeepLink(
      target.toString(),
    );
  }

  Widget _buildWebView() {
    if (_crashGaveUp) {
      return PluginWebViewFailedView(
        pluginName: widget.plugin.name,
        kind: PluginWebViewFailureKind.crashed,
        onRetry: _retryAfterCrash,
      );
    }
    if (_webViewReleased) return const SizedBox.expand();
    if (_creationFailure != null) {
      return PluginWebViewFailedView(
        pluginName: widget.plugin.name,
        errorDetails: _creationFailure,
        isEmulatedOnArm: WindowsArchInfo.isEmulatedOnArm,
        onRetry: () {
          if (!mounted) return;
          setState(() => _creationFailure = null);
        },
      );
    }

    final contentBlockers = pluginContentBlockers;
    if (contentBlockers == null) return const SizedBox.shrink();
    if (!_crashGuardArmed()) return const LoadingIndicator();
    final crashGuardOwner = _crashGuardOwner;
    final webViewKey = _webViewKey;
    bool currentAttempt() =>
        mounted &&
        identical(_webViewKey, webViewKey) &&
        identical(_crashGuardOwner, crashGuardOwner);

    if (_creationWatchdog == null && webViewController == null) {
      _creationDelayed = false;
      // יצירה ראשונה של WebView2 יכולה לכלול הפעלה קרה של תהליך הדפדפן.
      final timeout = Duration(seconds: Platform.isWindows ? 60 : 20);
      _creationWatchdog = Timer(timeout, () {
        if (!currentAttempt()) return;
        setState(() => _creationDelayed = true);
        logPluginWebViewFailure(
          'Plugin WebView never created (silent blank)',
          'onWebViewCreated did not fire within ${timeout.inSeconds}s',
          details: {'Plugin': widget.plugin.pluginId},
        );
      });
      _creationFailureSub ??= WindowsWebViewCreationFailures.stream.listen(
        _onCreationFailure,
      );
    }
    final webView = InAppWebView(
      key: _webViewKey,
      webViewEnvironment: WebViewEnvironmentHolder.environment,
      initialUrlRequest: widget.plugin.isLocalhostDev
          ? null
          : URLRequest(url: _entrypointUri),
      onLoadResourceWithCustomScheme: (_, request) =>
          servePluginResource(request.url),
      initialSettings: buildPluginTabWebViewSettings(
        isDevelopment: widget.plugin.isDevelopment,
        contentBlockers: contentBlockers,
        consoleMessageLevels: pluginConsoleMessageLevels,
      ),
      gestureRecognizers: pluginTabWebViewGestureRecognizers(
        isTouchPlatform: Platform.isAndroid || Platform.isIOS,
      ),
      // Stub SDK — injected BEFORE any page JS runs
      initialUserScripts: UnmodifiableListView<UserScript>([
        UserScript(
          source: pluginSdkStubScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
        buildPluginDropGuardScript(),
        buildPluginWebRtcBlockScript(),
        buildPluginLinkifyScript(auto: widget.plugin.manifest.autoLinkify),
      ]),
      onShowFileChooser: verifyPluginFileChooser,
      onWebViewCreated: (controller) {
        if (!currentAttempt()) return;
        if (_creationDelayed) setState(() => _creationDelayed = false);
        _creationWatchdog?.cancel();
        unawaited(_creationFailureSub?.cancel());
        _creationFailureSub = null;
        final attached = attachPluginController(controller, _entrypointUri, () {
          controller.addJavaScriptHandler(
            handlerName: 'otzaria_escape_pressed',
            callback: (_) {
              if (!mounted) return;
              if (context.read<WindowFullscreenCubit>().state) {
                FullscreenHelper.toggleFullscreen(context, false);
              }
            },
          );
          controller.addJavaScriptHandler(
            handlerName: 'otzaria_host_shortcut',
            callback: (args) {
              if (!mounted || args.isEmpty) return;
              final shortcut = _hostShortcuts[args.first];
              if (shortcut != null && PluginHostShortcuts.dispatch(shortcut)) {
                returnKeyboardToFlutterWhenItOwnsIt();
              }
            },
          );
        });
        if (!attached) {
          // bridge.register נכשל — התהליך חי, לא קריסה native. מנקים גם את
          // ה-canary של ה-crash guard.
          _finishCrashGuardLoad(crashGuardOwner);
          _loadErrorDetails = lastAttachError;
          if (mounted) setState(() => _hasError = true);
        }
      },
      onDownloadStarting: PluginDownloadHandler.onDownloadStarting,
      onPermissionRequest: (controller, request) {
        final page = adapter.pageToken;
        final dispatcher = PluginRuntimeDispatcher.instance;
        final source = (
          pluginId: widget.plugin.pluginId,
          instanceId: instanceId,
        );
        return PluginWebViewPermissionGate.respond(
          plugin: widget.plugin,
          request: request,
          registry: pluginRegistryRepository,
          askUser: (plugin, permission) =>
              askPluginRuntimePermission(dialogContext, plugin, permission),
          isCurrent: () =>
              currentAttempt() &&
              isCurrentWebView(controller) &&
              adapter.isCurrentPage(page) &&
              dispatcher.isInstanceShown(source) &&
              canAskPluginRuntimePermission(context),
          returnFocus: () => dispatcher.requestKeyboardFocus(
            source.pluginId,
            instanceId: source.instanceId,
          ),
        );
      },
      // WebView2 מריץ otzaria:// דרך מטפל הפרוטוקול של המערכת אם האירוע אינו
      // מבוטל — עקיפה של המדיניות כאן. הביטול הוא רשת ביטחון בלבד: ההחלטה
      // מתקבלת ב-shouldOverrideUrlLoading, שנורה לפניו.
      onLaunchingExternalUriScheme: (controller, request) async =>
          LaunchingExternalUriSchemeResponse(cancel: true),
      shouldOverrideUrlLoading: (controller, navigationAction) =>
          pluginNavigationPolicy(
            navigationAction,
            onDeepLink: (uri, action) async {
              if (currentAttempt()) await _dispatchPluginDeepLink(uri, action);
            },
            onBlockedWebsite: (uri) {
              if (currentAttempt()) _showBlockedWebsiteNotice(uri);
            },
          ),
      shouldInterceptRequest: (controller, request) => interceptPluginRequest(
        request,
        onBlockedWebsite: (uri) {
          if (currentAttempt()) _onBlockedDocument(uri);
        },
      ),
      onLoadStart: (controller, url) {
        if (!currentAttempt()) return;
        _loadGeneration.invalidate();
        adapter.releaseBookContentPage();
      },
      onLoadStop: (controller, url) async {
        if (!currentAttempt()) return;
        final viewId = View.of(context).viewId;
        final generation = _loadGeneration.begin();
        bool stale() =>
            !currentAttempt() || !_loadGeneration.isCurrent(generation);
        // טעינה מחדש של הדף מאפסת את מצב ה-JS, ואיתו את הדגל שהוא הרים.
        PluginUnsavedChangesRegistry.instance.removeInstance((
          pluginId: widget.plugin.pluginId,
          instanceId: widget.instanceId,
        ));
        PluginRuntimeDispatcher.instance.resetEventOptions(
          widget.plugin.pluginId,
          instanceId: widget.instanceId,
        );
        try {
          // לוכד theme לפני ה-await (context חייב להישמר synchronously)
          final theme = buildThemePayload(context);

          final fontFaceCss = await buildPluginFontFaceCss();
          if (stale()) return;

          // Use cached PackageInfo — avoids async gap crossing a dispose
          final packageInfo =
              PluginWebViewHost.cachedPackageInfo ??
              await PackageInfo.fromPlatform();
          if (stale()) return;
          final permissions = await pluginRegistryRepository
              .getGrantedPermissionNames(widget.plugin.pluginId);
          if (stale()) return;
          String? fallbackCss = fontFaceCss;
          if (pluginFontsFromFileServer) {
            // תוסף עשוי למדוד טקסט ב-plugin.ready, ולכן מחכים לגופנים לפני ה-boot.
            final fontsInstalled = await installPluginFonts(
              controller,
              css: fontFaceCss,
              targets: pluginFontLoadTargets(theme),
            );
            if (stale()) return;
            fallbackCss = fontsInstalled
                ? null
                : await buildPluginFontFaceCss(embedded: true);
          }
          if (stale()) return;
          final fontFaceJson = fallbackCss == null || fallbackCss.isEmpty
              ? null
              : await pluginFontFaceJson(fallbackCss);
          if (stale()) return;
          final restore = PluginRuntimeDispatcher.instance.prepareBootRestore(
            widget.plugin.pluginId,
            instanceId: widget.instanceId,
            firstBoot: !_bootedOnce,
          );
          final bootSource = await pluginBootScript(
            runMode: 'foreground',
            packageInfo: packageInfo,
            permissions: permissions,
            theme: theme,
            reader: switch (widget.readerTab) {
              final tab? => PluginTextReaderRegistry.bookPayload(tab),
              null => null,
            },
            restore: restore.payload,
            fontFaceJson: fontFaceJson,
          );
          if (stale()) return;
          restore.consume();
          final booted = await controller.evaluateJavascript(
            source: bootSource,
          );
          if (stale()) return;
          await adapter.applyBootEventOptions(
            booted,
            isCurrent: () => !stale(),
          );
          if (stale()) return;
          await _pushHostShortcuts(controller);
          if (stale()) return;
          _bootedOnce = true;
          // הטעינה הצליחה עד הסוף (גם ה-stub וגם ה-boot payload הוזרקו).
          // מסירים את התוסף מ-quarantine כדי שהפעלה הבאה תאפשר טעינה רגילה.
          _finishCrashGuardLoad(crashGuardOwner);
          // אם התוסף נטען בזמן שאינו ה-foreground הפעיל — להשהותו מיד, כדי
          // שלא ירוץ ברקע. ההשהיה כאן (אחרי load) ולא ב-registerController
          // כי pause על WebView שעוד לא נטען עלול לקטוע את הטעינה עצמה.
          unawaited(
            PluginRuntimeDispatcher.instance.onForegroundInstanceReady(
              widget.plugin.pluginId,
              instanceId: widget.instanceId,
            ),
          );
          PluginPageLauncher.instance.markPageReady(
            widget.plugin.pluginId,
            viewId: viewId,
            instanceId: widget.instanceId,
            isPrimary: widget.isPrimary,
          );
          if (mounted && _awaitingFirstBoot) {
            setState(() => _awaitingFirstBoot = false);
          }
        } catch (e, st) {
          if (stale()) return;
          // Boot ב-Dart נכשל — התהליך חי, לא קריסה native. מנקים את ה-canary
          // כדי שלא נחסום בהפעלה הבאה תוסף שפשוט החזיר שגיאת אתחול רגילה.
          _finishCrashGuardLoad(crashGuardOwner);
          debugPrint('Plugin [${widget.plugin.pluginId}] boot error: $e\n$st');
          PluginSystemDatabase.instance.writeLog(
            widget.plugin.pluginId,
            'ERROR',
            'Boot failed: $e',
          );
          if (!mounted) return;
          if (widget.plugin.isDevelopment) {
            setState(() => _devErrorMessage = 'שגיאה באתחול התוסף:\n$e');
          } else {
            _loadErrorDetails = 'Boot failed: $e';
            setState(() => _hasError = true);
          }
        }
      },
      onProcessFailed: (controller, detail) => logPluginProcessFailed(detail),
      // Windows: ה-renderer של ה-WebView; iOS/macOS: תהליך התוכן.
      onWebContentProcessDidTerminate: (controller) {
        if (currentAttempt()) _onWebViewGone(controller, 'renderer');
      },
      // Windows: תהליך הדפדפן (כל ה-WebView-ים); Android/Linux: ה-renderer.
      onRenderProcessGone: (controller, detail) {
        if (!currentAttempt()) return;
        _onWebViewGone(
          controller,
          defaultTargetPlatform == TargetPlatform.windows
              ? 'browser'
              : 'renderer',
        );
      },
      onReceivedError: (controller, request, error) {
        if (!currentAttempt()) return;
        if (request.isForMainFrame != false &&
            _consumeBlockedDocumentAbort(error)) {
          return;
        }
        // באנדרואיד גם משאבי משנה מפעילים onReceivedError.
        // רק כשל במסמך הראשי מפיל את התוסף.
        if (request.url.scheme == 'file' ||
            isPluginAssetScheme(request.url.scheme)) {
          if (request.isForMainFrame == false) {
            debugPrint(
              'Plugin [${widget.plugin.pluginId}] subresource load failed: '
              '${request.url} (${error.type}: ${error.description})',
            );
            return;
          }
          _loadErrorDetails = '${error.type}: ${error.description}';
          unawaited(
            PluginSystemDatabase.instance.writeLog(
              widget.plugin.pluginId,
              'ERROR',
              'Entrypoint load failed: ${request.url} — $_loadErrorDetails',
            ),
          );
          // שגיאת רשת/קובץ נתפסה ב-Dart — התהליך חי, לא קריסה native.
          // מנקים את ה-canary כדי שלא נחסום שגיאה רגילה כ"קריסה".
          _finishCrashGuardLoad(crashGuardOwner);
          if (mounted) setState(() => _hasError = true);
          return;
        }
        // localhost_dev: כשל בטעינת ה-main frame = שרת הפיתוח אינו רץ. מציגים
        // מסך מותאם במקום דף השגיאה של הדפדפן (ERR_CONNECTION_REFUSED).
        if (widget.plugin.isLocalhostDev &&
            request.isForMainFrame == true &&
            isPluginDevServerUri(request.url, widget.plugin.devRootPath)) {
          _finishCrashGuardLoad(crashGuardOwner);
          if (mounted) {
            setState(
              () => _devErrorMessage =
                  'שרת הפיתוח אינו זמין בכתובת ${widget.plugin.devRootPath}.\n'
                  'ודא ששרת הפיתוח רץ (למשל: npm run dev) ולחץ "נסה קריאה מחדש".',
            );
          }
        }
      },
      onConsoleMessage: (controller, consoleMessage) =>
          logPluginConsole(consoleMessage),
    );

    // ה-WebView מגיב ללחצן האמצעי בעצמו (Chromium מפעיל שם גלילה אוטומטית
    // משלו), ובלי החסימה היו נפתחים שני עוגנים במקביל.
    return AutoScrollBarrier(
      child: PluginWebViewFocusRestorer(
        onRestore: () => unawaited(
          PluginRuntimeDispatcher.instance.requestKeyboardFocus(
            widget.plugin.pluginId,
            instanceId: widget.instanceId,
          ),
        ),
        child: buildPluginTabBody(
          webView: webView,
          loading: _awaitingFirstBoot,
          creationDelayed: _creationDelayed,
          scrollsHorizontallyAt: _scrollsHorizontallyAt,
        ),
      ),
    );
  }

  /// שואל את הדף אם בנקודה יש אלמנט שנגלל לרוחב (issue #3640).
  Future<bool> _scrollsHorizontallyAt(Offset position) async {
    final controller = webViewController;
    final generation = _loadGeneration.current;
    final scrolls = await controller?.evaluateJavascript(
      source:
          'window.__otzariaScrollsXAt?.(${position.dx}, ${position.dy}) === true',
    );
    return scrolls == true &&
        identical(controller, webViewController) &&
        _loadGeneration.isCurrent(generation);
  }

  static bool get _needsWebViewPrerequisites {
    if (kIsWeb) return false;
    // סביבה שכבר אותחלה (מופע רקע או טאב קודם) מייתרת את הבדיקה — ה-FutureBuilder
    // היה עולה פריים ריק שחושף את מסך הכלים. נבדק כאן ולא בדגל סטטי, כדי
    // ש-restart בתוך התהליך (שמאפס את הסביבה) יאתחל אותה מחדש.
    if (Platform.isWindows && WebViewEnvironmentHolder.environment != null) {
      return false;
    }
    return Platform.isAndroid || Platform.isWindows;
  }

  /// מבצע את בדיקת/אתחול התנאים המוקדמים ל-WebView לפי הפלטפורמה.
  ///
  /// ב-Windows נבדק תחילה אם WebView2 Runtime מותקן; אם לא — מוחזר
  /// [_WebViewPrereqStatus.runtimeMissing] **בלי** לנסות אתחול שייכשל, כדי
  /// שהמשתמש יראה מסך הכוונה להתקנה ולא שגיאה טכנית גולמית.
  static Future<_WebViewPrereqStatus> _resolveWebViewPrerequisites() async {
    if (Platform.isAndroid) {
      // גם הגדרת debugging יכולה לאתחל את המנוע — ממתינים לחימום לפניה.
      await WebViewEnvironmentHolder.initialize();
      await InAppWebViewController.setWebContentsDebuggingEnabled(kDebugMode);
      return _WebViewPrereqStatus.ready;
    }
    if (Platform.isWindows) {
      if (!await WebViewEnvironmentHolder.isRuntimeAvailable()) {
        return _WebViewPrereqStatus.runtimeMissing;
      }
      if (await WebViewEnvironmentHolder.checkDataFolderWritable() != null) {
        return _WebViewPrereqStatus.dataFolderNotWritable;
      }
      await WebViewEnvironmentHolder.initialize(dataFolderChecked: true);
    }
    return _WebViewPrereqStatus.ready;
  }
}

class _TabInstanceHost implements PluginInstanceHost {
  _TabInstanceHost(this._page);
  final _PluginTabPageState _page;

  @override
  void releaseWebView() => _page._releaseWebView(PluginRestoreReason.discarded);

  @override
  void restoreWebView() => _page._restoreWebView();

  @override
  bool get canDiscard =>
      !_page.widget.plugin.isDevelopment && !_page.widget.plugin.isLocalhostDev;
}
