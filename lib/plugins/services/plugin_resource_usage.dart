import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/services/plugin_webview_diagnostics.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

/// מדידה של תהליך אחד. [cpuTimeMs] מצטבר מאז שהתהליך עלה.
typedef ProcessUsage = ({int privateBytes, int workingSetBytes, int cpuTimeMs});

/// תהליך שנסגר או שאין גישה אליו מוחזר כ-null, לפי הסדר של המזהים שהתבקשו.
typedef ProcessUsageBatch = ({int sampledAtMs, List<ProcessUsage?> processes});

typedef ProcessUsageReader = Future<ProcessUsageBatch> Function(List<int> pids);

/// צריכת הזיכרון והמעבד של תהליכי ה-WebView, לפי תוסף — ל-`plugin.getResourceUsage`.
///
/// לתוסף נמסרים מזהי תוספים ומספרים בלבד: כתובת הדף חושפת את שם המשתמש
/// (`file:`) ואת האתרים שתוסף אחר פתח.
class PluginResourceUsage {
  PluginResourceUsage({
    WebViewEnvironment? Function()? environment,
    ProcessUsageReader? readUsage,
    this._timeout = const Duration(seconds: 5),
  }) : _environment =
           environment ??
           (() => !kIsWeb && Platform.isWindows
               ? WebViewEnvironmentHolder.environment
               : null),
       _readUsage = readUsage ?? _windowsProcessUsage;

  static PluginResourceUsage instance = PluginResourceUsage();

  /// דגימה אחת משרתת את כל מי שביקש בפרק הזמן הזה, גם מתוספים שונים.
  static const minInterval = Duration(seconds: 1);

  final WebViewEnvironment? Function() _environment;
  final ProcessUsageReader _readUsage;
  final Duration _timeout;

  Future<Map<String, Object?>>? _sample;
  final Stopwatch _sampleAge = Stopwatch();

  /// [runningPluginIds] — תוספים שיש להם מנוע חי; כזה שלא נמצא לו תהליך
  /// מוחזר עם ערכים ריקים, ולא נעלם מהרשימה.
  Future<Map<String, Object?>> read({
    required List<InstalledPlugin> plugins,
    required Set<String> runningPluginIds,
  }) {
    final recent = _sample;
    if (recent != null && _sampleAge.elapsed < minInterval) return recent;
    final sample = _measure(plugins, runningPluginIds);
    _sample = sample;
    _sampleAge
      ..reset()
      ..start();
    sample.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_sample, sample)) _sample = null;
      },
    );
    return sample;
  }

  Future<Map<String, Object?>> _measure(
    List<InstalledPlugin> plugins,
    Set<String> running,
  ) async {
    final environment = _environment();
    if (environment == null) return _unsupported();
    final List<BrowserProcessInfo> infos;
    try {
      infos = await requestPluginProcessInfos(environment).timeout(_timeout);
    } on PlatformException catch (e) {
      if (e.code == 'process_info_unsupported') return _unsupported();
      throw Exception('error.unavailable: process list is not available');
    } on TimeoutException {
      throw Exception('error.unavailable: process list timed out');
    }

    final renderers = [
      for (final info in infos)
        if (info.kind == BrowserProcessKind.RENDERER && info.processId != null)
          info,
    ];
    // בגרסאות WebView2 ישנות אין מידע על הדפים, ואז אי אפשר לשייך תהליך לתוסף.
    if (renderers.every((info) => info.frameInfos == null)) {
      return _unsupported();
    }

    final pidsByPlugin = <String, Set<int>>{};
    for (final info in renderers) {
      for (final id in pluginIdsOfProcess(info, plugins)) {
        pidsByPlugin.putIfAbsent(id, () => {}).add(info.processId!);
      }
    }
    final pids = {for (final ids in pidsByPlugin.values) ...ids}.toList();
    final batch = await _readUsage(pids);
    final usageByPid = {
      for (final (index, pid) in pids.indexed) pid: ?batch.processes[index],
    };

    return {
      'supported': true,
      'sampledAt': batch.sampledAtMs,
      'processorCount': Platform.numberOfProcessors,
      'plugins': [
        for (final plugin in plugins)
          if (pidsByPlugin.containsKey(plugin.pluginId) ||
              running.contains(plugin.pluginId))
            _pluginEntry(plugin.pluginId, [
              for (final pid in pidsByPlugin[plugin.pluginId] ?? const <int>{})
                ?usageByPid[pid],
            ]),
      ],
    };
  }

  static Map<String, Object?> _pluginEntry(
    String pluginId,
    List<ProcessUsage> processes,
  ) {
    int? sum(int Function(ProcessUsage) value) => processes.isEmpty
        ? null
        : processes.fold<int>(0, (total, process) => total + value(process));
    return {
      'pluginId': pluginId,
      'processCount': processes.length,
      'privateBytes': sum((process) => process.privateBytes),
      'workingSetBytes': sum((process) => process.workingSetBytes),
      'cpuTimeMs': sum((process) => process.cpuTimeMs),
    };
  }

  static Map<String, Object?> _unsupported() => {
    'supported': false,
    'sampledAt': DateTime.now().millisecondsSinceEpoch,
    'processorCount': Platform.numberOfProcessors,
    'plugins': const <Object?>[],
  };
}

/// התוספים שדף שלהם רץ בתהליך [info]. דף שאינו של תוסף אינו משויך לאיש.
@visibleForTesting
Set<String> pluginIdsOfProcess(
  BrowserProcessInfo info,
  List<InstalledPlugin> plugins,
) => {
  for (final frame in info.frameInfos ?? const <FrameInfo>[])
    if (frame.request?.url case final url?)
      for (final plugin in plugins)
        if (_servesPage(plugin, url)) plugin.pluginId,
};

bool _servesPage(InstalledPlugin plugin, Uri url) {
  if (plugin.isLocalhostDev) {
    final entry = Uri.tryParse(plugin.entrypointPath);
    return entry != null &&
        entry.scheme == url.scheme &&
        entry.host == url.host &&
        entry.port == url.port;
  }
  if (pluginAssetOriginFor(plugin) case final origin?) {
    final authority = Uri.parse(origin);
    return url.scheme == authority.scheme && url.host == authority.host;
  }
  if (url.scheme != 'file') return false;
  // בלי query ו-fragment: toFilePath זורק עליהם, ותוספים מנווטים עם `#`.
  final path = Uri(scheme: 'file', host: url.host, path: url.path).toFilePath();
  return p.isWithin(plugin.resolvedRootPath, path);
}

// OpenProcess סינכרונית, ולכן ב-isolate עזר ולא ב-thread של הממשק.
Future<ProcessUsageBatch> _windowsProcessUsage(List<int> pids) => Isolate.run(
  () => (
    sampledAtMs: DateTime.now().millisecondsSinceEpoch,
    processes: [for (final pid in pids) _readWindowsProcess(pid)],
  ),
);

ProcessUsage? _readWindowsProcess(int processId) {
  final handle = OpenProcess(
    PROCESS_QUERY_LIMITED_INFORMATION,
    false,
    processId,
  );
  if (!handle.value.isValid) return null;
  final counters = calloc<PROCESS_MEMORY_COUNTERS>();
  // creation, exit, kernel, user
  final times = calloc<FILETIME>(4);
  try {
    final size = sizeOf<PROCESS_MEMORY_COUNTERS>();
    counters.ref.cb = size;
    if (!GetProcessMemoryInfo(handle.value, counters, size).value ||
        !GetProcessTimes(
          handle.value,
          times,
          times + 1,
          times + 2,
          times + 3,
        ).value) {
      return null;
    }
    return (
      privateBytes: counters.ref.PagefileUsage,
      workingSetBytes: counters.ref.WorkingSetSize,
      cpuTimeMs: (_ticks(times[2]) + _ticks(times[3])) ~/ 10000,
    );
  } finally {
    calloc.free(times);
    calloc.free(counters);
    handle.value.close();
  }
}

/// FILETIME ביחידות של 100 ננו-שניות.
int _ticks(FILETIME time) => (time.dwHighDateTime << 32) | time.dwLowDateTime;
