import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/search/seforim/app_sql_connection.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_search/seforim_db.dart';
import 'package:otzaria_search/otzaria_search.dart';
import 'package:path/path.dart' as p;

class ReleaseIndexBuilderCliExitCode {
  static const int success = 0;
  static const int buildFailed = 1;
  static const int usageError = 64;
}

/// שורת התקדמות ליומן, אחת לכל 500 ספרים; null כשאין מה לרשום. הבנייה שולחת
/// ספירה לכל היותר פעם ב-100ms, ולכן נרשמת הספירה הראשונה של כל 500.
@visibleForTesting
String? Function(IndexBuildProgress state) releaseProgressLines() {
  var lastLine = '', lastStep = '';
  return (state) {
    final line = '${state.stage.name} ${state.done}/${state.total}';
    final step = '${state.stage.name} ${state.done ~/ 500}';
    if (line == lastLine || step == lastStep && state.done != state.total) {
      return null;
    }
    lastLine = line;
    lastStep = step;
    return line;
  };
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

typedef ReleaseIndexBuild = Future<void> Function(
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
    final unsupported = SqliteDataProvider.instance.unsupportedDbSchemaVersion;
    if (unsupported != null) {
      throw StateError(
        'המסד בסכמה $unsupported, וגרסה זו קוראת עד סכמה '
        '${DatabaseConstants.readableDbSchemaVersion}',
      );
    }
    final library = await libraryProvider.buildLibraryCatalog(
      const {},
      config.libraryPath,
    );
    final books = library.getAllBooks();
    if (books.isEmpty) {
      throw StateError('מסד הספרייה אינו מכיל ספרים לאינדוקס');
    }
    DataRepository.instance.library = Future.value(library);

    // הבנייה של האפליקציה עצמה, בסדר הספרים שלה, עד סוף המיזוג
    log('נמצאו ${books.length} ספרים; מתחיל אינדוקס...');
    final backend = SeforimBackend.instance;
    final lineOf = releaseProgressLines();
    void report(IndexBuildProgress state) {
      if (lineOf(state) case final line?) log('התקדמות: $line');
    }

    try {
      await backend.buildLibraryIndex(onProgress: report);
    } finally {
      await backend.closeForIndexReplace();
    }
    // The user's own index is made on their machine; never ship one.
    final userIndex = Directory(await SeforimBackend.userIndexDir());
    if (userIndex.existsSync()) userIndex.deleteSync(recursive: true);
    final libraryIndex = await SeforimBackend.indexDir();
    verifyReleaseIndex(libraryIndex);
    final info = verifyIndexComplete(
      libraryIndex,
      database.path,
      libraryBooks: [
        for (final book in library.getIndexableBooks())
          if (IndexingRepository.isIndexableBook(book))
            BookIdentity.indexedFilePath(book),
      ],
      log: log,
    );
    writeIndexMeta(config.indexPath, info);
  }

  /// The file the release pipeline reads to tell whether this build's engine
  /// opens the shipped index (tool/release/fetch_prebuilt_library_index.sh).
  static const indexMetaFileName = 'otzaria_index_meta.json';

  /// גרסת חוקי הטקסט של ערכות הווקטורים שהאפליקציה מתקינה
  /// (`LINE_TEXT_VERSION` במנוע הסמנטי); ערכה בגרסה אחרת נדחית בשחרור.
  static const lineTextVersion = 4;

  @visibleForTesting
  static void writeIndexMeta(String indexPath, IndexInfo info) {
    File(p.join(indexPath, indexMetaFileName)).writeAsStringSync(
      jsonEncode({
        'format': indexFormat,
        'schema_version': indexSchemaVersion,
        'engine_version': SeforimIndex.nativeVersion,
        'line_text_version': lineTextVersion,
        'options': {
          'positions': info.positions,
          'keepMarks': info.keepMarks,
          'textParts': info.textParts,
        },
      }),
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
  }

  /// מוכיח שהאינדקס שלם: כל ספר בר-אינדוקס של הספרייה נמצא במסד, כל שורה
  /// נמצאת באינדקס תחת הספר שלה, ואין בו שורות אחרות. ההערות נספרות לחוד.
  @visibleForTesting
  static IndexInfo verifyIndexComplete(
    String libraryIndexPath,
    String databasePath, {
    required Iterable<String> libraryBooks,
    required void Function(String message) log,
  }) {
    final db = SeforimSqlDb(databasePath, openAppSeforimConnection);
    final index = SeforimIndex.open(libraryIndexPath, noMerge: true);
    try {
      // כשל מיזוג (כמו דיסק מלא) אינו מכשיל את הבנייה, והמיזוג היה עובר
      // לכל משתמש
      if (index.backgroundMergePending) {
        throw StateError('מיזוג האינדקס לא הסתיים');
      }
      final info = index.info();
      final lines = _verifyLines(index, db);
      final indexed = {
        for (final id in lines.keys) BookIdentity.officialBookKey(id),
      };
      final missing = libraryBooks.where((key) => !indexed.contains(key));
      if (missing.isNotEmpty) {
        throw StateError(
          'חסרים באינדקס ${missing.length} ספרים הניתנים לאינדוקס: '
          '${missing.take(5).join(', ')}',
        );
      }
      checkLineCounts(
        lines: lines,
        indexed: info.numLines,
        payload: info.payload,
        hashes: db.bookContentHashes(),
      );
      final notes = _verifyNotes(db);
      log(
        'נבדקו ${lines.length} ספרים, ${info.numLines} שורות '
        'ו-$notes הערות שוליים',
      );
      return info;
    } finally {
      index.close();
      db.close();
    }
  }

  /// מספר השורות של כל ספר במסד, אחרי שכל שורה נמצאה באינדקס תחת ספרה.
  static Map<int, int> _verifyLines(SeforimIndex index, SeforimSqlDb db) {
    const chunk = 100000;
    final lines = {
      for (final row in db.connection.select('SELECT id FROM book'))
        row[0] as int: 0,
    };
    final broken = <int, int>{};
    var last = -1;
    while (true) {
      final rows = db.connection.select(
        'SELECT id, bookId FROM line WHERE id > ? ORDER BY id LIMIT $chunk',
        [last],
      );
      if (rows.isEmpty) break;
      last = rows.last[0] as int;
      final books = index.firstValues('book_id', [
        for (final row in rows) row[0] as int,
      ]);
      for (var i = 0; i < rows.length; i++) {
        final book = rows[i][1] as int;
        lines[book] = (lines[book] ?? 0) + 1;
        if (books[i] != book) broken[book] = (broken[book] ?? 0) + 1;
      }
    }
    if (broken.isNotEmpty) {
      throw StateError(
        'חסרות באינדקס שורות של ${broken.length} ספרים (ספר: שורות): '
        '${Map.fromEntries(broken.entries.take(5))}',
      );
    }
    return lines;
  }

  /// מספר הערות השוליים. הן חלק מהשורה שלהן ולא שורות באינדקס, והבנייה
  /// מדלגת בשקט על הערה שאינה נקראת — לכן כולן נקראות כאן שוב.
  static int _verifyNotes(SeforimSqlDb db) {
    if (!db.hasNotes) return 0;
    final expected =
        db.connection.select('SELECT count(*) FROM line_note').first[0] as int;
    final sources = [
      for (final row in db.connection.select(
        'SELECT DISTINCT lineId FROM line_note',
      ))
        row[0] as int,
    ];
    var read = 0;
    for (var i = 0; i < sources.length; i += 10000) {
      final rows = db.lineNoteRows(sources.skip(i).take(10000));
      read += rows.values.fold<int>(0, (sum, notes) => sum + notes.length);
    }
    if (read != expected) {
      throw StateError(
        'רק $read מתוך $expected הערות שוליים נקראות ושייכות לשורה קיימת',
      );
    }
    return read;
  }

  /// [lines]: שורות כל ספר במסד; [hashes]: גיבוב כל ספר, שנרשם אחרת לספר
  /// עם שורה פגומה. בלי רישום הספרים האינדקס נבנה מחדש אצל כל משתמש.
  @visibleForTesting
  static void checkLineCounts({
    required Map<int, int> lines,
    required int indexed,
    required String? payload,
    Map<int, int>? hashes,
  }) {
    final expected = lines.values.fold<int>(0, (sum, n) => sum + n);
    if (expected <= 0) throw StateError('אין במסד שורות לאינדוקס');
    Object? json;
    try {
      json = payload == null ? null : jsonDecode(payload);
    } on FormatException {
      json = null;
    }
    final built = json is Map ? json['lines'] : null;
    if (built != expected || indexed != expected) {
      throw StateError(
        'האינדקס אינו שלם: במסד $expected שורות, הבנייה רשמה $built '
        'ובאינדקס $indexed',
      );
    }
    json as Map;
    if (json['format'] != indexSchemaVersion ||
        (json['db'] ?? '') == '' ||
        json['order'] == null ||
        json['line_ids'] is! Map) {
      throw StateError('רישום המצב באינדקס חסר: ${json.keys.join(', ')}');
    }
    final recorded = json['books'];
    if (recorded is! Map ||
        recorded.length != lines.length ||
        lines.entries.any((e) {
          final book = recorded['${e.key}'];
          return book is! List ||
              book.length < 2 ||
              book[1] != e.value ||
              (hashes != null && book[0] != hashes[e.key]);
        })) {
      throw StateError('רישום הספרים באינדקס חסר או אינו תואם למסד');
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
