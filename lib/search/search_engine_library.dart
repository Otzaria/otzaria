import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/utils/file/windows_library_preload.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

/// טעינת ספריית מנוע החיפוש הנייטיבית ואתחול [RustLib] ב-UI isolate.
abstract final class SearchEngineLibrary {
  static Future<void>? _loading;

  static bool _loaded = false;

  /// Reading a report must never open an index or initialize Rust.
  static Map<String, dynamic>? get loadedBuildInfo {
    if (!_loaded) return null;
    try {
      return jsonDecode(nativeBuildInfo()) as Map<String, dynamic>;
    } catch (error) {
      debugPrint('Native search build information unavailable: $error');
      return null;
    }
  }

  static void _bindDiagnostics() {
    _loaded = true;
    final diagnostics = DeveloperDiagnostics.instance;
    void updateTracing() => setEngineTracing(enabled: diagnostics.isCollecting);
    diagnostics.collectionState.addListener(updateTracing);
    if (diagnostics.isCollecting) updateTracing();
    diagnostics.searchEngineSnapshot = () async => {
      'build': loadedBuildInfo,
      'requests': await _requestTraces(diagnostics.collectionStartUs),
      'highlightPatterns': ?await TantivyDataProvider.instanceIfCreated
          ?.highlightPatternStatsIfReady(),
    };
  }

  // The native ring survives toggling collection. An earlier request can
  // finish after a new session starts, even if the ring was drained on toggle.
  static Future<Map<String, dynamic>> _requestTraces(int? startUs) async {
    final batch = jsonDecode(await takeEngineTraces()) as Map<String, dynamic>;
    final records = batch['traces'] as List<dynamic>;
    batch['traces'] = [
      if (startUs != null)
        for (final record in records.whereType<Map<String, dynamic>>())
          if ((record['started_unix_us'] as int) >= startUs) record,
    ];
    return batch;
  }

  /// מאתחל את [RustLib] פעם אחת לתהליך; כל הקוראים חולקים אותו Future.
  static Future<void> ensureLoaded() => _loading ??= loadWith(
    preload: _preloadOnHelperIsolate,
    init: RustLib.init,
  ).then((_) => _bindDiagnostics());

  /// טוען את ה-DLL ב-isolate עזר ואז מאתחל; כשל בטעינה המוקדמת אינו סופי.
  @visibleForTesting
  static Future<void> loadWith({
    required Future<void> Function() preload,
    required Future<void> Function() init,
  }) async {
    try {
      await preload();
    } catch (_) {
      // init טוען בעצמו ומדווח על הכשל האמיתי.
    }
    await init();
  }

  static Future<void> _preloadOnHelperIsolate() async {
    if (!Platform.isWindows) return;
    await preloadOnHelperIsolate(
      '${RustLib.kDefaultExternalLibraryLoaderConfig.stem}.dll',
    );
  }

  /// FFI מאפשר ל-GC להמשיך בזמן טעינת ה-DLL; DynamicLibrary.open ברקע עדיין עוצר אותו.
  /// אחרי הטעינה כאן, RustLib.init רק מעלה את מונה ההפניות.
  @visibleForTesting
  static Future<void> preloadOnHelperIsolate(String path) => Isolate.run(() {
    if (!preloadWindowsLibrary(path)) {
      throw StateError('LoadLibraryW("$path") failed');
    }
  });
}
