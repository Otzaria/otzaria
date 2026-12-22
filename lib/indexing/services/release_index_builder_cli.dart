import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/search/seforim/app_sql_connection.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:seforim_search/seforim_db.dart';
import 'package:seforim_search/seforim_search.dart';
import 'package:path/path.dart' as p;

class ReleaseIndexBuilderCliExitCode {
  static const int success = 0;
  static const int buildFailed = 1;
  static const int usageError = 64;
}

/// הגדרות בניית אינדקס הספרייה עבור חבילת ההפצה המלאה.
class ReleaseIndexBuilderConfig {
  final String libraryPath;
  final String indexPath;
  final String dataPath;

  const ReleaseIndexBuilderConfig({
    required this.libraryPath,
    required this.indexPath,
    required this.dataPath,
  });
}

typedef ReleaseIndexBuild =
    Future<void> Function(
      ReleaseIndexBuilderConfig config,
      void Function(String message) log,
    );

/// פקודת headless שבונה אינדקס Tantivy מאותו DB ואותו מנוע של האפליקציה.
class ReleaseIndexBuilderCli {
  static Future<int> run(
    List<String> args, {
    StringSink? out,
    StringSink? err,
    ReleaseIndexBuild? build,
  }) async {
    final outSink = out ?? stdout;
    final errSink = err ?? stderr;
    final parsed = _parse(args, errSink);
    if (parsed == null) return ReleaseIndexBuilderCliExitCode.usageError;
    if (parsed == _helpConfig) {
      printUsage(outSink);
      return ReleaseIndexBuilderCliExitCode.success;
    }

    try {
      await (build ?? _buildIndex)(parsed, outSink.writeln);
      outSink.writeln('אינדקס ההפצה נבנה בהצלחה: ${parsed.indexPath}');
      return ReleaseIndexBuilderCliExitCode.success;
    } catch (error, stackTrace) {
      errSink.writeln('בניית אינדקס ההפצה נכשלה: $error');
      errSink.writeln(stackTrace);
      return ReleaseIndexBuilderCliExitCode.buildFailed;
    }
  }

  static const _helpConfig = ReleaseIndexBuilderConfig(
    libraryPath: '',
    indexPath: '',
    dataPath: '',
  );

  static ReleaseIndexBuilderConfig? _parse(
    List<String> args,
    StringSink err,
  ) {
    String? libraryPath;
    String? indexPath;
    String? dataPath;

    for (var i = 0; i < args.length; i++) {
      final argument = args[i];
      if (argument == '--help' || argument == '-h') return _helpConfig;

      String? value;
      if (argument == '--library' ||
          argument == '--index' ||
          argument == '--data') {
        if (i + 1 >= args.length) {
          err.writeln('שגיאה: ל-$argument חסר נתיב.');
          printUsage(err);
          return null;
        }
        value = args[++i];
      }

      if (argument == '--library') {
        libraryPath = value;
      } else if (argument == '--index') {
        indexPath = value;
      } else if (argument == '--data') {
        dataPath = value;
      } else if (argument.startsWith('--library=')) {
        libraryPath = argument.substring('--library='.length);
      } else if (argument.startsWith('--index=')) {
        indexPath = argument.substring('--index='.length);
      } else if (argument.startsWith('--data=')) {
        dataPath = argument.substring('--data='.length);
      } else if (value == null) {
        err.writeln('שגיאה: ארגומנט לא מוכר: $argument');
        printUsage(err);
        return null;
      }
    }

    if ([libraryPath, indexPath, dataPath].any((value) => value == null)) {
      err.writeln('שגיאה: חובה לציין --library, --index ו---data.');
      printUsage(err);
      return null;
    }

    return ReleaseIndexBuilderConfig(
      libraryPath: p.absolute(libraryPath!),
      indexPath: p.absolute(indexPath!),
      dataPath: p.absolute(dataPath!),
    );
  }

  static Future<void> _buildIndex(
    ReleaseIndexBuilderConfig config,
    void Function(String message) log,
  ) async {
    final libraryDirectory = Directory(config.libraryPath);
    final database = File(
      p.join(config.libraryPath, DatabaseConstants.databaseFileName),
    );
    if (!libraryDirectory.existsSync() || !database.existsSync()) {
      throw StateError('לא נמצא מסד ספרייה ב-${database.path}');
    }

    final indexDirectory = Directory(config.indexPath);
    if (indexDirectory.existsSync() && indexDirectory.listSync().isNotEmpty) {
      throw StateError('תיקיית האינדקס חייבת להיות ריקה: ${config.indexPath}');
    }
    indexDirectory.createSync(recursive: true);
    Directory(config.dataPath).createSync(recursive: true);

    WidgetsFlutterBinding.ensureInitialized();
    AppPaths.configureDataRootPathForProcess(config.dataPath);
    await Settings.init(
      cacheProvider: _MemoryCacheProvider({
        SettingsRepository.keyLibraryPath: config.libraryPath,
        SettingsRepository.keyLibraryFolderName: '',
        SettingsRepository.keyIndexPath: config.indexPath,
        SettingsRepository.keyDatabasesPath: p.join(
          config.dataPath,
          'databases',
        ),
      }),
    );
    final libraryProvider = DatabaseLibraryProvider.instance;
    await libraryProvider.initialize();
    final library = await libraryProvider.buildLibraryCatalog(
      const {},
      config.libraryPath,
    );
    if (library.getAllBooks().isEmpty) {
      throw StateError('מסד הספרייה אינו מכיל ספרים לאינדוקס');
    }
    DataRepository.instance.library = Future.value(library);

    // The app's own open: builds the library index, then re-sorts it into the
    // app's catalogue order (app_order.stamp), as on a user's first start.
    log('בונה את אינדקס הספרייה...');
    SeforimBackend.migrateLegacyIndexes = false;
    final backend = SeforimBackend.instance;
    var lastStage = '';
    void report() {
      final state = backend.progress.value;
      if (state == null) return;
      final line = '${state.stage.name} ${state.done}/${state.total}';
      if (line != lastStage &&
          (state.done % 500000 < 1000 || state.done == state.total)) {
        lastStage = line;
        log('התקדמות: $line');
      }
    }

    backend.progress.addListener(report);
    try {
      await backend.operations();
    } finally {
      backend.progress.removeListener(report);
      await backend.close();
    }
    // The user's own index is made on their machine; never ship one.
    final userIndex = Directory(await SeforimBackend.userIndexDir());
    if (userIndex.existsSync()) userIndex.deleteSync(recursive: true);
    final libraryIndex = await SeforimBackend.indexDir();
    verifyReleaseIndex(libraryIndex);
    verifyIndexComplete(libraryIndex, database.path, log);
    writeIndexMeta(config.indexPath);
  }

  /// The file the release pipeline reads to tell whether this build's engine
  /// opens the shipped index (tool/release/fetch_prebuilt_library_index.sh).
  static const indexMetaFileName = 'otzaria_index_meta.json';

  @visibleForTesting
  static void writeIndexMeta(String indexPath) {
    File(p.join(indexPath, indexMetaFileName)).writeAsStringSync(
      jsonEncode({'format': indexFormat, 'schema_version': indexSchemaVersion}),
    );
  }

  @visibleForTesting
  static void verifyReleaseIndex(String libraryIndexPath) {
    if (SeforimLibrary.needsBuild(
      libraryIndexPath,
      options: SeforimBackend.indexOptions,
    )) {
      throw StateError('האינדקס נוצר, אך המנוע אינו פותח אותו כמות שהוא');
    }
    if (!File(p.join(libraryIndexPath, 'app_order.stamp')).existsSync()) {
      throw StateError('האינדקס נוצר בלי app_order.stamp');
    }
  }

  /// Otzaria's completeness check for this engine: the build feeds every
  /// line of every catalogue book in one pass, so the index is complete when
  /// it holds exactly the lines seforim.db has for its catalogue (a book left
  /// out, or cut short, shows as fewer lines).
  static void verifyIndexComplete(
    String libraryIndexPath,
    String databasePath,
    void Function(String message) log,
  ) {
    final db = appSeforimOpener(databasePath)();
    final int books;
    final int expected;
    try {
      final order = db.catalogBookOrder();
      final counts = db.bookLineCounts();
      books = order.length;
      expected = order.fold<int>(0, (sum, b) => sum + (counts[b] ?? 0));
    } finally {
      db.close();
    }
    final index = SeforimIndex.open(libraryIndexPath);
    final IndexInfo info;
    try {
      info = index.info();
    } finally {
      index.close();
    }
    log(
      'catalogue: $books books, $expected lines; index: ${info.numLines} lines',
    );
    checkLineCounts(
      expected: expected,
      indexed: info.numLines,
      payload: info.payload,
    );
  }

  @visibleForTesting
  static void checkLineCounts({
    required int expected,
    required int indexed,
    required String? payload,
  }) {
    if (expected <= 0) {
      throw StateError('the catalogue has no lines to index');
    }
    Object? built;
    try {
      final json = payload == null ? null : jsonDecode(payload);
      built = json is Map ? json['lines'] : null;
    } catch (_) {}
    if (built != expected || indexed != expected) {
      throw StateError(
        'incomplete index: the catalogue has $expected lines, the build fed '
        '$built and the index holds $indexed',
      );
    }
  }

  static void printUsage(StringSink out) {
    out.writeln(
      'שימוש: otzaria build-release-index '
      '--library <dir> --index <dir> --data <dir>\n'
      '\n'
      'בונה אינדקס חיפוש להפצה מתוך seforim.db שבתיקיית הספרייה.',
    );
  }
}

class _MemoryCacheProvider extends CacheProvider {
  final Map<String, Object?> _values;

  _MemoryCacheProvider(Map<String, Object?> values) : _values = Map.of(values);

  @override
  Future<void> init() async {}

  @override
  bool containsKey(String key) => _values.containsKey(key);

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      _values[key] as bool? ?? defaultValue;

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      _values[key] as double? ?? defaultValue;

  @override
  int? getInt(String key, {int? defaultValue}) =>
      _values[key] as int? ?? defaultValue;

  @override
  String? getString(String key, {String? defaultValue}) =>
      _values[key] as String? ?? defaultValue;

  @override
  Set getKeys() => _values.keys.toSet();

  @override
  T? getValue<T>(String key, {T? defaultValue}) {
    final value = _values[key];
    return value is T ? value : defaultValue;
  }

  @override
  Future<void> remove(String key) async => _values.remove(key);

  @override
  Future<void> removeAll() async => _values.clear();

  @override
  Future<void> setBool(String key, bool? value) async => _values[key] = value;

  @override
  Future<void> setDouble(String key, double? value) async =>
      _values[key] = value;

  @override
  Future<void> setInt(String key, int? value) async => _values[key] = value;

  @override
  Future<void> setObject<T>(String key, T? value) async => _values[key] = value;

  @override
  Future<void> setString(String key, String? value) async =>
      _values[key] = value;
}
