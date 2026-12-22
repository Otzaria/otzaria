import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/app_report/repository/error_log_blocks.dart';
import 'package:otzaria/app_report/services/flutter_engine_identity.dart';
import 'package:otzaria/app_report/services/input_focus_diagnostics.dart';
import 'package:otzaria/app_report/services/index_report_snapshot.dart';
import 'package:otzaria/app_report/services/recent_book_opens.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/core/diagnostics/memory_info.dart';
import 'package:otzaria/core/diagnostics/memory_trend.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/info/app_info_service.dart';
import 'package:otzaria/core/info/error_log_reader.dart';
import 'package:otzaria/core/info/info_topic.dart';
import 'package:otzaria/core/info/os_version.dart';
import 'package:otzaria/core/startup_timeline.dart';
import 'package:otzaria/core/windowing/multiview/view_window_registry.dart';
import 'package:otzaria/core/windowing/multiview/window_event_log.dart';
import 'package:otzaria/data/repository/book_title_search_diagnostics.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_book_content_gate.dart';
import 'package:otzaria/plugins/services/webview2_creation_diagnostics.dart';
import 'package:otzaria/search/active_lexical_searches.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart'
    show SeforimBackend;
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/tools/calendar/services/google_calendar_diagnostics.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as p;

/// הצרופות של דיווח: מפת האבחון וקטע הלוג, כבר אחרי הסתרת מידע אישי.
class AppReportAttachments {
  const AppReportAttachments({
    required this.diagnostics,
    required this.errorLog,
  });

  final Map<String, dynamic> diagnostics;
  final String errorLog;
}

/// אוסף את האבחון ואת קטע הלוג לדיווח על התוכנה. כל מקטע עמיד לכשל:
/// מקטע שנכשל נרשם כ-`{'error': ...}` ואינו מפיל את השאר.
class AppReportCollector {
  AppReportCollector({
    AppReportRedactor? redactor,
    this._appInfoLoader,
    this._currentContext,
    this._searchResults,
    this._readingSync,
    this._includeCurrentContext = true,
    this._errorLogPath,
    this._shutdownLogPath,
    @visibleForTesting
    this._flutterEngineLoader = FlutterEngineIdentity.collect,
    Future<Map<String, dynamic>?> Function()? previousRunContext,
    DateTime Function()? clock,
  }) : _previousRunContext = previousRunContext ?? _noPreviousRunContext,
       _redactor = redactor ?? AppReportRedactor.fromPlatform(),
       _clock = clock ?? DateTime.now;

  /// טווח הזמן של רשומות הלוג שנכנסות לדיווח.
  static const Duration errorLogWindow = Duration(days: 7);
  static const int maxErrorLogBytes = 200 * 1000;
  static const int maxShutdownLogBytes = 20 * 1000;

  /// נקרא רק סוף הקובץ: לוג של שנים אינו נטען כולו לזיכרון.
  static const int _maxErrorLogReadBytes = 4 * 1000 * 1000;

  final AppReportRedactor _redactor;
  final Future<Map<String, dynamic>> Function()? _appInfoLoader;
  final Future<Map<String, dynamic>?> Function() _flutterEngineLoader;
  final Map<String, Object?> Function()? _currentContext;
  final Map<String, Object?>? Function()? _searchResults;
  final Map<String, Object?>? _readingSync;

  /// מצב הקריאה שנלכד כשהטופס נפתח.
  @visibleForTesting
  Map<String, Object?>? get readingSync => _readingSync;

  /// `false` בדיווח על קריסה מהפעלה קודמת: החלון הנוכחי אינו מה שהיה פתוח בה.
  final bool _includeCurrentContext;

  /// בדוח על ההפעלה הקודמת: מה שהיא הציגה וחיפשה, לפי התמונה ששמרה.
  final Future<Map<String, dynamic>?> Function() _previousRunContext;

  static Future<Map<String, dynamic>?> _noPreviousRunContext() async => null;

  @visibleForTesting
  bool get includesCurrentContext => _includeCurrentContext;

  final String? _errorLogPath;
  final String? _shutdownLogPath;
  final DateTime Function() _clock;

  /// אוסף אבחון + לוג במקביל.
  Future<AppReportAttachments> collect() async {
    final results = await Future.wait([
      collectDiagnostics(),
      collectErrorLog(),
    ]);
    return AppReportAttachments(
      diagnostics: results[0] as Map<String, dynamic>,
      errorLog: results[1] as String,
    );
  }

  /// מפת האבחון: מידע התוכנה, מערכת, מצב הרשת, ציר העלייה ומה שהחלון מציג.
  Future<Map<String, dynamic>> collectDiagnostics() async {
    final currentContext = _includeCurrentContext
        ? _currentContext ?? DeveloperDiagnostics.instance.contextProvider
        : null;
    final indexing = _includeCurrentContext
        ? await _guard('indexing', () async => collectIndexReportSnapshot())
        : null;
    final previousRun = _includeCurrentContext
        ? null
        : await _guard(
            'previousRunContext',
            () async => await _previousRunContext() ?? const {},
          );
    final searchResults = _includeCurrentContext
        ? _searchResultsOrError()
        : null;
    final googleCalendar = _includeCurrentContext
        ? _googleCalendarOrError()
        : null;
    final reportingRunFlutterEngine = await _guard(
      'reportingRunFlutterEngine',
      () async =>
          await _flutterEngineLoader().timeout(const Duration(seconds: 2)) ??
          const {},
    );
    final diagnostics = <String, dynamic>{
      'collectedAt': _clock().toUtc().toIso8601String(),
      'appInfo': await _guard('appInfo', _loadAppInfo),
      'system': await _guard('system', () async => systemInfo()),
      'state': await _guard('state', () async => _stateInfo()),
      'startupTimeline': await _guard(
        'startupTimeline',
        () async => {
          'lines': const LineSplitter()
              .convert(StartupTimeline.instance.format())
              .where((line) => line.trim().isNotEmpty)
              .toList(),
        },
      ),
      if (currentContext != null)
        'context': await _guard(
          'context',
          () async => Map<String, dynamic>.from(currentContext()),
        ),
      if (_includeCurrentContext)
        'recentBookOpens': await _guard(
          'recentBookOpens',
          () async => RecentBookOpens.instance.collect(),
        ),
      if (_includeCurrentContext)
        'inputFocus': await _guard(
          'inputFocus',
          () async => InputFocusDiagnostics.instance.collect(),
        ),
      if (_includeCurrentContext) 'windows': await _collectWindows(),
      if (_includeCurrentContext)
        'resources': await _guard('resources', () async => processResources()),
      if (_includeCurrentContext)
        'memoryTrend': await _guard(
          'memoryTrend',
          () async => MemoryTrend.instance.toJson(),
        ),
      if (_includeCurrentContext)
        'searches': await _guard(
          'searches',
          () async => ActiveLexicalSearches.instance.collect(),
        ),
      'googleCalendar': ?googleCalendar,
      if (_includeCurrentContext)
        'bookTitleSearch': await _guard(
          'bookTitleSearch',
          () async => BookTitleSearchDiagnostics.instance.collect(),
        ),
      if (reportingRunFlutterEngine.isNotEmpty)
        'reportingRunFlutterEngine': reportingRunFlutterEngine,
      'searchEngineBuild': ?SeforimBackend.nativeVersionIfLoaded,
      'indexing': ?indexing,
      if (previousRun != null && previousRun.isNotEmpty)
        'previousRun': previousRun,
      'searchResults': ?searchResults,
      if (_includeCurrentContext) 'readingSync': ?_readingSync,
    };
    return _redact(diagnostics);
  }

  /// רשומות errors.txt מהשבוע האחרון (החדשות בגבול הגודל) ולוג הסגירה.
  Future<String> collectErrorLog() async {
    final since = _clock().subtract(errorLogWindow);
    final parts = <String>[];

    try {
      await ErrorLogFile.flushPending();
      final path = _errorLogPath ?? ErrorLogFile.resolvePath();
      final content = await _readTail(path, _maxErrorLogReadBytes);
      if (content != null && content.isNotEmpty) {
        final excerpt = await _excerptInIsolate(content, since);
        if (excerpt.isNotEmpty) parts.add(excerpt);
      }
    } catch (error) {
      parts.add('[errors.txt unavailable: $error]');
    }

    try {
      final path = _shutdownLogPath ?? _defaultShutdownLogPath();
      if (path != null) {
        final content = await _readTail(path, maxShutdownLogBytes * 4);
        if (content != null) {
          final text = const LineSplitter()
              .convert(content)
              .where((line) {
                final stamp = DateTime.tryParse(line.split(' | ').first.trim());
                return stamp != null && !stamp.isBefore(since);
              })
              .join('\n');
          if (text.isNotEmpty) {
            final bounded = AppReport.keepTailBytes(text, maxShutdownLogBytes);
            parts.add(
              '=== ${ErrorLogReader.shutdownLogFileName} ===\n$bounded',
            );
          }
        }
      }
    } catch (error) {
      parts.add('[shutdown log unavailable: $error]');
    }

    return _redactor.redactTextInBackground(parts.join('\n\n'));
  }

  /// מערכת ההפעלה, ארכיטקטורה, שפה ומסכים — בלי להריץ תהליכים חיצוניים.
  @visibleForTesting
  static Map<String, dynamic> systemInfo({
    Map<String, int> Function() memory = memoryInfo,
  }) {
    final info = <String, dynamic>{
      'platform': Platform.operatingSystem,
      'osVersion': osVersion(),
      'arch': detectArch(),
      'processAbi': Abi.current().toString(),
      'processors': Platform.numberOfProcessors,
      'dartVersion': Platform.version.split(' ').first,
      'memory': memory(),
    };
    try {
      final dispatcher = PlatformDispatcher.instance;
      info['locale'] = dispatcher.locale.toLanguageTag();
      info['locales'] = dispatcher.locales
          .map((l) => l.toLanguageTag())
          .toList();
      info['textScaleFactor'] = dispatcher.textScaleFactor;
      info['displays'] = [
        for (final display in dispatcher.displays)
          {
            'width': display.size.width,
            'height': display.size.height,
            'devicePixelRatio': display.devicePixelRatio,
            'refreshRate': display.refreshRate,
          },
      ];
      info['views'] = [
        for (final view in dispatcher.views)
          {
            'physicalWidth': view.physicalSize.width,
            'physicalHeight': view.physicalSize.height,
            'devicePixelRatio': view.devicePixelRatio,
          },
      ];
    } catch (error) {
      info['displayError'] = '$error';
    }
    return info;
  }

  /// גרסת הספרייה מתוך האבחון שכבר נאסף (`appInfo.library.version`), כדי
  /// שתישלח גם כשהמשתמש לא צירף את האבחון. null כשאינה ידועה.
  static String? libraryVersionOf(Map<String, dynamic>? diagnostics) {
    if (diagnostics?['appInfo'] case {'library': {'version': final String v}}) {
      final version = v.trim();
      return version.isEmpty ? null : version;
    }
    return null;
  }

  /// [raw] ו-[isWindows] נועדו לבדיקות.
  static String osVersion({String? raw, bool? isWindows}) {
    try {
      return displayOsVersion(raw: raw, isWindows: isWindows);
    } catch (_) {
      return '';
    }
  }

  /// `x64` / `arm64` / … לפי ה-ABI של התהליך. תהליך x64 באמולציה על מעבד ARM
  /// מזוהה לפי `PROCESSOR_IDENTIFIER` ומדווח `x64-on-arm64`.
  static String detectArch({Abi? abi, Map<String, String>? environment}) {
    final current = abi ?? Abi.current();
    final name = current.toString();
    final underscore = name.indexOf('_');
    var arch = underscore < 0 ? name : name.substring(underscore + 1);
    if (arch == 'ia32') arch = 'x86';
    if (current == Abi.windowsX64) {
      final env = environment ?? Platform.environment;
      final identifier = env['PROCESSOR_IDENTIFIER'] ?? '';
      if (identifier.toUpperCase().contains('ARM')) return 'x64-on-arm64';
    }
    return arch;
  }

  Future<Map<String, dynamic>> _loadAppInfo() async {
    final loader = _appInfoLoader;
    if (loader != null) return loader();
    // בלי רשימת קבצים אישיים: שמות קבצים של המשתמש אינם נחוצים לאבחון.
    final report = await AppInfoService.collect(
      InfoTopic.all,
      pluginsLoader: PluginRegistryRepository().getAllPlugins,
      fileLimit: 0,
      errorLimit: 0,
    );
    return report.toJson();
  }

  Map<String, dynamic> _stateInfo() {
    return {
      'portable': AppPaths.isPortable,
      'webview2Prewarm': ?WebView2CreationDiagnostics.prewarmOutcome,
      'pluginBookContent': ?PluginBookContentGate.diagnostics,
      if (Settings.isInitialized) ...{
        'offlineMode':
            Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false,
        'crashReportMode':
            Settings.getValue<String>(
              SettingsRepository.keyAppCrashReportMode,
            ) ??
            'ask',
        // גופן שבחר המשתמש: תו שלא מצויר בדיווח (#4647) תלוי בו.
        'fontFamily':
            Settings.getValue<String>(SettingsRepository.keyFontFamily) ??
            AppFonts.defaultFont,
        'commentatorsFontFamily':
            Settings.getValue<String>(
              SettingsRepository.keyCommentatorsFontFamily,
            ) ??
            AppFonts.defaultCommentatorsFont,
      },
    };
  }

  /// null מחוץ ללשונית חיפוש.
  Map<String, dynamic>? _searchResultsOrError() {
    try {
      final results =
          (_searchResults ??
                  DeveloperDiagnostics.instance.searchResultsProvider)
              ?.call();
      return results == null ? null : Map<String, dynamic>.from(results);
    } catch (error) {
      debugPrint('AppReportCollector: searchResults failed: $error');
      // ההודעה עלולה להכיל טקסט תוצאה, ולכן רק הסוג.
      return {'error': error.runtimeType.toString()};
    }
  }

  static Future<Map<String, dynamic>> _collectWindows() async {
    final windows = <String, dynamic>{};
    try {
      windows['open'] = await ViewWindowRegistry.instance.describe();
    } catch (error) {
      windows['error'] = error.runtimeType.toString();
    }
    windows['events'] = WindowEventLog.instance.collect();
    return windows;
  }

  static Map<String, dynamic>? _googleCalendarOrError() {
    try {
      return GoogleCalendarDiagnostics.instance.collect();
    } catch (error) {
      return {'error': '$error'};
    }
  }

  static Future<Map<String, dynamic>> _guard(
    String name,
    Future<Map<String, dynamic>> Function() body,
  ) async {
    try {
      return await body();
    } catch (error) {
      debugPrint('AppReportCollector: $name failed: $error');
      return {'error': '$error'};
    }
  }

  Future<Map<String, dynamic>> _redact(Map<String, dynamic> map) async {
    try {
      return Map<String, dynamic>.from(
        await _redactor.redactJsonInBackground(map) as Map,
      );
    } catch (error) {
      // מפה שאי אפשר להסתיר בה בוודאות לא יוצאת מהמחשב.
      return {'error': 'redaction failed: $error'};
    }
  }

  /// פונקציה סטטית: סגירה בתוך מתודת מופע עלולה ללכוד את `this` שאינו ניתן להעברה.
  static Future<String> _excerptInIsolate(String content, DateTime since) =>
      Isolate.run(
        () => recentErrorLogExcerpt(
          content,
          since: since,
          maxBytes: maxErrorLogBytes,
        ),
      );

  static String? _defaultShutdownLogPath() {
    if (!Platform.isWindows) return null;
    final temp = Platform.environment['TEMP'];
    if (temp == null || temp.isEmpty) return null;
    return p.join(temp, ErrorLogReader.shutdownLogFileName);
  }

  static Future<String?> _readTail(String path, int maxBytes) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final raf = await file.open();
    try {
      final length = await raf.length();
      final start = length > maxBytes ? length - maxBytes : 0;
      await raf.setPosition(start);
      final bytes = await raf.read(length - start);
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      await raf.close();
    }
  }
}
