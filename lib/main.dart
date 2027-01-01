/// This is the main entry point for the Otzaria application.
///
/// The application is a Flutter-based digital library system that supports
/// RTL (Right-to-Left) languages, particularly Hebrew.
/// It includes features for dark mode, customizable themes, and local storage management.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/view/safe_mode_controls.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:otzaria/plugins/services/startup_crash_counter.dart';
import 'package:otzaria/plugins/services/webview2_creation_diagnostics.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/app_report/repository/app_report_collector.dart';
import 'package:otzaria/app_report/services/android_anr_source.dart';
import 'package:otzaria/app_report/services/android_hang_monitor.dart';
import 'package:otzaria/app_report/services/app_crash_session.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/services/crash_report_decision.dart';
import 'package:otzaria/app_report/services/crash_report_flow.dart';
import 'package:otzaria/app_report/services/input_focus_diagnostics.dart';
import 'package:otzaria/app_report/services/session_context_snapshot.dart';
import 'package:otzaria/app_report/services/unclean_exit_detector.dart';
import 'package:otzaria/app_report/view/crash_prompt_dialog.dart';
import 'package:otzaria/app.dart';
import 'package:otzaria/app_scope/app_scope_providers.dart';
import 'package:otzaria/app_scope/window_scope_providers.dart';
import 'package:otzaria/core/netfree_certificates.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_library_update_service.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/indexing/services/release_index_builder_cli.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/update/differential/swap_recovery.dart';
import 'package:otzaria/tabs/services/windows_jump_list_service.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:path_provider/path_provider.dart';
import 'package:otzaria/app_bloc_observer.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/data/data_providers/shared_preferences_cache.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_notes.dart';
import 'package:otzaria/library_update/services/startup_recovery_check.dart';

import 'package:otzaria/search/search_engine_library.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/single_instance_lock.dart';
import 'package:otzaria/core/otzaria_capabilities.dart';
import 'package:otzaria/core/data_root_writability_warning.dart';
import 'package:otzaria/core/personal_data_missing_warning.dart';
import 'package:otzaria/core/cli_command.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/sqlite_memory_release.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';
import 'package:otzaria/core/info/app_info_cli.dart';
import 'package:otzaria/core/info/os_version.dart';
import 'package:otzaria/core/info/app_install_timeline.dart';
import 'package:otzaria/core/external_activation_queue.dart';
import 'package:otzaria/core/portable_paths.dart';
import 'package:otzaria/core/portable_host_shortcut.dart';
import 'package:otzaria/core/startup_timeline.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/core/diagnostics/memory_trend.dart';
import 'package:otzaria/core/window_listener.dart';
import 'package:otzaria/core/window_persistence.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/windowing/multiview/multi_view_host.dart';
import 'package:otzaria/core/windowing/last_active_window.dart';
import 'package:otzaria/core/windowing/multiview/cocoa_view_window_native.dart';
import 'package:otzaria/core/windowing/multiview/linux_webview_host.dart';
import 'package:otzaria/core/windowing/multiview/multiview_flag.dart';
import 'package:otzaria/core/windowing/app_quit.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/core/windowing/multiview/view_window_opener.dart';
import 'package:otzaria/core/windowing/multiview/view_window_scope.dart';
import 'package:otzaria/core/windowing/dock_progress_listener.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/core/windowing/windows_touch_keyboard.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:otzaria/pdf_book/utils/pdfium_preload.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_owner.dart';
import 'package:otzaria/tools/calendar/services/notification_service.dart';
import 'package:otzaria/plugins/database/plugin_database_bootstrap.dart';
import 'package:logging/logging.dart';
import 'package:otzaria/update/app_release_version.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:otzaria/theme/system_motion.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/misc/app_cursors.dart';
import 'package:otzaria/widgets/misc/restart_widget.dart';
import 'package:otzaria/core/splash_screen.dart';
import 'package:otzaria/plugins/services/plugin_crash_guard.dart';
import 'package:otzaria/plugins/services/plugin_install_report_service.dart';
import 'package:otzaria/plugins/services/plugin_packager_cli.dart';
import 'package:otzaria/plugins/services/plugin_store_link_parser.dart';
import 'package:otzaria/plugins/services/plugin_protocol_registration_service.dart';
import 'package:otzaria/plugins/utils/plugin_dev_tools_mode.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/core/sentry_event_filter.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

part 'startup/deferred_startup_tasks.dart';
part 'startup/external_activation.dart';
part 'startup/startup_error_log.dart';

// Updated automatically by version update scripts - do not edit manually
const int _latestReleasedBuildNumber = 99803;

/// החלון הראשי. מקור אמת אחד לכל מי שצריך אותו כאן: ה-listener,
/// [WindowPersistence] ו-[AppWindowScope] מקבלים את אותו מופע.
const _appWindow = WindowManagerAppWindowController();

AppWindowListener? _appWindowListener;
const ExternalActivationQueue _externalActivationQueue =
    ExternalActivationQueue();

// מושלם כשהחלון הראשי נחשף אחרי אתחול מוצלח. חימומי המטמון ממתינים לו
// כדי שלא יתחרו בטעינת תוכן הספר הפעיל על ה-main isolate ועל seforim.db.
final _mainWindowRevealedCompleter = Completer<void>();

// מושלם כשבדיקת הקריסה סיימה לקרוא את תיקיית sentry-native. ה-SDK מעבד ושולח
// את ה-envelopes של ההפעלה הקודמת בעלייתו ומוחק אותם, ובעיבוד של breakpad
// (Windows ARM64) ה-minidump נמצא רק שם — לכן [_initializeSentry] ממתין לזה.
final _crashScanCompleter = Completer<void>();

void _markCrashScanDone() {
  if (!_crashScanCompleter.isCompleted) _crashScanCompleter.complete();
}

void _markMainWindowRevealed({required bool bootstrapFailed}) {
  if (!bootstrapFailed && !_mainWindowRevealedCompleter.isCompleted) {
    _mainWindowRevealedCompleter.complete();
    _appWindowListener?.mainWindowRevealed();
    if (!kIsWeb && Platform.isWindows) {
      scheduleMicrotask(
        () =>
            WindowsJumpListService.instance.windowRevealed(AppWindowId.primary),
      );
    }
  }
  StartupTimeline.instance.finishAtReveal();
  NativeIncidentContext.enable();
}

/// macOS בלי ריבוי תצוגות (ה-runner לא הפך את המנוע): חלון יחיד, והסיבה נרשמת ללוג.
Future<void> _runDeferredMacMultiViewStatus(String reason) async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת הסיבה לא תירשם כלל.
  }
  _logNonFatalInitializationError(
    'MacMultiView',
    StateError('Dart windows unavailable, single window: $reason'),
    StackTrace.current,
  );
}

/// Cosmetic: until it finishes, drag handles show the system hand cursor.
Future<void> _runDeferredCursorSetup() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // Continue anyway, or the custom cursor would never be created.
  }
  await AppCursors.ensureInitialized();
}

/// Getter for accessing the window listener from other parts of the app
AppWindowListener? get appWindowListener => _appWindowListener;

/// Application entry point that initializes necessary components and launches the app.
///
/// This function performs the following initialization steps:
/// 1. Sets up custom error handlers
/// 2. Initializes Sentry for error tracking
/// 3. Ensures Flutter bindings are initialized
/// 4. Launches the main application widget
void main(List<String> args) async {
  // debugPrint פזור במאות נקודות קריאה בלי עטיפת kDebugMode; ב-release הפלט
  // עדיין מפורמט ונשלח ל-stdout שאיש לא רואה — מנוטרל כאן במרוכז לכל התוכנה.
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // טיפול בפקודות CLI שאינן דורשות אתחול GUI (כגון אריזת תוסף).
  // חייב לרוץ לפני SentryWidgetsFlutterBinding.ensureInitialized() כדי שלא
  // ייפתח חלון Flutter ולא יתבצע אתחול מסד נתונים מיותר.
  if (await _maybeRunCliCommand(args)) {
    return;
  }
  StartupTimeline.instance.start();
  // נטען ב-isolate עזר במקביל לעלייה; ההמתנה לו בסוף ה-bootstrap.
  if (Platform.isWindows) SearchEngineLibrary.ensureLoaded().ignore();
  // SQLite סינכרוני יכול לחסום גם טיימרים: אין לעקוף את החשיפה עם timeout.
  AttachedLibrariesRepository.portableMigrationGate = () async {
    await _mainWindowRevealedCompleter.future;
    await PortablePaths.retryFailedStartupMigration();
  };
  AttachedLibraryRegistry.startupGate = () async {
    await _mainWindowRevealedCompleter.future;
    await AttachedLibrariesRepository.instance.preparePortablePaths();
  };
  // פתיחת האינדקס קוראת מ-SQLite ומהמנוע סינכרונית: אחרי החשיפה, בלי timeout.
  SeforimBackend.startupGate = () => _mainWindowRevealedCompleter.future;
  // הפורק מריץ את ה-COM ב-thread משלו, ולכן האתחול אינו חוסם ו-timeout מספיק.
  final notificationGate = _mainWindowRevealedCompleter.future.timeout(
    const Duration(seconds: 20),
    onTimeout: () {},
  );
  NotificationService.startupGate = () => notificationGate;
  // סריקת PowerShell כבדה — רק אחרי החשיפה, בלי timeout.
  WebView2CreationDiagnostics.startupGate = () => _mainWindowRevealedCompleter
      .future
      .then((_) => Future<void>.delayed(const Duration(seconds: 5)));

  PluginDevToolsMode.initFromArgs(args);
  PluginSafeMode.initFromArgs(args);
  // שכבות טקסט של ספרים סרוקים שומרות עברית בסדר ויזואלי או ב-Windows-1255;
  // בלי זה חיפוש, העתקה ואינדוקס מקבלים מילים הפוכות או ג'יבריש.
  Pdfrx.normalizeHebrewText = true;
  Pdfrx.decodeLegacyHebrewText = true;
  installPdfiumPreloadGate();

  SentryWidgetsFlutterBinding.ensureInitialized();
  // macOS: המודל נקבע לפני כל קריאה ל-MultiViewMode. סבב ערוץ אחד, עם timeout.
  if (Platform.isMacOS) {
    final reason = await StartupTimeline.instance.phase(
      'macMultiViewHandshake',
      awaitMacRunnerHandshake,
    );
    if (reason != null) unawaited(_runDeferredMacMultiViewStatus(reason));
  }
  // בלי בעלים (binding של בדיקות, macOS בלי handshake) — חלון יחיד.
  if (installWindowingOwner() && Platform.isLinux) {
    installLinuxWebViewHostResolver();
  }

  // אישור קבלה מוקדם לאתר החנות עבור קישורי התקנת תוסף שהגיעו כארגומנטים —
  // נורה כאן, לפני כל אתחול כבד ולפני עליית החלון, כדי שדף החנות יידע תוך
  // שנייה-שתיים שאוצריא קיבלה את הבקשה (גם בעלייה קרה). במופע משני (כשאוצריא
  // כבר רצה) ההמתנה לסיום נעשית לפני exit ב-_runAppBootstrap.
  _sendEarlyInstallAcks(args);

  // מנטרל את ההבהוב המובנה (הפרטי ב-EditableTextState) כדי ש-RtlTextField
  // ינהל אותו בעצמו. ראו "ניהול הבהוב הסמן" ב-rtl_text_field.dart.
  EditableText.debugDeterministicCursor = true;

  // "אפקטי הנפשה" ומשך ההודעות של Windows: קריאה אחת בערוץ, לא חוסמת.
  unawaited(SystemMotion.init());

  unawaited(_runDeferredCursorSetup());

  await StartupTimeline.instance.phase('earlyInit', () async {
    await _initializeDataRootForEarlyLogging();
    await _initializeLogMetadata();
    DeveloperDiagnostics.instance.initFromLaunch(args);
    hierarchicalLoggingEnabled = true;
    await _enqueueExternalActivationArgs(args);
  });

  _installGlobalErrorHandlers();

  if (!kDebugMode) {
    try {
      ErrorLogFile.ensureExists();
    } catch (error, stackTrace) {
      stderr.writeln(
        'Failed to prepare error log file at ${ErrorLogFile.resolvePath()}: $error',
      );
      stderr.writeln(stackTrace);
    }
  }

  unawaited(_initializeSentry());

  await _runAppBootstrap();
}

/// מתקין את מטפלי השגיאות הגלובליים של ה-isolate.
void _installGlobalErrorHandlers() {
  // Set up custom error handlers before Sentry initialization
  // Sentry will automatically wrap these handlers
  FlutterError.onError = (FlutterErrorDetails details) {
    final errorString = details.exceptionAsString();

    // Flutter's desktop accessibility bridge can report stale AXTree nodes.
    if ((Platform.isWindows || Platform.isMacOS || Platform.isLinux) &&
        isFlutterAccessibilityNoise(errorString)) {
      return; // Silently ignore these errors
    }

    // Skip HardwareKeyboard assertion error - happens when window loses focus while
    // a key is held down; onWindowFocus releases stuck keys but filter as fallback
    if (_isIgnorableHardwareKeyboardAssertion(errorString)) {
      return; // Silently ignore - stuck keys are released on window focus
    }

    // Log all other errors normally
    if (kDebugMode) {
      FlutterError.dumpErrorToConsole(details);
    } else {
      _appendUnhandledErrorToLocalLog(
        title: 'FlutterError',
        error: details.exceptionAsString(),
        stackTrace: details.stack,
        details: flutterErrorDetailsForLog(details),
      );
    }
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    final errorString = error.toString();

    // Flutter's desktop accessibility bridge can report stale AXTree nodes.
    if ((Platform.isWindows || Platform.isMacOS || Platform.isLinux) &&
        isFlutterAccessibilityNoise(errorString)) {
      return true; // Silently ignore these errors
    }

    // Skip HardwareKeyboard assertion error - stuck keys are released on window focus
    if (_isIgnorableHardwareKeyboardAssertion(errorString)) {
      return true; // Silently ignore
    }

    // Log all other errors normally
    if (kDebugMode) {
      FlutterError.dumpErrorToConsole(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
        ),
      );
    } else {
      _appendUnhandledErrorToLocalLog(
        title: 'Unhandled Error',
        error: error,
        stackTrace: stack,
      );
    }
    return true;
  };
}

Future<void> _initializeSentry() async {
  // רק אחרי החשיפה ובלי timeout: sentry.dll ו-sentry_init ב-isolate עזר, אבל בניית
  // האפשרויות עדיין קוראת ל-FFI סינכרוני ב-UI (issues #1192, #3422).
  await _mainWindowRevealedCompleter.future;
  // ה-uncloak רץ כ-task נייטיבי על אותו thread; חסימה לפניו משאירה את
  // החלון בלתי-נראה (נמדד גם אחרי שני endOfFrame) — נותנים לו לרוץ קודם.
  await Future<void>.delayed(const Duration(seconds: 2));
  if (Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false) {
    return;
  }
  // תקרה: בדיקת קריסה שנתקעה לא תשבית את הדיווח לצמיתות.
  await _crashScanCompleter.future.timeout(
    const Duration(seconds: 30),
    onTimeout: () {},
  );
  try {
    final info = await PackageInfo.fromPlatform();
    StartupTimeline.instance.mark('sentry:init');
    final currentBuild = int.tryParse(info.buildNumber.trim()) ?? 0;

    await SentryFlutter.init(
      (options) {
        // Use environment variable for DSN, with fallback to default
        options.dsn = const String.fromEnvironment(
          'SENTRY_DSN',
          defaultValue: 'https://79d3003f822fa62bce0c928656308121@o4510914530902016.ingest.us.sentry.io/4510914532868096',
        );
        options.release =
            '${info.appName}@${canonicalAppVersion(info)}+${info.buildNumber}';
        options.nativeDatabasePath = UncleanExitDetector.sentryDatabasePath();
        // Privacy: Do not collect IP addresses and request headers
        options.sendDefaultPii = false;
        // Sentry משמש לדיווח שגיאות בלבד; עסקאות ביצועים אינן נשלחות.
        options.tracesSampleRate = 0.0;

        options.beforeSend = (event, hint) {
          // כל החלונות ב-isolate אחד; החלון הפעיל האחרון מקרב את המקור.
          event.tags = {...?event.tags, 'window': LastActiveWindow.id.value};
          return shouldReportSentryEvent(
                event: event,
                currentBuild: currentBuild,
                latestReleasedBuildNumber: _latestReleasedBuildNumber,
              )
              ? event
              : null;
        };
      },
    );
    StartupTimeline.instance.mark('sentry:initDone');
  } catch (error, stackTrace) {
    if (kDebugMode) {
      debugPrint('Sentry initialization failed: $error\n$stackTrace');
    }
  }
}

Future<void> _runAppBootstrap() async {
  // Windows: ה-mutex ב-runner אוכף מופע יחיד. בלינוקס מדלגים בדיבאג כדי לאפשר כמה מופעים.
  if (Platform.isLinux && !kDebugMode) {
    final isFirstInstance = await StartupTimeline.instance.phase(
      'singleInstance',
      () => SingleInstanceLock.acquire(
        SingleInstanceLock.linuxLockPath(AppPaths.singleInstanceKey()),
      ),
    );
    if (!isFirstInstance) {
      // אם נשלח ack מוקדם לאתר החנות — ממתינים לסיומו לפני היציאה, אחרת
      // התהליך מת לפני שהבקשה יוצאת (לשירות יש timeout פנימי של 10 שניות).
      final ackFuture = _earlyInstallAckFuture;
      if (ackFuture != null) {
        try {
          await ackFuture;
        } catch (_) {}
      }
      exit(0);
    }
  }

  Bloc.observer = AppBlocObserver();

  if (kDebugMode) {
    Logger.root.level = Level.ALL;
    Logger('fwfh').level = Level.INFO;
    Logger('SuperSliverList').level = Level.INFO;
    Logger.root.onRecord.listen((record) {
      debugPrint(
        '${record.level.name}: ${record.loggerName}: ${record.message}',
      );
    });
  }

  // הגדרת window_manager לפני runApp.
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    // נשאר על ה-singleton: אתחול ה-backend קודם לקיומו של כל חלון.
    await StartupTimeline.instance.phase(
      'windowManager',
      windowManager.ensureInitialized,
    );
    if (Platform.isWindows) {
      WindowsTouchKeyboard.instance.install();
      // בעלי דיאלוגי הקבצים מהחלון הראשי; בלי לעכב את העלייה.
      unawaited(
        windowManager.getId().then<void>(
          (hwnd) => DialogOwner.mainWindowHwnd = hwnd,
          onError: (Object e) => debugPrint('main window hwnd failed: $e'),
        ),
      );
    }
    WindowPersistence.splashMode = true;
    // WindowPersistence היא static ואין לה BuildContext — היא מקבלת את
    // אותו מופע שנכנס ל-AppWindowScope, כדי שיהיה מקור אמת אחד.
    WindowPersistence.bindWindow(
      controller: _appWindow,
      geometry: _appWindow,
    );

    await StartupTimeline.instance.phase(
      'windowCloseHandling',
      _installWindowCloseHandling,
    );

    // ה-splash נייטיבי ב-runner והחלון הראשי נשאר מוסתר עד presentMainWindow,
    // שם הוא נחשף ישר בגבולותיו הסופיים — לכן אין כאן waitUntilReadyToShow.
  }

  // ה-scope עוטף את כל העץ כדי שכל widget יוכל להגיע לחלון שהוא יושב בו
  // בלי לפנות ל-singleton גלובלי. היום יש חלון אחד, ולכן הבקר הוא של
  // החלון הראשי; ריבוי חלונות יזריק כאן בקר אחר לכל עץ.
  _maybeScheduleDebugSecondWindow();

  runApp(
    AppWindowScope(
      controller: _appWindow,
      geometry: _appWindow,
      keys: AppWindowKeys.current,
      child: SentryWidget(
        child: RestartWidget(
          child: const AppBootstrap(),
        ),
      ),
    ),
  );
}

/// ערוץ לסגירת חלון ה-splash הנייטיב (ראה windows/linux/macos runner). נתמך בכל
/// פלטפורמות הדסקטופ.
const MethodChannel _splashChannel = MethodChannel('otzaria/splash');

Future<void> _closeNativeSplash() async {
  if (kIsWeb || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    return;
  }
  try {
    await _splashChannel.invokeMethod<void>('close');
  } catch (_) {
    // לא קריטי — חלון ה-splash ייהרס ממילא עם התהליך.
  }
}

/// חשיפת החלון הראשי: מציג את החלון המוסתר (שכבר בגבולותיו הסופיים, עם
/// התוכן שצויר), ממקסם אם נדרש, וסוגר את ה-splash הנייטיב באותו רגע — כך החלון
/// מופיע בבת אחת עם תוכן והסמל הצף מתפוגג, ללא קפיצה וללא פער. נקרא אחרי שהתוכן
/// נחשף ונצבע. חשיפת מסך שגיאת אתחול משאירה את שער עבודות הרקע סגור.
Future<void> presentMainWindow({bool bootstrapFailed = false}) async {
  StartupTimeline.instance.markOnce('presentMainWindow');
  if (kIsWeb || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    _markMainWindowRevealed(bootstrapFailed: bootstrapFailed);
    return;
  }
  try {
    // show/maximize זורקים את ה-swapchain (חלון שקוף עד פריים חדש) — תחת cloak
    // זה בלתי-נראה; החשיפה היא ביטול ה-cloak הנייטיבי ב-flutter_window.cpp.
    if (!kIsWeb && Platform.isWindows && !await _appWindow.isVisible()) {
      try {
        await _splashChannel.invokeMethod<void>('cloak');
      } catch (_) {
        // לא קריטי — בלי cloak נשארת ההתנהגות הקודמת (חשיפה לא-אטומית).
      }
    }
    await _appWindow.show();
    await _appWindow.focus();
    // maximize חייב לקרות *אחרי* show (show מבצע restore לגודל הקודם).
    await WindowPersistence.applyPendingMaximize();
    // חייב אחרי show (setFullScreen על חלון מוסתר מאבד WS_VISIBLE) ואחרי
    // maximize (כדי שיציאה ממסך מלא תחזיר את החלון למצבו הממוקסם).
    await WindowPersistence.applyPendingFullscreen();
    // מכאן והלאה מותר לשמור את גודל החלון.
    WindowPersistence.splashMode = false;
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Present main window', error, stackTrace);
  } finally {
    // הסגירה מבצעת בצד הנייטיבי את ה-uncloak; חייבת לרוץ גם אם שלב הצגה
    // נכשל — אחרת החלון נשאר cloaked (בלתי-נראה) לתמיד.
    await _closeNativeSplash();
    // אחרי אתחול מוצלח, משחרר עבודות רקע גם אם פעולת חלון נכשלה.
    _markMainWindowRevealed(bootstrapFailed: bootstrapFailed);
  }
}

/// אתחול כבד שרץ בזמן שה-splash מוצג.
Future<void> _initializeProcessSingletons() async {
  // שרשרת ההגדרות/חלון חייבת להישאר סדרתית: WindowPersistence קורא את גבולות
  // החלון השמורים מ-Settings.
  Future<void> initSettingsAndWindow() async {
    try {
      await Settings.init(cacheProvider: HiveCache());
    } catch (error, stackTrace) {
      // ה-fallback משנה את מקור ההגדרות; קוד אחר (גיבוי, טיוטות) ניגש
      // ישירות ל-Hive box ויקבל ריק — חובה שהכשל יהיה גלוי בלוג.
      _logNonFatalInitializationError(
        'Settings.init with HiveCache',
        error,
        stackTrace,
      );
      await Settings.init(cacheProvider: SharePreferenceCache());
    }
    // לפני כל קורא של מצב מנותק (עדכונים, תוספים, דיווחים).
    await AppPaths.applyInstallerOfflineMode();

    _clearErrorLogOnVersionChange();
    await AppInstallTimelineStore.recordLaunch(ErrorLogFile.appVersion);

    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      await WindowPersistence.restoreIfAny();
      // מחילים את הגבולות הסופיים כאן — מוקדם, בזמן שה-splash הנייטיב מוצג
      // והחלון הראשי עדיין מוסתר — ולא ברגע החשיפה. החלון נוצר ב-(10,10) על
      // המסך הראשי; אם הגבולות השמורים נמצאים על מסך עם DPI שונה, ה-setBounds
      // משגר WM_DPICHANGED. בכך שמחילים אותו כאן (ולא frame אחד לפני show),
      // המנוע מספיק לעבד את שינוי ה-DPI ולצייר מחדש ב-devicePixelRatio הנכון
      // הרבה לפני שהחלון נחשף — מונע מצב שבו כל הממשק מופיע "מוגדל" כי הוצג
      // לפני שה-DPR התעדכן.
      await WindowPersistence.applyRestoredBounds();
      // גם מסגרת החלון מוגדרת כאן — מוקדם, בעוד החלון מוסתר — ולא ברגע
      // החשיפה: הסתרת ה-title bar (החלון נוצר ב-runner עם WS_OVERLAPPEDWINDOW)
      // משנה את גודל אזור-הלקוח, מה שמאתחל את ה-swapchain של המנוע וזורק את
      // כל התוכן שכבר צויר. כשזה רץ ברגע החשיפה, show() הציג חלון ריק לשבריר
      // שנייה עד שפריים חדש הספיק להתרסטר. כאן השינוי קורה לפני שפריים התוכן
      // הראשון מצויר בכלל — והוא נצבע ישר במסגרת ובגודל הסופיים.
      await _appWindow.setMinimumSize(WindowPersistence.minSize);
      // windowButtonVisibility ברירת מחדל true — חובה false מפורש כדי להסתיר
      // את כפתורי המערכת של macOS (traffic lights) שאחרת יופיעו כפול לצד
      // הכפתורים המותאמים.
      await _appWindow.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
    }
  }

  // loadCerts (קריאת asset קטן) אינו תלוי בהגדרות — רץ במקביל לשרשרת.
  await _timedPhase('certs+settings', () async {
    await Future.wait([loadCerts(), initSettingsAndWindow()]);
  });

  await _timedPhase('initHive', initHive);
  // נתיב הספרייה נרשם לקובץ טקסט שה-uninstaller קורא; ההגדרות עצמן
  // ב-Hive בינארי שאינו נגיש לו (issue #1020).
  unawaited(AppPaths.recordLibraryPathForUninstaller());

  unawaited(_runDeferredNotificationService());
  unawaited(_runDeferredErrorReportFlush());
  unawaited(_runDeferredSqliteMemoryObserver());
  unawaited(_runDeferredWebViewPrewarm());
  unawaited(_runDeferredInputFocusHistory());
  unawaited(_runDeferredSessionContextSnapshot());
  unawaited(_runDeferredMemoryTrend());
  unawaited(_runDeferredOsVersion());
}

/// משחזר עדכון ספרייה שנקטע (marker+backup) לפני פתיחת ה-DB. אימות
/// `quick_check` אחרי דלתא שנקטע (דקות על ספרייה מלאה) נדחה לאחרי החשיפה,
/// ומתחיל רק אחרי שלב "sqlite" — ראו [_runDeferredRecoveryVerification].
Future<StartupRecoveryCheck> _recoverInterruptedLibraryUpdate() async {
  final check = StartupRecoveryCheck(
    readPref: Settings.getValue<String>,
    writePref: (key, value) => Settings.setValue(key, value),
    logError: (title, message) => _appendUnhandledErrorToLocalLog(
      title: title,
      error: message,
      details: const {'Phase': 'initialize', 'Component': 'Library recovery'},
    ),
  );
  await check.run(DatabaseConstants.getDatabasePath());
  return check;
}

Completer<void>? _startupRecoveryVerification;

/// מסתיים כשה-DB אומת אחרי עדכון דלתא שנקטע (או מיד, כשלא נדרש אימות).
/// עבודות שכותבות ל-seforim.db או מחליפות אותו — סנכרון רקע, עדכון ספרייה —
/// ממתינות לו: ה-quick_check מחזיק את הקובץ פתוח ב-isolate, ובווינדוס
/// החלפת קובץ פתוח נכשלת.
Future<void> get startupRecoveryVerified =>
    _startupRecoveryVerification?.future ?? Future.value();

/// נקרא אחרי שלב "sqlite": שם מגולגל ה-journal החם שהדלתא שנקטע השאיר, תחת
/// נעילה בלעדית שעלולה להימשך דקות. quick_check שמתחיל לפני כן נכשל
/// ב-"database is locked".
Future<void> _runDeferredRecoveryVerification(
  StartupRecoveryCheck check,
) async {
  if (!check.hasPendingVerification) return;
  final completer = _startupRecoveryVerification = Completer<void>();
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 15),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — כמו חימומי המטמון.
  }
  try {
    await check.verifyPending();
  } finally {
    completer.complete();
  }
}

/// seforim.db שהוזז לגיבוי זמני בעדכון ספרייה שנהרג באמצע חוזר לספרייה —
/// אחרת היא נראית ריקה והמשתמש מוריד הכול מחדש, על גבי הגיבוי שנשאר.
Future<void> _recoverOrphanedDbBackup() async {
  final libraryPath = Settings.getValue<String>(
    SettingsRepository.keyLibraryPath,
  );
  if (libraryPath == null || libraryPath.isEmpty) return;
  try {
    await EmptyLibraryBloc.recoverOrphanedDbBackup(
      DatabaseConstants.getDatabaseDirectoryPath(),
      onlyIfDbMissing: true,
    );
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Orphaned DB backup recovery',
      error,
      stackTrace,
    );
  }
}

Future<void> _initializeRestartableRuntime() async {
  // שני השחזורים חייבים לרוץ לפני פתיחת ה-DB ולפני בדיקת "ספרייה ריקה".
  // שחזור עדכון ספרייה שנקטע (marker+backup) קודם: הוא כותב DB משלו, ולהחזיר
  // לפניו גיבוי יתום פירושו העתקת ~5.5GB שתידרס מיד.
  //
  // ראשון: כל שאר השלבים כאן קוראים את נתיב ה-DB מההגדרות, וספרייה
  // שהגיעה למחשב מחוץ לאוצריא עדיין אינה רשומה בהן (issue #1436).
  await _timedPhase(
    'adoptDefaultLibrary',
    AppPaths.adoptLibraryAtDefaultPathIfNeeded,
  );
  final recoveryCheck = await _timedPhase(
    'recoverInterruptedUpdate',
    _recoverInterruptedLibraryUpdate,
  );
  await _timedPhase('recoverOrphanedBackup', _recoverOrphanedDbBackup);

  try {
    await _timedPhase('sqlite', SqliteDataProvider.instance.initialize);
  } finally {
    // גם כשהפתיחה נכשלה — DB פגום באמת חייב להירשם ככזה.
    unawaited(_runDeferredRecoveryVerification(recoveryCheck));
  }

  // הגדרת cache של pdfrx — לא חיונית להצגת המסך הראשי. PDF הראשון יקבל
  // cache ברירת מחדל אם זה עוד לא הוגדר.
  unawaited(_runDeferredPdfrxCacheInit());

  // initPluginDatabaseSources היא רישום סינכרוני קצר (in-memory only) של
  // המקורות שהאפליקציה מציעה לתוספים. חייב לרוץ לפני שתוסף יקרא ל-
  // database.listSources — אחרת תוסף שנפתח מוקדם יראה את כל המקורות
  // כלא-זמינים (regression: ראה PluginDatabaseService._registry.getSource).
  await _timedPhase('pluginDbSources', initPluginDatabaseSources);

  // חייב להסתיים לפני טעינת תוסף: לפני האתחול PluginTabPage לא מסמן canary
  // ו-isBlocked מחזיר false. הקריאה זולה (קריאת JSON קטן).
  await _timedPhase(
    'pluginCrashGuard',
    () => PluginCrashGuard.ensureInitialized().catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      _logNonFatalInitializationError(
        'Plugin crash guard initialization',
        error,
        stackTrace,
      );
    }),
  );
  // טאב חיפוש משוחזר של ביטוי רגולרי קורא למנוע סינכרונית כבר בבנייתו.
  await _timedPhase('searchEngine', SearchEngineLibrary.ensureLoaded);
  final previousPluginDecision = PluginSafeMode.ready;
  PluginSafeMode.ready = _runDeferredPluginSafeMode(previousPluginDecision);

  // אינם נחוצים להצגת ה-UI הראשי. unawaited לבדו אינו דוחה: הקוד שעד ה-await
  // הראשון בכל אחד מהם רץ כאן, ולכן עבודה סינכרונית חייבת לחכות לחשיפה בעצמה.
  unawaited(_runDeferredAutoBackup());
  unawaited(_runDeferredStartupStability());
  unawaited(_runDeferredRestoreWindows());
  unawaited(_runDeferredProtocolRegistration());
  unawaited(_runDeferredSwapRecovery());
  unawaited(_logJobObjectContainmentFailure());
  unawaited(_runDeferredDataRootWritabilityWarning());
  unawaited(_runDeferredPortableShortcut());
  unawaited(_runDeferredCrashCheck());
  unawaited(_runDeferredAnrCheck());
  unawaited(_runDeferredAndroidHangMonitor());
  unawaited(_runDeferredAttachedLibraries());
  unawaited(_runDeferredLibraryChangesNotes());
  unawaited(_runDeferredCapabilitiesWrite());
}

/// כשקונטיינמנט ה-Job Object לא הוקם, תהליכי msedgewebview2.exe שורדים את
/// סגירת התוכנה ונועלים את פרופיל ה-WebView2 (תוספים ריקים) — נרשם ל-errors.txt.
Future<void> _logJobObjectContainmentFailure() async {
  if (kIsWeb || !Platform.isWindows || kDebugMode) return;
  try {
    final status = await AppWindowListener.jobObjectStatus();
    if (status.ready) return;
    _appendUnhandledErrorToLocalLog(
      title: 'Job Object containment unavailable',
      error: status.failure ?? 'unknown failure',
      details: const {
        'Phase': 'initialize',
        'Component': 'Job Object (WebView2 process containment)',
      },
    );
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Job Object status', error, stackTrace);
  }
}

/// מאתחל את מסד אזורי הזמן בלבד, בלי לגעת בהתראות המערכת.
Future<void> _initializeTimeZonesOnly() async {
  try {
    // מקור אחד עם [NotificationService.init] — כולל אזור הזמן.
    NotificationService.initializeTimeZones();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Timezone database', error, stackTrace);
  }
}

Future<void>? _processInitializationFuture;

Future<void> _ensureBootstrapInitialized() {
  return (_processInitializationFuture ??= _initializeProcessSingletons())
      .then((_) => _initializeRestartableRuntime())
      .then((_) => StartupTimeline.instance.mark('bootstrapDone'))
      .catchError((Object error, StackTrace stackTrace) {
        // אתחול שנכשל לא מגיע לבדיקת הקריסה, ו-Sentry לא יחכה לה סתם.
        _markCrashScanDone();
        Error.throwWithStackTrace(error, stackTrace);
      });
}

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({super.key});

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  bool _ready = false;
  Object? _error;
  HistoryRepository? _historyRepository;
  SettingsRepository? _settingsRepository;

  @override
  void initState() {
    super.initState();
    _ensureBootstrapInitialized()
        .then((_) {
          if (!mounted) return;
          setState(() {
            _historyRepository = HistoryRepository();
            _settingsRepository = SettingsRepository();
            _ready = true;
          });
          StartupTimeline.instance.mark('bootstrapReady');
          unawaited(_runDeferredCacheWarmups());
        })
        .catchError((Object error, StackTrace stackTrace) {
          _appendUnhandledErrorToLocalLog(
            title: 'Bootstrap Error',
            error: error,
            stackTrace: stackTrace,
          );
          if (!mounted) return;
          setState(() {
            _error = error;
            _ready = true;
          });
          // בלי זה החלון נשאר מוסתר וה-splash לא נסגר, ומסך השגיאה לא נראה.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            unawaited(presentMainWindow(bootstrapFailed: true));
          });
        });
  }

  @override
  Widget build(BuildContext context) {
    // ⚠️ גם לחלונות ה-Dart: הפריים הזה מפריד בין פירוק העצים הישנים לבניית
    // החדשים, ש-dispose ישן לא ימחק רישום חדש לפי viewId (forgetWindow).
    if (!_ready) return const SplashApp();

    if (_error != null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Text(
              'שגיאת אתחול: $_error',
              // ui-lint: allow UIL-010 — מסך שגיאת האתחול, ב־MaterialApp בלי השפה והכיוון של האפליקציה
              textDirection: TextDirection.rtl,
            ),
          ),
        ),
      );
    }

    final historyRepository = _historyRepository!;
    final settingsRepository = _settingsRepository!;

    return AppScopeProviders(
      settingsRepository: settingsRepository,
      // הדוק שייך לתהליך: מאזין אחד מעל היקף החלון.
      child: DockProgressListener(
        child: MultiViewHost(
          contentBuilder: (context, entry) =>
              ViewWindowScope(entry: entry, child: const App()),
          child: WindowScopeProviders(
            historyRepository: historyRepository,
            child: const App(),
          ),
        ),
      ),
    );
  }
}

Future<void> initHive() async {
  // הגירה לגרסה אחת: שורשי Hive ו-pdfium-window-N.dll שהשאירו מנועים נוספים.
  await deleteStaleWindowRoots();
  Hive.init(await AppPaths.getDataRootPath());
  // נתיב מסד מצב המשתמש נגזר ממיקום הספרייה או המסדים שבהגדרות.
  await _timedPhase(
    'portablePaths',
    () => PortablePaths.migrateIfMoved(
      // נעילת ה-VFS של SQLite ב-Windows משותפת גם ל-isolates.
      // פתיחה ברקע לפני החשיפה עלולה לחסום את קריאות המסך הראשון.
      pluginPathsGate: _mainWindowRevealedCompleter.future,
    ),
  );
  // המסד נפתח כאן ולא בעצלות: `TabsRepository.loadTabs` קורא אותו
  // סינכרונית מבנאי של bloc.
  await UserStateDatabase.instance.database;
  await PersonalDataMissingWarning.detect();
  // סידור הסשנים חייב לרוץ פעם אחת לפני TabsBloc ו-NavigationBloc,
  // כי שניהם טוענים כרטיסיות וסדר הטעינה ביניהם תלוי בתזמון.
  _windowSlotsToRestore = await TabsRepository.prepareStartupWindowSessions(
    canOpenWindows: RunnerWindowChannel.canOpenWindows,
  );
}

/// המשבצות שסשנים ממתינים בהן לחלון, כפי ש-[initHive] סידר אותן.
List<int> _windowSlotsToRestore = const [];

/// פותח חלון לכל סשן שנשאר מההפעלה הקודמת, בזה אחר זה.
Future<void> _runDeferredRestoreWindows() async {
  if (_windowSlotsToRestore.isEmpty) return;
  final slots = _windowSlotsToRestore;
  _windowSlotsToRestore = const [];
  // חלון שנפתח בזמן ההמתנה היה מוחק את השורה של משבצת פנויה.
  ViewWindowOpener.instance.reserveForRestore(slots);
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת המשימה לא תרוץ כלל.
  }
  try {
    await ViewWindowOpener.instance.restoreAllWindows(slots);
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Restore windows', error, stackTrace);
  }
}

Future<void>? _loadCertsFuture;

Future<void> loadCerts() => _loadCertsFuture ??= _loadCerts();

Future<void> _loadCerts() async {
  trustCertificates(await loadNetfreeCaBytes());
}

/// פותח חלון נוסף אחרי השהיה, לבדיקה מקצה לקצה בלי אינטראקציה ידנית.
/// מופעל רק כאשר `OTZARIA_DEBUG_OPEN_WINDOW_MS` מוגדר.
void _maybeScheduleDebugSecondWindow() {
  // ⚠️ מגודר ב-`kDebugMode`: פתיחת חלון אוטומטית לפי משתנה סביבה אינה
  // התנהגות שצריכה להיות נגישה בבנייה שהמשתמש מריץ, וגם קריאת
  // `Platform.environment` בכל עלייה מתייתרת שם.
  if (!kDebugMode) return;
  final ms = int.tryParse(
    Platform.environment['OTZARIA_DEBUG_OPEN_WINDOW_MS'] ?? '',
  );
  if (ms == null || ms <= 0) return;
  Timer(Duration(milliseconds: ms), () async {
    final stopwatch = Stopwatch()..start();
    final opened = await WindowOpener.current.openWindow();
    debugPrint(
      '[debug] openWindow -> $opened, ${stopwatch.elapsedMilliseconds}ms',
    );
  });
}

/// מעביר את סגירת החלון הראשי דרך Dart.
///
/// ⚠️ בלי `setPreventClose(true)` הפלאגין מעביר את `WM_CLOSE` הלאה
/// ל-`Win32Window::MessageHandler`, שמסתיר את החלון — ואף שורת Dart של
/// הסגירה אינה רצה: לא ה-flush ([PreCloseRegistry]) ולא השאלה על שינויים.
Future<void> _installWindowCloseHandling() async {
  _appWindowListener = AppWindowListener(window: _appWindow);
  windowManager.addListener(_appWindowListener!);
  final listener = _appWindowListener!;
  ViewWindowOpener.instance.endProcess = listener.quitFromLastViewWindow;
  // אותו מסלול: עדכון ויציאה מכל החלונות אינם עוברים דרך הסתרת הראשי.
  AppQuit.install(listener.quitFromLastViewWindow);
  await windowManager.setPreventClose(true);
  await AppWindowListener.enableMacOSCloseHandling();
  if (Platform.isMacOS && MultiViewMode.enabled) {
    // רק אחרי טיפול הסגירה: מכאן סגירת החלון האחרון משאירה את האפליקציה ב-Dock.
    unawaited(
      const CocoaViewWindowNative().handleDockReopen(
        ViewWindowOpener.instance.reopenFromDock,
      ),
    );
  }
}

/// שלב אתחול נמדד ב-[StartupTimeline].
Future<T> _timedPhase<T>(String name, Future<T> Function() body) =>
    StartupTimeline.instance.phase(name, body);

/// משלים או מבטל החלפת עדכון שנקטעה. בדרך כלל רק שתי בדיקות קיום; השחזור
/// עצמו רץ במעדכן אחרי יציאת אוצריא, כי ההתקנה החיה נעולה כל עוד היא רצה.
Future<void> _runDeferredSwapRecovery() async {
  if (!Platform.isWindows) return;
  final planFile = pendingInterruptedSwapPlan(differentialWorkDirectory());
  if (planFile == null) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת ההתקנה תישאר מעורבת.
  }
  try {
    requestInterruptedSwapRecovery(
      planFile: planFile,
      installRoot: Directory(p.dirname(Platform.resolvedExecutable)),
      waitForPid: pid,
    );
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Update swap recovery', error, stackTrace);
  }
}
