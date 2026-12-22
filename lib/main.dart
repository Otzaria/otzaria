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
import 'package:flutter/scheduler.dart' show FrameCallback;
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
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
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

void _appendUnhandledErrorToLocalLog({
  required String title,
  required Object error,
  StackTrace? stackTrace,
  Map<String, String?> details = const {},
}) {
  try {
    ErrorLogFile.append(
      title: title,
      error: error,
      stackTrace: stackTrace,
      details: details,
    );
  } catch (writeError, writeStackTrace) {
    final formattedMessage = ErrorLogFile.formatEntry(
      title: title,
      error: error,
      stackTrace: stackTrace,
      details: details,
    );
    stderr.writeln(
      'Failed to write error log to ${ErrorLogFile.resolvePath()}: $writeError',
    );
    stderr.writeln(writeStackTrace);
    stderr.writeln(formattedMessage);
  }
}

@visibleForTesting
Map<String, String?> flutterErrorDetailsForLog(FlutterErrorDetails details) {
  final informationCollector = details.informationCollector;
  final collectedInformation = informationCollector == null
      ? null
      : informationCollector()
            .map((node) => node.toDescription())
            .where((description) => description.trim().isNotEmpty)
            .join('\n');

  return {
    'Library': details.library,
    // ב-release, toString של DiagnosticsNode הוא "Instance of 'ErrorDescription'".
    'Context': details.context?.toDescription(),
    'Information': collectedInformation,
  };
}

String _formatAppVersion(PackageInfo packageInfo) {
  final version = canonicalAppVersion(packageInfo);
  final buildNumber = packageInfo.buildNumber.trim();

  if (version.isEmpty) {
    return buildNumber.isEmpty ? 'unknown' : buildNumber;
  }

  if (buildNumber.isEmpty || version.endsWith('+$buildNumber')) {
    return version;
  }

  return '$version+$buildNumber';
}

Future<void> _initializeDataRootForEarlyLogging() async {
  try {
    await AppPaths.getDataRootPath();
  } catch (error, stackTrace) {
    if (kDebugMode) {
      debugPrint('Failed to resolve app data root early: $error\n$stackTrace');
    }
  }
}

const String _kLastSeenVersion = 'last_seen_app_version';

void _clearErrorLogOnVersionChange() {
  final currentVersion = ErrorLogFile.appVersion;
  final lastSeen = Settings.getValue<String>(_kLastSeenVersion);
  if (lastSeen != null && lastSeen != currentVersion) {
    try {
      final logFile = ErrorLogFile.resolveFile();
      if (logFile.existsSync()) {
        logFile.deleteSync();
      }
    } catch (error) {
      // ניקוי לא-קריטי: הלוג הישן יישאר, אבל שלא בשקט מוחלט.
      if (kDebugMode) {
        debugPrint('Failed to clear old error log: $error');
      }
    }
  }
  Settings.setValue(_kLastSeenVersion, currentVersion);
}

Future<void> _initializeLogMetadata() async {
  try {
    final packageInfo = await PackageInfo.fromPlatform();
    ErrorLogFile.setAppVersion(_formatAppVersion(packageInfo));
  } catch (error, stackTrace) {
    ErrorLogFile.setAppVersion('unknown');
    if (kDebugMode) {
      debugPrint('Failed to load app version for logs: $error\n$stackTrace');
    }
  }
}

void _logNonFatalInitializationError(
  String component,
  Object error,
  StackTrace stackTrace,
) {
  if (kDebugMode) {
    debugPrint(
      'Non-fatal initialization error in $component: $error\n$stackTrace',
    );
    return;
  }

  _appendUnhandledErrorToLocalLog(
    title: 'Initialization Warning',
    error: error,
    stackTrace: stackTrace,
    details: {
      'Phase': 'initialize',
      'Component': component,
    },
  );
}

bool _isIgnorableHardwareKeyboardAssertion(String errorString) {
  return errorString.contains('!_pressedKeys.containsKey(event.physicalKey)') ||
      errorString.contains(
        'A KeyDownEvent is dispatched, but the state shows that the physical key is already pressed',
      ) ||
      errorString.contains(
        'A KeyUpEvent is dispatched, but the state shows that the physical key is not pressed',
      );
}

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

// Native device-info handlers may block the platform thread (including macOS).
// Never invoke them before reveal, even if revealing the window is slow.
Future<void> _runDeferredOsVersion() async {
  await _mainWindowRevealedCompleter.future;
  await warmUpOsVersion();
}

/// מעברי הפוקוס שקדמו לפתיחת טופס הדיווח — לתקלות "אי אפשר להקליד".
Future<void> _runDeferredInputFocusHistory() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת ההיסטוריה לא תירשם כלל.
  }
  InputFocusDiagnostics.instance.install();
}

/// ההקשר שדוח על קריסה או תקיעה של ההפעלה הזו יצרף בהפעלה הבאה.
Future<void> _runDeferredSessionContextSnapshot() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת ההקשר לא יישמר כלל.
  }
  try {
    await SessionContextSnapshot.instance.start();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Session context', error, stackTrace);
  }
}

// דגימות המגמה כוללות קריאות FFI, ולכן ממתינים לחשיפה גם בעלייה איטית.
Future<void> _runDeferredMemoryTrend() async {
  await _mainWindowRevealedCompleter.future;
  try {
    MemoryTrend.instance.start();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Memory trend', error, stackTrace);
  }
}

/// מחמם WebView ברקע אחרי חשיפת האפליקציה, ב-Windows וב-Android.
Future<void> _runDeferredWebViewPrewarm() async {
  if (!WebViewEnvironmentHolder.supportsPrewarm) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת החימום לא ירוץ כלל.
  }
  try {
    await WebViewEnvironmentHolder.prewarm(
      hasEnabledPlugin: PluginRegistryRepository().hasEnabledPlugin,
    );
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('WebView prewarm', error, stackTrace);
  }
}

Future<void> _runDeferredSqliteMemoryObserver() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת המשקיף לא יירשם כלל.
  }
  WidgetsBinding.instance.addObserver(SqliteMemoryPressureObserver());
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
  // המסך הראשי קורא למנוע סינכרונית (פיצול שאילתה, הדגשה) כבר בבנייתו.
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
  unawaited(_runDeferredBookOrderWarmUp());
}

/// בונה את טבלאות סדר הקטלוג במנוע, כדי שהחיפוש הממוין הראשון לא ישלם עליהן.
Future<void> _runDeferredBookOrderWarmUp() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — בלי חימום החיפוש הראשון בונה את הטבלאות בעצמו.
  }
  try {
    await (await TantivyDataProvider.instance.engine).warmBookOrder();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Book order warm-up', error, stackTrace);
  }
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

Future<void> _runDeferredNotificationService() async {
  await _initializeTimeZonesOnly();

  // קריאת אירועי התוספים נוגעת ב-SQLite סינכרוני; אין לעקוף את החשיפה.
  await _mainWindowRevealedCompleter.future;

  try {
    // הבעלים מאתחל את התוסף רק אם יש מה לתזמן או לבטל, ומאריך את החלון.
    await CalendarAlertsOwner.instance.restoreIfNeeded();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Notification service', error, stackTrace);
  }
}

Future<void> _runDeferredErrorReportFlush() async {
  // נעילת ה-VFS של SQLite משותפת גם ל-isolates ב-Windows.
  await _mainWindowRevealedCompleter.future;
  try {
    // המופע הארוך-טווח: רץ עם Timer.periodic של 5 דקות, מחזיק http.Client
    // עם connection pool שעלול לתקוע את היציאה ב-Windows admin install.
    // רק המופע הזה נרשם ב-HttpClientRegistry; מופעים קצרי-טווח אחרים שנוצרים
    // לפי דרישה (בדיאלוגים/הגדרות) אינם נרשמים כדי למנוע memory leak.
    final reportService = DirectErrorReportService();
    HttpClientRegistry.register(reportService.closeHttpClient);
    await reportService.startAutomaticFlush();
    // תור דיווחי התוספים משתמש ב-client סטטי שכבר רשום ב-HttpClientRegistry.
    await PluginReportService().startAutomaticFlush();
    await AppReportService().startAutomaticFlush();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Direct error report queue',
      error,
      stackTrace,
    );
  }
}

Future<void> _runDeferredPdfrxCacheInit() async {
  try {
    final cacheDir = await getTemporaryDirectory();
    Pdfrx.cacheDirectoryPath = cacheDir.path;
    debugPrint('Pdfrx cache directory set to: ${cacheDir.path}');
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Pdfrx cache directory', error, stackTrace);
  }
}

Future<void> _runDeferredAutoBackup() async {
  // קריאות SQLite וקידוד ה-JSON רצים ב-main isolate ומתחרים בפריים הראשון.
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת הגיבוי לא ירוץ כלל.
  }
  try {
    if (await BackupService.shouldPerformAutoBackup()) {
      await BackupService.performAutoBackup();
    }
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Automatic backup', error, stackTrace);
  }
}

/// אזהרות על שורש הנתונים: חסום לכתיבה, או מסדים אישיים שנמחקו. ממתינה
/// לחשיפת החלון — דיאלוג לפניה אינו מוצג כי עדיין אין Navigator.
Future<void> _runDeferredDataRootWritabilityWarning() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 15),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אם ה-Navigator עדיין חסר, ההצגה תדולג בשקט.
  }
  await DataRootWritabilityWarning.showIfNeeded();
  try {
    await PersonalDataMissingWarning.showIfNeeded();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Personal data warning', error, stackTrace);
  }
}

/// עותק נייד שקיצור הדרך של המחשב הזה שייך לו: אחרי העברת התיקייה או עדכון
/// התוכנה, הקיצור מתעדכן כאן.
Future<void> _runDeferredPortableShortcut() async {
  final shortcut = PortableHostShortcut.forCurrentProcess();
  if (shortcut == null) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת הקיצור לא יתעדכן.
  }
  try {
    if (await shortcut.isAvailable()) await shortcut.refreshIfNeeded();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Portable shortcut', error, stackTrace);
  }
}

/// זיהוי קריסה של ההפעלה הקודמת ופתיחת נעילת ההפעלה הנוכחית. הנעילה נכתבת
/// רק אחרי החשיפה, כדי לא להוסיף קריאת לוג למסלול העלייה; תהליך שמת לפניה
/// מזוהה מנעילת העלייה שה-runner כותב (`crash_record.cpp`).
Future<void> _runDeferredCrashCheck() async {
  if (!AppCrashSession.isSupported) {
    _markCrashScanDone();
    return;
  }
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת הנעילה לא תיכתב כלל.
  }
  try {
    final candidate = await AppCrashSession.detectAndStartSession(
      version: ErrorLogFile.appVersion,
    ).whenComplete(_markCrashScanDone);
    if (candidate == null) return;
    await CrashReportFlow(
      showPrompt: showCrashPromptOnNavigator,
      collector: AppReportCollector(
        includeCurrentContext: false,
        previousRunContext: () => SessionContextSnapshot.instance.previousFor(
          candidate.previousSession,
        ),
      ),
    ).handle(candidate);
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Crash report check', error, stackTrace);
  }
}

Future<void> _runDeferredAndroidHangMonitor() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {},
    );
    await AndroidHangMonitor().start();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Hang monitor', error, stackTrace);
  }
}

/// ANR של הפעלה קודמת באנדרואיד, מ-ApplicationExitInfo של המערכת.
Future<void> _runDeferredAnrCheck() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת ה-ANR לא ידווח כלל.
  }
  try {
    if (CrashReportFlow.currentMode() == AppCrashReportMode.never) return;
    final anr = await AndroidAnrSource().takeNewAnr();
    if (anr == null) return;
    await CrashReportFlow(
      showPrompt: showCrashPromptOnNavigator,
      collector: AppReportCollector(includeCurrentContext: false),
    ).handle(
      CrashCandidate.hang(
        signature: anr.signature,
        details: anr.details,
        occurredInPreviousRun: true,
      ),
    );
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('ANR report check', error, stackTrace);
  }
}

Future<void> _runDeferredPluginSafeMode(Future<void> previousDecision) async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // טעינת התוספים אינה תלויה בהצלחת חשיפת החלון.
  }
  try {
    await previousDecision;
    await _timedPhase(
      'pluginSafeMode',
      () => PluginSafeMode.initializeSession(
        onError: (error, stackTrace) => _logNonFatalInitializationError(
          'Plugin safe mode',
          error,
          stackTrace,
        ),
      ),
    );
  } catch (error, stackTrace) {
    PluginSafeMode.active.value = true;
    _logNonFatalInitializationError('Plugin safe mode', error, stackTrace);
  }
}

/// Clears the startup crash count once the app has run stably, and explains
/// a safe mode that was entered because of it.
Future<void> _runDeferredStartupStability() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // Continue anyway, or a slow reveal would count as a crash.
  }
  try {
    await PluginSafeMode.ready;
    if (PluginSafeMode.enteredAfterCrashes) {
      final context = navigatorKey.currentContext;
      // Not awaited: a dialog left open must not keep the run from counting
      // as stable.
      if (context != null && context.mounted) {
        unawaited(showSafeModeAfterCrashesDialog(context));
      }
    }
    // Mobile has no window close event; leaving the app shows it ran fine.
    final lifecycle = AppLifecycleListener(
      onPause: () => unawaited(StartupCrashCounter.markStable()),
    );
    await Future<void>.delayed(StartupCrashCounter.stableAfter);
    lifecycle.dispose();
    await StartupCrashCounter.markStable();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Startup stability', error, stackTrace);
  }
}

/// "מה חדש בספרים" שממתין מעדכון קודם (גם מהמעדכן הלא-מקוון), וניסיון חוזר
/// להערות שעוד לא פורסמו.
Future<void> _runDeferredLibraryChangesNotes() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — בלי Navigator ההערות פשוט נשארות לפעם הבאה.
  }
  try {
    await LibraryChangesNotes.instance.onStartup();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Library changes notes', error, stackTrace);
  }
}

/// סריקת תיקיות המסדים ובדיקת המסדים המצורפים (קובץ שנעלם, שהשתנה או
/// שנוסף). שינוי משודר ל-AttachedLibrariesBloc, שמרענן את עץ הספרייה.
Future<void> _runDeferredAttachedLibraries() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת מסדים חדשים לא ייקלטו עד סריקה ידנית.
  }
  try {
    await AttachedLibrariesRepository.instance.recoverInterruptedUpdates();
    await AttachedLibrariesRepository.instance.rescan();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Attached libraries scan',
      error,
      stackTrace,
    );
  }
  // ללא await: בנייה ארוכה (או מושהית) אינה חוסמת את עדכוני המסדים וההאזנה.
  // המשך אוטומטי של בנייה שנקטעה — רק כאן, בהפעלה, ולא באירועי שינוי.
  unawaited(_syncExternalLinkIndex(autoResume: true));
  unawaited(_runDeferredAttachedLibraryUpdates());
  AttachedLibrariesRepository.instance.changes.listen(
    (_) => unawaited(_syncExternalLinkIndex()),
  );
}

Future<void> _runDeferredCapabilitiesWrite() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת המעדכן הלא-מקוון לא יראה את היכולות.
  }
  try {
    await OtzariaCapabilities.writeForCurrentProcess();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Capabilities file', error, stackTrace);
  }
}

/// Runs after the attached-library scan so every pinned source is known. The
/// service itself applies the official gates (offline, updates, cadence).
Future<void> _runDeferredAttachedLibraryUpdates() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // Continue anyway, or the check never runs.
  }
  final updates = AttachedLibraryUpdateService.instance;
  try {
    // חבילה במיקום האיסוף מותקנת גם במצב לא מקוון — אין בה פנייה לרשת.
    final dropped = await updates.importDroppedPackages();
    for (final MapEntry(key: entry, value: result) in dropped.entries) {
      if (result == OfficialPackageResult.installed) {
        UiSnack.show(
          SettingsMessages.officialLibraryInstalled(entry.displayName),
        );
      } else if (result != OfficialPackageResult.alreadyInstalled) {
        UiSnack.showError(
          SettingsMessages.droppedOfficialPackageRejected(
            entry.offlinePackageName!,
            AttachedLibrariesBloc.packageMessage(result),
          ),
        );
      }
    }
    await updates.adoptManualCopies();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Official library packages',
      error,
      stackTrace,
    );
  }
  try {
    await updates.runScheduledCheck();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Attached library updates',
      error,
      stackTrace,
    );
  }
}

/// אינדקס הקישורים ההפוכים של מסדים מצורפים (cache.db) — נבנה רק למסד שהשתנה.
Future<void> _syncExternalLinkIndex({bool autoResume = false}) async {
  try {
    await ExternalLinkRepository.instance.sync(autoResume: autoResume);
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('External link index', error, stackTrace);
  }
}

Future<void> _runDeferredProtocolRegistration() async {
  // הכתיבה עצמה ב-isolate; ההמתנה רק כדי שהפעלתו לא תתחרה בעלייה.
  await _mainWindowRevealedCompleter.future;
  await Future<void>.delayed(const Duration(seconds: 2));
  try {
    await PluginProtocolRegistrationService().ensureRegistered();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Plugin protocol registration',
      error,
      stackTrace,
    );
  }
}

/// חימומי מטמון שאינם חיוניים להצגת המסך הראשי (איתור מקורות, מילון, גופני
/// מערכת, היברובוקס מקומי). ממתינים לחשיפת החלון ([presentMainWindow]) לפני
/// שמתחילים — אחרת השאילתות הכבדות על seforim.db והעיבוד על ה-main isolate
/// (BooksCache/AcronymsCache סורקים עשרות אלפי שורות) מתחרים בטעינת תוכן
/// הספר הפעיל ומעכבים את הופעתו. ה-timeout הוא רשת ביטחון בלבד: בזרימה רגילה
/// החשיפה קורית תוך שניות (כולל failsafe של 8 שניות ב-MainWindowScreen).
Future<void> _runDeferredCacheWarmups() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 15),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — עדיף חימום מאוחר מאשר אף פעם.
    StartupTimeline.instance.mark('warmupsStartedBeforeReveal');
  }
  // רץ לפני החימומים: ה-warmUp של ReferenceBooksCache מנקה את מטמון ה-PDF
  // ב-cache.db, וכתיבת מטמון שנתקלת ב-VACUUM נכשלת.
  await StartupTimeline.instance.phase(
    'compactCacheDb',
    () => CacheDatabaseHolder.instance.compactIfFragmented().catchError((
      Object e,
    ) {
      if (kDebugMode) debugPrint('Failed to compact cache.db: $e');
      return false;
    }),
  );
  unawaited(
    DictionaryLookupRepository.instance.ensureLoaded().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up dictionary: $e');
    }),
  );
  unawaited(
    BooksCache.instance.warmUp().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up BooksCache: $e');
    }),
  );
  unawaited(
    AcronymsCache.instance.warmUp().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up AcronymsCache: $e');
    }),
  );
  unawaited(
    GenerationCache.instance.warmUp().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up GenerationCache: $e');
    }),
  );
  unawaited(
    AppFonts.warmUpSystemFontsCache().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up system fonts: $e');
    }),
  );
  unawaited(
    ReferenceBooksCache.instance.warmUp().catchError((e) {
      if (kDebugMode) {
        debugPrint('Failed to warm up ReferenceBooksCache: $e');
      }
    }),
  );
  // פרי-וורם של ספרי היברובוקס המקומיים (אם הוגדרה תיקייה): סריקת
  // התיקייה וטעינת המטא-דאטה מהקטלוג מבוצעות ברקע כדי שהחיפוש הראשון
  // לא ישלם עבורן. כשאין תיקייה — הקריאה מתקצרת מיד ללא עלות.
  unawaited(() async {
    try {
      await DataRepository.instance.localHebrewBooks;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to warm up local HebrewBooks: $e');
      }
    }
  }());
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

@visibleForTesting
void scheduleAfterTwoFrames(
  VoidCallback action, {
  WidgetsBinding? binding,
  void Function(FrameCallback callback)? scheduleFrameCallback,
}) {
  final schedule =
      scheduleFrameCallback ??
      (binding ?? WidgetsBinding.instance).addPostFrameCallback;
  schedule((_) {
    schedule((_) {
      action();
    });
  });
}

/// ה-ack המוקדם שנשלח מ-[_sendEarlyInstallAcks] — נשמר כדי שמופע משני יוכל
/// להמתין לסיומו לפני exit(0) (אחרת התהליך מת לפני שהבקשה יוצאת).
Future<void>? _earlyInstallAckFuture;

/// סורק את ארגומנטי ההפעלה אחר קישורי `otzaria://plugin/install` עם token,
/// ושולח לכל אחד אישור קבלה (fire-and-forget). האישור נשלח שוב גם מה-bloc
/// בעת הטיפול בבקשה — השרת אידמפוטנטי לכך.
void _sendEarlyInstallAcks(List<String> args) {
  final futures = <Future<void>>[];
  for (final raw in args) {
    final arg = raw.trim();
    if (!arg.toLowerCase().startsWith('otzaria:')) continue;
    final uri = Uri.tryParse(arg);
    if (uri == null) continue;
    final reportContext = PluginStoreLinkParser.parseUri(uri)?.reportContext;
    if (reportContext != null) {
      futures.add(_acknowledgeAfterCerts(reportContext));
    }
  }
  if (futures.isNotEmpty) {
    _earlyInstallAckFuture = Future.wait(futures);
  }
}

/// ברשת מסוננת (נטפרי) ה-TLS ל-callback נכשל עד שתעודת ה-CA נטענת —
/// האישור היה נבלע בשקט והחנות ראתה רק את האישור המאוחר מה-bloc.
Future<void> _acknowledgeAfterCerts(PluginInstallReportContext context) async {
  try {
    await loadCerts();
  } catch (_) {}
  await PluginInstallReportService.acknowledge(context);
}

Future<void> _enqueueExternalActivationArgs(List<String> args) async {
  final activationUris = <String>[];

  for (final raw in args) {
    final arg = raw.trim();
    if (arg.isEmpty) continue;

    if (arg.toLowerCase().startsWith('otzaria:')) {
      activationUris.add(arg);
      continue;
    }

    // לחיצה כפולה על קובץ `.otzplugin` משויך — המערכת מעבירה את הנתיב כארגומנט.
    // ב-Linux/macOS, ה-desktop entry משתמש ב-%u (URL), כך שהמערכת מעבירה
    // file:///abs/path. ממירים ל-נתיב מקומי לפני שמירה בתור.
    final localPath = _resolveLocalPluginPath(arg);
    if (localPath != null) {
      activationUris.add(_buildLocalPluginInstallUri(localPath));
    }
  }

  for (final uriString in activationUris) {
    try {
      await _externalActivationQueue.enqueueUriString(uriString);
    } catch (error, stackTrace) {
      _appendUnhandledErrorToLocalLog(
        title: 'External Activation Queue Error',
        error: error,
        stackTrace: stackTrace,
        details: {
          'Uri': uriString,
        },
      );
    }
  }
}

/// מחזירה נתיב קובץ מקומי `.otzplugin` אם הארגומנט הוא כזה — או null אחרת.
/// תומך גם ב-`file://` URIs (Linux/macOS) וגם בנתיב גולמי (Windows).
@visibleForTesting
String? resolveLocalPluginPathForTesting(String arg) =>
    _resolveLocalPluginPath(arg);

String? _resolveLocalPluginPath(String arg) {
  String candidate = arg;
  if (arg.toLowerCase().startsWith('file:')) {
    try {
      final uri = Uri.parse(arg);
      if (uri.scheme == 'file') {
        candidate = uri.toFilePath();
      }
    } catch (_) {
      // לא URI תקני — נמשיך עם הערך המקורי.
    }
  }

  if (candidate.toLowerCase().endsWith('.otzplugin')) {
    return candidate;
  }
  return null;
}

String _buildLocalPluginInstallUri(String filePath) {
  final encoded = Uri.encodeQueryComponent(filePath);
  return 'otzaria://plugin/install-local?path=$encoded';
}

/// מזהה ארגומנטים של ממשק שורת פקודה (CLI). אם זוהתה פקודה — מריצה
/// אותה ומחזירה `true` (האפליקציה צריכה לעצור מיד ולא להעלות GUI).
///
/// פקודות נתמכות:
///   `otzaria.exe pack-plugin [path] [--force] [--output <file>]`
///       אורז תיקיית תוסף לקובץ `.otzplugin`. אם `path` חסר — נעשה
///       שימוש בתיקייה הנוכחית.
///   `otzaria.exe pack-plugin --help` / `-h` — הצגת מסך עזרה.
///   `otzaria build-release-index --library <dir> --index <dir> --data <dir>`
///       בונה אינדקס חיפוש מבודד עבור חבילת ההפצה המלאה.
///   `otzaria info [<נושא>] [--limit=<n>] [--compact] [--out=<path>]`
///       מדפיס דוח JSON על ההתקנה ל-stdout (ראה [AppInfoCli]).
///
/// הלוגיקה עצמה ב-[PluginPackagerCli.run] כדי לשתף בדיוק את אותו הקוד
/// עם `tool/plugins/package_plugin.dart`.
Future<bool> _maybeRunCliCommand(List<String> args) async {
  if (args.isEmpty) return false;

  final normalized = normalizeCliCommand(args.first);

  if (normalized == 'pack-plugin') {
    final exitCode = await PluginPackagerCli.run(args.skip(1).toList());
    await stdout.flush();
    await stderr.flush();
    exit(exitCode);
  }

  if (normalized == 'build-release-index') {
    final exitCode = await ReleaseIndexBuilderCli.run(args.skip(1).toList());
    await stdout.flush();
    await stderr.flush();
    exit(exitCode);
  }

  if (normalized == 'info') {
    final exitCode = await AppInfoCli.run(args.skip(1).toList());
    await stdout.flush();
    await stderr.flush();
    exit(exitCode);
  }

  return false;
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
