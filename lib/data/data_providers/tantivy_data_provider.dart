import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:otzaria/indexing/utils/pending_reindex_store.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/search/library_line_source.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/indexing/services/indexing_diagnostics.dart';

/// מנהל את מנוע Tantivy; מצב הספרים המאונדקסים נקרא מהאינדקס עצמו.
class TantivyDataProvider {
  static const SearchEngineGateway _searchGateway = SearchEngineGateway();

  /// סטטוסים של [checkIndexCompatibility] שמשמעותם שהאינדקס הקיים אינו
  /// תואם למנוע הנוכחי וחובה לאפס ולבנות אותו מחדש.
  static const Set<String> _rebuildRequiredStatuses = {
    'rebuild_required',
    'engine_too_old',
  };

  /// Instance of the search engine pointing to the index directory
  Future<SearchEngine> get engine {
    AttachedLibraryRegistry.instance.noteEngineUse();
    return _lifecycleOperation == null ? _availableEngine() : _afterLifecycle();
  }

  // Only engines opened here own bundled dictionaries. Injected engines keep
  // the dictionaries installed by their caller. Each reopen gets fresh gates.
  final _dictionaries =
      Expando<
        ({RetryableInit<void> morphology, RetryableInit<void> lexicons})
      >();

  Future<SearchEngine> engineForSearch(SearchEngineRequest request) {
    if (request.searchMode == SearchMode.fuzzy) {
      return _withDictionaries(morphology: true, query: request.query);
    }
    if (_usesLexicons(request)) {
      return _withDictionaries(morphology: false, query: request.query);
    }
    return engine;
  }

  /// Whether [request]'s results depend on a loaded dictionary.
  static bool usesDictionaries(SearchEngineRequest request) =>
      request.searchMode == SearchMode.fuzzy || _usesLexicons(request);

  static bool _usesLexicons(SearchEngineRequest request) {
    bool usesLexicon(Map<String, bool> options) =>
        options['תרגום ארמי'] == true || options['ראשי תיבות'] == true;
    return request.searchOptions.values.any(usesLexicon) ||
        (request.searchMode == SearchMode.advanced &&
            request.negativeSearchOptions.values.any(usesLexicon));
  }

  /// Fuzzy and semantic searches can use lexical.db, including passage highlights.
  Future<SearchEngine> engineForMorphology() =>
      _withDictionaries(morphology: true);

  Future<SearchEngine> _withDictionaries({
    required bool morphology,
    String? query,
  }) async {
    while (true) {
      final opening = engine;
      final generation = _engineInit.current;
      final value = await opening;
      // Access during a lifecycle change can return a wrapper Future. Tie
      // both the handle and the load to the same underlying generation.
      if (generation == null || !isCurrentEngine(generation)) continue;
      if (!identical(opening, generation) &&
          (!identical(value, await generation) ||
              !isCurrentEngine(generation))) {
        continue;
      }
      final gates = _dictionaries[value];
      // Parsing a wrapped regex calls Rust synchronously. The engine must
      // finish opening first, even for the first search on a cold start.
      if (gates != null && (query == null || !UserRegexQuery.isValid(query))) {
        if (morphology) {
          await gates.morphology.ensure(
            () => _loadDiagnostics.phase('prepareMagicDictionary', () async {
              await MagicDictionaryDownloader.installStagedBeforeAttach(
                await AppPaths.getMagicDictionaryPath(),
              );
              await _attachMagicDictionary(value);
            }),
          );
        } else {
          await gates.lexicons.ensure(
            () => _loadDiagnostics.phase(
              'prepareSearchLexicons',
              () => _attachSearchLexicons(value),
            ),
          );
        }
      }
      if (isCurrentEngine(generation)) return value;
    }
  }

  /// בודק את זהות המנוע בלי לאתחל אותו או להמתין לפתיחה מחדש.
  bool isCurrentEngine(Future<SearchEngine> generation) =>
      !_engineClosed &&
      _lifecycleOperation == null &&
      identical(_engineInit.current, generation);

  set engine(Future<SearchEngine> value) {
    _engineClosed = false;
    _engineInit.start(() => value.then(_restoreEconomyIndexing));
  }

  bool _engineClosed = false;
  Future<void>? _lifecycleOperation;

  Future<SearchEngine> _availableEngine() => _engineClosed
      ? Future.error(StateError('The search engine is closed'))
      : _engineInit.ensure(_createEngine);

  Future<SearchEngine> _afterLifecycle() async {
    while (_lifecycleOperation != null) {
      final pending = _lifecycleOperation!;
      await pending;
    }
    return _availableEngine();
  }

  Future<T> _runLifecycle<T>(Future<T> Function() action) {
    final result = (_lifecycleOperation ?? Future<void>.value()).then(
      (_) => action(),
    );
    final settled = result.then<void>((_) {}, onError: (Object _) {});
    _lifecycleOperation = settled;
    unawaited(
      settled.whenComplete(() {
        if (identical(_lifecycleOperation, settled)) _lifecycleOperation = null;
      }),
    );
    return result;
  }

  bool _economyIndexing = false;
  Future<void> _economyUpdate = Future<void>.value();
  bool get isEconomyIndexing => _economyIndexing;

  /// בחירת המשתמש נשמרת בהפעלה, גם כששחזור פותח מנוע חדש.
  Future<void> setEconomyIndexing(bool enabled) {
    final update = _economyUpdate.then((_) async {
      while (true) {
        final value = await engine;
        final current = _engineInit.current;
        if (current == null ||
            !identical(value, await current) ||
            _lifecycleOperation != null) {
          continue;
        }
        try {
          await value.setEconomyIndexing(enabled: enabled);
        } catch (_) {
          if (_lifecycleOperation != null ||
              !identical(current, _engineInit.current)) {
            continue;
          }
          rethrow;
        }
        if (!identical(current, _engineInit.current)) continue;
        _economyIndexing = enabled;
        return;
      }
    });
    _economyUpdate = update.then<void>((_) {}, onError: (Object _) {});
    return update;
  }

  Future<SearchEngine> _restoreEconomyIndexing(SearchEngine engine) async {
    try {
      if (_economyIndexing) await engine.setEconomyIndexing(enabled: true);
    } catch (_) {
      await _closeEngine(engine);
      rethrow;
    }
    return engine;
  }

  final RetryableInit<SearchEngine> _engineInit = RetryableInit<SearchEngine>();

  /// Track if index is being reopened to prevent concurrent reopens
  final ReopenGate _reopenGate = ReopenGate();

  static TantivyDataProvider? _instance;
  static TantivyDataProvider get instance =>
      _instance ??= TantivyDataProvider._internal();
  static set instance(TantivyDataProvider value) => _instance = value;

  /// מחזיר את הספק רק אם כבר נוצר; תחזוקת זיכרון אינה פותחת מנוע.
  static TantivyDataProvider? get instanceIfCreated => _instance;

  /// Reads native counters only for an already initialized, current index.
  Future<Map<String, dynamic>?> highlightPatternStatsIfReady() async {
    final generation = _engineInit.current;
    if (!isEngineReady || generation == null || !isCurrentEngine(generation)) {
      return null;
    }
    final value = await generation;
    if (!isCurrentEngine(generation)) return null;
    final stats = await engineHighlightPatternStats(engine: value);
    return isCurrentEngine(generation)
        ? jsonDecode(stats) as Map<String, dynamic>
        : null;
  }

  final _loadDiagnostics = IndexLoadDiagnostics();
  bool? _indexedBooksLoaded;

  /// תמונה מהזיכרון בלבד; אינה פותחת מנוע או סורקת את האינדקס.
  Map<String, Object?> collectDiagnostics({bool includeActiveElapsed = true}) {
    final available = isEngineReady;
    return {
      'initialized': available,
      'closed': _engineClosed,
      'lifecyclePending': _lifecycleOperation != null,
      'indexing': isIndexing.value,
      'deferred': isIndexingDeferred.value,
      'economy': isEconomyIndexing,
      if (!_engineClosed) 'temporaryFallback': isTempFallback,
      if (indexResetFailed.value) 'resetFailed': true,
      'compatibility': _engineClosed
          ? 'unavailable'
          : _indexCompatibility?.status ?? 'unknown',
      if (!_engineClosed && _indexCompatibility != null)
        'requiresRebuild': requiresManualReindex,
      'indexedBooksStatus': switch ((_engineClosed, _indexedBooksLoaded)) {
        (true, _) => 'unavailable',
        (false, null) => 'notLoaded',
        (false, true) => 'loaded',
        (false, false) => 'failed',
      },
      if (available && _indexedBooksLoaded == true)
        'cachedIndexedBooks': indexedFilePaths.length,
      'load': _loadDiagnostics.collect(
        includeActiveElapsed: includeActiveElapsed,
      ),
    };
  }

  /// תוצאת בדיקת התאימות של האינדקס, כפי שנקראה מהאינדקס עצמו
  /// (otzaria_index_meta.json או meta.json של Tantivy) דרך מנוע החיפוש.
  IndexCompatibility? _indexCompatibility;
  IndexCompatibility? get indexCompatibility => _indexCompatibility;
  @visibleForTesting
  set indexCompatibility(IndexCompatibility? value) =>
      _indexCompatibility = value;

  /// Indicates whether the indexing process is currently running
  ValueNotifier<bool> isIndexing = ValueNotifier(false);

  /// ספרים חסרים באינדקס, והאינדוקס שלהם ממתין לסיום עדכון הספרייה בעלייה.
  final ValueNotifier<bool> isIndexingDeferred = ValueNotifier(false);

  /// המנוע רץ על אינדקס זמני כי פתיחת אינדקס הדיסק נכשלה. במצב זה אסור
  /// לאנדקס — הכתיבות היו הולכות לתיקייה זמנית שנזרקת בהפעלה הבאה.
  bool isTempFallback = false;

  /// התיקייה שהמנוע נפתח עליה בפועל. שונה מ-[AppPaths.getIndexPath] כשהפתיחה
  /// נפלה למסלול חלופי (הסגר אינדקס פגום, או fallback זמני).
  String? activeIndexPath;

  /// מסמן שקריאת מצב האינדקס מהאינדקס עצמו ([indexedFilePaths]) הסתיימה.
  /// עד שהערך הופך ל-true, אסור להסיק "אין אינדקס" מ-indexedFilePaths.isEmpty.
  final ValueNotifier<bool> isInitialized = ValueNotifier(false);

  /// האם המנוע זמין, גם כשקריאת רשימת הספרים נכשלה.
  bool get isEngineReady =>
      !_engineClosed &&
      _lifecycleOperation == null &&
      (_indexedBooksLoaded != null || isInitialized.value);

  /// נתיבי הספרים (שדה filePath של המסמכים) שיש להם לפחות מסמך חי באינדקס.
  /// נקרא מהאינדקס עצמו בעת פתיחת המנוע, ומתעדכן בזיכרון תוך כדי אינדוקס.
  final Set<String> indexedFilePaths = {};

  final Future<SearchEngine> Function()? _createEngineForTesting;

  TantivyDataProvider._internal() : _createEngineForTesting = null {
    _startEngineInit();
  }

  @visibleForTesting
  TantivyDataProvider.forTesting(
    Future<SearchEngine> initialEngine, {
    Future<SearchEngine> Function()? createEngine,
  }) : _createEngineForTesting = createEngine {
    engine = initialEngine;
  }

  Future<SearchEngine> _createEngine() =>
      _loadDiagnostics.run(_createEngineImpl);

  Future<SearchEngine> _createEngineImpl() =>
      _createEngineForTesting?.call().then(_restoreEconomyIndexing) ??
      _initAll();

  Future<SearchEngine> _startEngineInit() {
    _engineClosed = false;
    return _engineInit.start(_createEngine);
  }

  /// בודק את תאימות האינדקס, פותח את המנוע, וקורא ממנו את רשימת
  /// הספרים המאונדקסים. בדיקת התאימות רצה לפני פתיחת המנוע, כי המנוע
  /// יוצר את תיקיית האינדקס (וכותב otzaria_index_meta.json) אם אינה קיימת.
  Future<SearchEngine> _initAll() async {
    // בפתיחה מחדש (reopen/clear) הערך כבר true; איפוס מונע מהצרכנים
    // להסיק "אין אינדקס" מ-indexedFilePaths בזמן שהטעינה מחדש רצה.
    isInitialized.value = false;
    indexedFilePaths.clear();
    isTempFallback = false;
    activeIndexPath = null;
    _indexedBooksLoaded = null;
    _indexCompatibility = null;

    final indexPath = await AppPaths.getIndexPath();
    await _loadDiagnostics.phase('lineSources', _prepareLibraryLineSource);
    _indexCompatibility = await _loadDiagnostics.phase(
      'compatibility',
      () => _checkIndexCompatibility(indexPath),
      succeeded: (result) => result != null,
    );

    // אינדקס בסכמה לא תואמת אינו נפתח כלל: המנוע נכנס לפאניקה בפתיחתו,
    // והכשל היה נספר בסנטינל ככשל-פתיחה ומזיז אינדקס תקין הצידה כ"פגום".
    final SearchEngine engine;
    if (isRebuildRequiredStatus(_indexCompatibility?.status)) {
      debugPrint('⚠️ האינדקס דורש בנייה מחדש — המנוע נפתח על אינדקס זמני');
      engine = await _openTempFallbackEngine();
    } else {
      engine = await _initEngine();
    }
    // תקציר התוצאות מגיע עם הניקוד והטעמים; התצוגה מסירה אותם לפי הגדרות הספר.
    setVocalizedSnippets(enabled: true);
    final paths = await _loadDiagnostics.phase<List<String>?>(
      'indexedBooks',
      () => _readIndexedFilePathsWithRetry(engine),
      succeeded: (result) => result != null,
    );

    // indexedFilePaths כעת משקפת את מצב האינדקס בפועל. צרכנים שמסיקים
    // "אין אינדקס" מתוך הקבוצה צריכים לחכות לסימן הזה כדי לא להציג שגוי בהפעלה.
    // קבוצה ריקה אחרי כשל אינה "אינדקס ריק": המנוע נשאר זמין לחיפוש, והסימן
    // נדלק רק כשהקריאה מצליחה ([indexedBooksReady]).
    await _restoreEconomyIndexing(engine);
    if (paths != null) indexedFilePaths.addAll(paths);
    final loaded = paths != null;
    _indexedBooksLoaded = loaded;
    isInitialized.value = loaded;
    return engine;
  }

  Future<List<String>?>? _indexedBooksRead;

  /// האם [indexedFilePaths] נקראה מהאינדקס. מי שמסיק ממנה ספרים חסרים או
  /// יתומים שואל כאן קודם; קריאה שנכשלה בפתיחה מנוסה שוב.
  Future<bool> indexedBooksReady() async {
    final value = await engine;
    final generation = _engineInit.current;
    if (generation == null ||
        !identical(value, await generation) ||
        !isCurrentEngine(generation)) {
      return false;
    }
    if (_indexedBooksLoaded != false) return true;
    final reading = _indexedBooksRead ??= _readIndexedFilePathsWithRetry(
      value,
      generation: generation,
    );
    final paths = await reading;
    if (identical(_indexedBooksRead, reading)) _indexedBooksRead = null;
    if (paths == null || !isCurrentEngine(generation)) return false;
    if (_indexedBooksLoaded == false) {
      indexedFilePaths.addAll(paths);
      _indexedBooksLoaded = true;
      isInitialized.value = true;
    }
    return true;
  }

  /// מוסר למנוע את ה-SQLite של Dart ואת נתיב seforim.db — לפני כל שימוש שלו
  /// ב-SQLite (המילון המורפולוגי וקריאת שורות התוצאה). כשל אינו עוצר אתחול.
  Future<void> _prepareLibraryLineSource() async {
    await LibraryLineSource.ensureHostSqlite();
    await LibraryLineSource.configure(DatabaseConstants.getDatabasePath());
    // המסד נפתח לפני שהמנוע נטען — ההגדרה בפתיחתו לא הגיעה אליו.
    final userBooksDbPath = UserBooksDatabaseHolder.instance.openDbPath;
    if (userBooksDbPath != null) {
      await UserBooksDatabaseHolder.configureSearchLineSource(userBooksDbPath);
    }
    await AttachedLibraryRegistry.instance.enableEngineSources();
  }

  /// קורא את תוצאת בדיקת התאימות מהאינדקס עצמו. כשל בבדיקה אינו עוצר את
  /// האתחול — המנוע ייפתח כרגיל והסטטוס יישאר לא ידוע (null).
  Future<IndexCompatibility?> _checkIndexCompatibility(String indexPath) async {
    try {
      final compatibility = await checkIndexCompatibility(path: indexPath);
      debugPrint(
        '🔎 תאימות אינדקס: ${compatibility.status} '
        '(נמצא: ${compatibility.foundSchemaVersion}, '
        'נדרש: ${compatibility.requiredSchemaVersion})',
      );
      return compatibility;
    } catch (e) {
      debugPrint('⚠️ בדיקת תאימות האינדקס נכשלה: $e');
      return null;
    }
  }

  /// קריאת רשימת הספרים מהמנוע; מוחלפת בטסטים.
  @visibleForTesting
  static Future<List<String>> Function(SearchEngine engine)
  readIndexedFilePaths = _readIndexedFilePaths;

  static Future<List<String>> _readIndexedFilePaths(SearchEngine engine) =>
      engine.getIndexedFilePaths();

  /// טוען מהאינדקס עצמו את רשימת הספרים שיש להם מסמכים חיים.
  /// מחזיר null בכשל — אין להסיק מכך שהאינדקס ריק.
  /// כשל חולף מקבל ניסיון נוסף אחד; כשל חוזר נרשם ב-errors.txt.
  Future<List<String>?> _readIndexedFilePathsWithRetry(
    SearchEngine engine, {
    Future<SearchEngine>? generation,
  }) async {
    final path = activeIndexPath;
    bool isCurrent() => generation == null || isCurrentEngine(generation);
    for (var attempt = 1; ; attempt++) {
      if (!isCurrent()) return null;
      try {
        final paths = await readIndexedFilePaths(engine);
        if (!isCurrent()) return null;
        debugPrint('📚 נקראו ${paths.length} ספרים מאונדקסים מהאינדקס');
        return paths;
      } catch (e, stackTrace) {
        if (!isCurrent()) return null;
        debugPrint('⚠️ קריאת הספרים המאונדקסים מהאינדקס נכשלה: $e');
        if (attempt == 2) {
          try {
            indexedBooksReadFailureLog(path, e, stackTrace);
          } catch (_) {
            // רישום הכשל אינו חלק מאתחול המנוע.
          }
          return null;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  /// כותב ל-errors.txt כשל בקריאת הספרים המאונדקסים; מוחלף בטסטים.
  @visibleForTesting
  static void Function(String? indexPath, Object error, StackTrace stackTrace)
  indexedBooksReadFailureLog = _appendIndexedBooksReadFailureToErrorLog;

  static void _appendIndexedBooksReadFailureToErrorLog(
    String? indexPath,
    Object error,
    StackTrace stackTrace,
  ) {
    if (kDebugMode) return;
    ErrorLogFile.appendInBackground(
      title: 'Search Index Books Read Failure',
      error: error,
      stackTrace: stackTrace,
      details: {'Phase': 'read indexed books', 'Index path': indexPath},
    );
  }

  /// טוען את מילון `lexical.db` (חיפוש מקורב) אל המנוע, אם הוא קיים.
  /// פעולה best-effort: כשל או קובץ חסר אינם שוברים את אתחול המנוע —
  /// החיפוש המקורב פשוט ימשיך ללא הרחבה מורפולוגית. מחזיר האם המילון נטען.
  Future<bool> _attachMagicDictionary(SearchEngine engine) async {
    try {
      final dictPath = await AppPaths.getMagicDictionaryPath();
      final loaded = await engine.setMagicDictionaryPath(path: dictPath);
      debugPrint(
        loaded
            ? '🔤 מילון מורפולוגי נטען לחיפוש המקורב: $dictPath'
            : 'ℹ️ אין מילון מורפולוגי ($dictPath) — חיפוש מקורב ללא הרחבה',
      );
      return loaded;
    } catch (e) {
      debugPrint('⚠️ טעינת המילון המורפולוגי נכשלה: $e');
      return false;
    }
  }

  /// מריץ את [replace] כשהמנוע אינו מחזיק את המילון — Windows חוסם החלפת
  /// קובץ פתוח — ואחריו טוען אותו מחדש, כדי שגם ב-POSIX ייקרא הקובץ החדש.
  Future<void> replaceMagicDictionaryDetached(
    Future<void> Function() replace,
  ) async {
    // מילון פתוח ב-Windows מוחלף בפתיחת המנוע הבאה כשהאינדוקס פעיל.
    if (isIndexing.value) return replace();
    await _runLifecycle(() async {
      final searchEngine = await _availableEngine();
      final gate = _dictionaries[searchEngine]?.morphology;
      // An automatic download before the first fuzzy search need only move
      // the file. Keep it unopened until a request actually needs it.
      if (gate != null && gate.current == null) return replace();
      await gate?.current?.catchError((Object _) {});
      final dictPath = await AppPaths.getMagicDictionaryPath();
      await searchEngine.setMagicDictionaryPath(path: '$dictPath.detached');
      try {
        await replace();
      } finally {
        await _attachMagicDictionary(searchEngine);
      }
    });
  }

  Future<SearchLexiconInput?> _bundledLexicon(String path) async {
    try {
      final data = await rootBundle.load(path);
      return SearchLexiconInput(
        path: path,
        bytes: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (e) {
      debugPrint('⚠️ טעינת $path נכשלה: $e');
      return null;
    }
  }

  Future<void> _attachSearchLexicons(SearchEngine engine) async {
    final translation = await _bundledLexicon('assets/dictionary.json');
    final acronyms = await _bundledLexicon('assets/search_acronyms.json');
    final prepared = await prepareSearchLexicons(
      translation: translation,
      acronyms: acronyms,
    );
    try {
      final status = await engine.installSearchLexicons(prepared: prepared);
      debugPrint(
        'מילוני חיפוש: תרגום=${status.translation}, ר"ת=${status.acronyms}',
      );
    } finally {
      prepared.dispose();
    }
  }

  /// מספר ניסיונות הפתיחה שנכשלו לפי תוכן קובץ הסנטינל. תוכן לא-מספרי
  /// (פורמט ישן ששמר תאריך) נספר ככישלון יחיד.
  @visibleForTesting
  static int sentinelFailedAttempts(String? content) =>
      int.tryParse(content?.trim() ?? '') ?? 1;

  /// האם להזיז את האינדקס הצידה: רק אחרי שני כשלונות פתיחה רצופים.
  /// כישלון בודד עשוי להיות kill של המשתמש בזמן האתחול — ניגוב מיידי
  /// היה זורק אינדקס תקין של שעות עבודה.
  @visibleForTesting
  static bool shouldDiscardIndex(int failedAttempts) => failedAttempts >= 2;

  Future<SearchEngine> _initEngine() async {
    String? indexPath;
    File? sentinelFile;

    try {
      indexPath = await AppPaths.getIndexPath();
      final canonicalIndexPath = indexPath;
      final parentDir = Directory(indexPath).parent;
      if (!await parentDir.exists()) {
        await parentDir.create(recursive: true);
      }

      sentinelFile = File('${parentDir.path}/.engine_init_started');

      // סנטינל שנשאר = הריצה הקודמת מתה בזמן פתיחת המנוע.
      var failedAttempts = 0;
      if (await sentinelFile.exists()) {
        String? content;
        try {
          content = await sentinelFile.readAsString();
        } catch (_) {}
        failedAttempts = sentinelFailedAttempts(content);
        debugPrint('⚠️ נמצא סנטינל פתיחה ($failedAttempts כשלונות קודמים)');
      }

      if (shouldDiscardIndex(failedAttempts)) {
        debugPrint('⚠️ שני כשלונות פתיחה רצופים — מזיז את האינדקס הצידה');
        try {
          if (await Directory(indexPath).exists()) {
            // Use rename instead of delete - much safer on Windows
            final corruptedPath =
                '${indexPath}_corrupted_${DateTime.now().millisecondsSinceEpoch}';
            await Directory(indexPath).rename(corruptedPath);
            debugPrint('📦 Moved corrupted index to $corruptedPath');
          }
        } catch (e) {
          debugPrint('❌ Failed to rename corrupted index: $e');
          // If rename fails, force use a new path
          indexPath =
              '${indexPath}_new_${DateTime.now().millisecondsSinceEpoch}';
        }
        failedAttempts = 0;
      }

      // הסנטינל מכסה רק את קריאת הפתיחה הנייטיבית: קריסה בטעינת המילונים
      // שאחריה אינה מעידה על אינדקס פגום ואסור שתנגב אותו.
      try {
        await sentinelFile.writeAsString('${failedAttempts + 1}');
      } catch (e) {
        debugPrint('⚠️ Failed to create sentinel file: $e');
      }

      // Ensure the index directory exists before opening the engine.
      final indexDir = Directory(indexPath);
      if (!await indexDir.exists()) {
        await indexDir.create(recursive: true);
      }

      // קריסה בפתיחה משאירה את הסנטינל להפעלה הבאה.
      final engine = await _loadDiagnostics.phase(
        'openIndex',
        () => SearchEngine.newInstance(path: indexPath!),
      );

      // הפתיחה הנייטיבית הצליחה — האינדקס תקין, הסנטינל מוסר מיד.
      activeIndexPath = indexPath;
      try {
        await sentinelFile.delete();
      } catch (_) {}
      await RustSearchEngineOperations.prepareCancellation(engine);

      // ניקוי שרידי ההסגר רץ ברקע; fallback פעיל מסוג _new_ מוחרג ממנו.
      unawaited(
        deleteQuarantinedIndexSiblings(
          canonicalIndexPath,
          activeIndexPath: indexPath,
        ),
      );

      _dictionaries[engine] = (
        morphology: RetryableInit<void>(),
        lexicons: RetryableInit<void>(),
      );

      return engine;
    } catch (e, stackTrace) {
      debugPrint('❌ Failed to initialize search engine: $e');
      _reportOpenFailure(indexPath, e, stackTrace);

      // כשל פתיחה חייב להצטבר בסנטינל, כדי שאינדקס שנכשל שוב ושוב
      // יגיע לסף ההסגר ולא יישאר תקוע בכל הפעלה.

      // Recover by falling back to temp memory index
      debugPrint('⚠️ Falling back to temporary in-memory index');
      try {
        return await _openTempFallbackEngine();
      } catch (e2) {
        debugPrint('❌ CRITICAL: Failed to create temp index: $e2');
        rethrow;
      }
    }
  }

  /// כותב את כשל פתיחת האינדקס ל-errors.txt; מוחלף בטסטים.
  @visibleForTesting
  static void Function(String? indexPath, Object error, StackTrace? stackTrace)
  openFailureLog = _appendOpenFailureToErrorLog;

  static void _reportOpenFailure(
    String? indexPath,
    Object error,
    StackTrace? stackTrace,
  ) {
    try {
      openFailureLog(indexPath, error, stackTrace);
    } catch (_) {
      // כשל בכתיבת הלוג אינו עוצר את המעבר לאינדקס הזמני.
    }
  }

  static void _appendOpenFailureToErrorLog(
    String? indexPath,
    Object error,
    StackTrace? stackTrace,
  ) {
    if (kDebugMode) return;
    ErrorLogFile.appendInBackground(
      title: 'Search Index Open Failure',
      error: error,
      stackTrace: stackTrace,
      details: indexOpenFailureDetails(indexPath),
    );
  }

  /// פרטים שכבר ידועים בזמן הכשל, בלי לפנות שוב לכונן שנכשל.
  @visibleForTesting
  static Map<String, String?> indexOpenFailureDetails(String? indexPath) => {
    'Phase': 'open index',
    'Index path': indexPath,
  };

  /// מנוע על תיקייה זמנית, כשאינדקס הדיסק אינו ניתן לפתיחה. במצב זה
  /// האינדוקס חסום ([isTempFallback]) כדי שכתיבות לא ילכו לתיקייה שנזרקת.
  Future<SearchEngine> _openTempFallbackEngine() async {
    final tempDir = await Directory.systemTemp.createTemp(
      'otzaria_temp_index_',
    );
    final engine = await _loadDiagnostics.phase(
      'openTemporaryIndex',
      () => SearchEngine.newInstance(path: tempDir.path),
    );
    await RustSearchEngineOperations.prepareCancellation(engine);
    isTempFallback = true;
    activeIndexPath = tempDir.path;
    return engine;
  }

  /// האם האיפוס נכשל והמנוע נשאר סגור עד ניסיון חוזר.
  final ValueNotifier<bool> indexResetFailed = ValueNotifier(false);

  /// האם האינדקס הקיים דורש איפוס ובנייה מחדש — לפי בדיקת התאימות שנקראה
  /// מהאינדקס עצמו, או כי האיפוס הקודם נכשל.
  bool get requiresManualReindex =>
      indexResetFailed.value ||
      isRebuildRequiredStatus(_indexCompatibility?.status);

  /// האם סטטוס תאימות נתון מחייב בנייה מחדש של האינדקס.
  @visibleForTesting
  static bool isRebuildRequiredStatus(String? status) =>
      _rebuildRequiredStatuses.contains(status);

  Future<void> _handleSchemaError() async {
    try {
      String indexPath = await AppPaths.getIndexPath();
      await resetIndex(indexPath);
      // force: אחרי reset המנוע סגור וחייב פתיחה; בלי force מגבלת חמש
      // השניות (פתיחה קודמת זה עתה) הייתה מדלגת ומשאירה מנוע סגור.
      await reopenIndex(force: true);
    } catch (e) {
      debugPrint('❌ Error handling schema error: $e');
    }
  }

  /// פותח את המנוע מחדש וקורא את מצב האינדקס מהדיסק. מחזיר האם הפתיחה
  /// אכן בוצעה (או הושלמה ע"י reopen שכבר רץ) — false רק בדילוג throttle.
  ///
  /// [force] עוקף את מגבלת חמש-השניות ומבטיח פתיחה שמתחילה אחרי הקריאה —
  /// למסלולי שחזור אחרי כשל כתיבה, שבהם reopen ישן עלול לקרוא מצב מעופש.
  Future<bool> reopenIndex({bool force = false}) =>
      _reopenGate.run(() => _runLifecycle(_doReopen), force: force);

  Future<void> _doReopen() async {
    debugPrint('🔄 Reopening search index...');

    // Dispose previous engine to release locks
    await _disposeCurrentEngine();

    // Reset engines (כולל קריאה מחדש של מצב האינדקס מהאינדקס עצמו)
    // await יחיד: כשל ב-_initAll מופץ לקורא, וגם מאפס את השדה כדי שהחיפוש
    // הבא ינסה לפתוח מחדש. קריאת הספרים מנוסה מחדש עם המנוע החדש.
    final value = await _startEngineInit();
    debugPrint('✅ Search index reopened successfully');

    // בדיקת שפיות של המנוע — try/catch יחיד. שגיאת סכימה מפעילה איפוס
    // ובנייה מחדש; הקריאה fire-and-forget כי היא חוזרת ל-reopenIndex,
    // וההמתנה לה מתוך פתיחה פעילה הייתה ננעלת על השער (re-entrant).
    try {
      await _searchGateway.search(
        RustSearchEngineOperations(value),
        const SearchEngineRequest(
          query: 'a',
          limit: 10,
          offset: 0,
          facets: ["/"],
          order: ResultsOrder.catalogue,
          searchMode: SearchMode.exact,
        ),
      );
      debugPrint('✅ Search engine test successful');
    } catch (e) {
      debugPrint('❌ Engine test error: $e');
      if (e.toString() ==
          "PanicException(Failed to create index: SchemaError(\"An index exists but the schema does not match.\"))") {
        unawaited(_handleSchemaError());
      }
    }
  }

  Future<void> resetIndex(String indexPath) =>
      _runLifecycle(() => _resetIndex(indexPath));

  Future<void> _resetIndex(String indexPath) async {
    debugPrint('🔄 Resetting index at: $indexPath');

    // Close engines first to release locks
    try {
      await _disposeCurrentEngine();
      debugPrint('🔒 Engines disposed before reset');
    } catch (e) {
      debugPrint('⚠️ Error disposing engines before reset: $e');
    }

    Directory indexDirectory = Directory(indexPath);
    if (await indexDirectory.exists()) {
      await _deleteIndexDirectory(indexDirectory);
    }

    await indexDirectory.create(recursive: true);

    debugPrint('✅ Index reset completed');
  }

  /// מפנה מטמונים דרך ה-worker רק במנוע שכבר השלים אתחול ולא הוחלף.
  Future<void> releaseMemoryIfInitialized() async {
    if (!isEngineReady) return;
    final current = _engineInit.current;
    if (current == null) return;
    final index = await current;
    if (!identical(current, _engineInit.current) || index.isDisposed) return;
    await index.releaseMemory();
  }

  /// מבטל במנוע את קריאות החיפוש של [requestId]. מנוע שלא נפתח לא התחיל אותן.
  Future<void> cancelLexicalSearch(int requestId) async {
    final current = _engineInit.current;
    if (current == null) return;
    final engine = await current;
    await RustSearchEngineOperations(engine).cancelLexicalSearch(requestId);
  }

  Future<Map<String, int>> countByBook(
    String query,
    List<String> facets, {
    bool fuzzy = false,
    int distance = 0,
    String negativeQuery = '',
    int? negativeDistance,
    SearchScope scope = SearchScope.wordDistance,
    SearchScope? negativeScope,
    SearchMode searchMode = SearchMode.exact,
    Map<String, String>? customSpacing,
    Map<String, String>? negativeCustomSpacing,
    Map<int, List<String>>? alternativeWords,
    Map<int, List<String>>? negativeAlternativeWords,
    Map<String, Map<String, bool>>? searchOptions,
    Map<String, Map<String, bool>>? negativeSearchOptions,
    bool matchNikud = false,
    bool matchTaamim = false,
    WordMatchMode wordMatchMode = WordMatchMode.all,
    int? wordMatchCount,
    bool anyOrder = false,
    int? cancelRequestId,
  }) async {
    final request = SearchEngineRequest(
      query: query,
      facets: facets,
      searchMode: fuzzy ? SearchMode.fuzzy : searchMode,
      distance: distance,
      negativeQuery: negativeQuery,
      negativeDistance: negativeDistance ?? distance,
      scope: scope,
      negativeScope: negativeScope ?? scope,
      customSpacing: customSpacing ?? const {},
      negativeCustomSpacing: negativeCustomSpacing ?? const {},
      alternativeWords: alternativeWords ?? const {},
      negativeAlternativeWords: negativeAlternativeWords ?? const {},
      searchOptions: searchOptions ?? const {},
      negativeSearchOptions: negativeSearchOptions ?? const {},
      matchNikud: matchNikud,
      matchTaamim: matchTaamim,
      wordMatchMode: wordMatchMode,
      wordMatchCount: wordMatchCount,
      anyOrder: anyOrder,
      cancelRequestId: cancelRequestId,
    );
    final results = await _searchGateway.countByBook(
      RustSearchEngineOperations(await engineForSearch(request)),
      request,
    );

    return Map<String, int>.from(results);
  }

  /// Clears the index and resets the list of indexed books.
  ///
  /// מוחק פיזית את תיקיית האינדקס הפעילה וכל תיקיות אינדקס ישנות שנשארו
  /// בנתיבי ברירת מחדל אחרים, ואז פותח מנוע חדש. כך, אם המשתמש העביר
  /// את הספרייה לכונן אחר, האינדקס הבא ייבנה ליד הספרייה החדשה.
  Future<void> clear() => _runLifecycle(_clear);

  Future<void> _clear() async {
    isIndexing.value = false;
    indexedFilePaths.clear();
    PendingReindexStore.clearMemory();

    // שחרור משאבים לפני מחיקה פיזית של הקבצים (חשוב במיוחד ב-Windows
    // שבו קבצים פתוחים אינם ניתנים למחיקה).
    try {
      await _disposeCurrentEngine();
    } catch (e) {
      debugPrint('⚠️ Engine dispose during clear failed: $e');
    }

    // מחיקת תיקיית האינדקס הפעילה + כל ברירות המחדל הישנות. בלי זה,
    // אם נשארת תיקייה ב-APPDATA למשל, getIndexPath בהפעלה הבאה היה
    // ממשיך לבחור בה במקום בנתיב החדש ליד הספרייה.
    try {
      await _deleteAllKnownIndexDirectories();
      await _startEngineInit();
    } catch (error, stackTrace) {
      _engineClosed = true;
      indexResetFailed.value = true;
      if (!kDebugMode) {
        ErrorLogFile.appendInBackground(
          title: 'Search Index Reset Failure',
          error: error,
          stackTrace: stackTrace,
        );
      }
      rethrow;
    }
    indexResetFailed.value = false;
  }

  Future<void> _deleteAllKnownIndexDirectories() async {
    final paths = <String>{
      await AppPaths.getIndexPath(),
      ...await AppPaths.getStaleDefaultIndexPaths(),
    };

    for (final path in paths) {
      final dir = Directory(path);
      if (await dir.exists()) {
        // גם נתיב ישן עשוי להיבחר מחדש; כשל מחיקה אינו איפוס מוצלח.
        await _deleteIndexDirectory(dir);
        debugPrint('🧹 נמחקה תיקיית אינדקס: $path');
      }
      await deleteQuarantinedIndexSiblings(path);
    }
  }

  /// השהיות בין ניסיונות מחיקה. ב-Windows אנטי-וירוס או אינדוקס של המערכת
  /// מחזיקים קבצי אינדקס פתוחים עוד רגעים אחרי סגירת המנוע.
  @visibleForTesting
  List<Duration> deleteRetryDelays = const [
    Duration(milliseconds: 250),
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  /// מוחק את [dir] עם ניסיונות חוזרים; אם עדיין נעולה — מזיז אותה הצידה
  /// בשם הסגר שנמחק ברקע. זורק את כשל המחיקה רק כשגם ההזזה נכשלה.
  Future<void> _deleteIndexDirectory(Directory dir) async {
    Object? failure;
    StackTrace? failureTrace;
    for (var attempt = 0; attempt <= deleteRetryDelays.length; attempt++) {
      try {
        await dir.delete(recursive: true);
        return;
      } on FileSystemException catch (error, stackTrace) {
        if (!await dir.exists()) return;
        failure = error;
        failureTrace = stackTrace;
        debugPrint(
          '⚠️ מחיקת תיקיית אינדקס נכשלה (ניסיון ${attempt + 1}): $error',
        );
      }
      if (attempt < deleteRetryDelays.length) {
        await Future<void>.delayed(deleteRetryDelays[attempt]);
      }
    }
    try {
      await dir.rename(
        '${dir.path}_corrupted_${DateTime.now().millisecondsSinceEpoch}',
      );
    } catch (_) {
      Error.throwWithStackTrace(failure!, failureTrace!);
    }
  }

  /// האם שם תיקייה הוא אינדקס שהועבר להסגר או fallback ישן מסוג `_new_`.
  @visibleForTesting
  static bool isQuarantinedIndexSiblingName(
    String siblingName,
    String activeIndexDirName,
  ) =>
      siblingName.startsWith('${activeIndexDirName}_corrupted_') ||
      siblingName.startsWith('${activeIndexDirName}_new_');

  /// מוחק, best-effort, תיקיות שריד-הסגר ליד [indexPath]. לא זורק —
  /// נקרא גם באתחול רגיל (unawaited) וגם מ-[_deleteAllKnownIndexDirectories].
  @visibleForTesting
  static Future<void> deleteQuarantinedIndexSiblings(
    String indexPath, {
    String? activeIndexPath,
  }) async {
    final parent = Directory(indexPath).parent;
    if (!await parent.exists()) return;
    final activeDirName = p.basename(indexPath);
    final normalizedActivePath = activeIndexPath == null
        ? null
        : p.normalize(p.absolute(activeIndexPath));

    try {
      await for (final entry in parent.list(followLinks: false)) {
        if (entry is! Directory) continue;
        final name = p.basename(entry.path);
        if (!isQuarantinedIndexSiblingName(name, activeDirName)) continue;
        if (normalizedActivePath != null &&
            p.equals(
              p.normalize(p.absolute(entry.path)),
              normalizedActivePath,
            )) {
          continue;
        }
        try {
          await entry.delete(recursive: true);
          debugPrint('🧹 נמחקה תיקיית אינדקס נטושה: ${entry.path}');
        } catch (e) {
          debugPrint('⚠️ כשל במחיקת תיקיית אינדקס נטושה ${entry.path}: $e');
        }
      }
    } catch (e) {
      debugPrint('⚠️ כשל בסריקת תיקיות אינדקס נטושות: $e');
    }
  }

  /// משחרר את המנוע ומשאיר אותו סגור עד פתיחה מפורשת, גם במהלך החלפת קבצים.
  Future<void> dispose() => _runLifecycle(_disposeCurrentEngine);

  Future<void> _disposeCurrentEngine() async {
    _engineClosed = true;
    _indexedBooksRead = null;
    isInitialized.value = false;
    final current = _engineInit.current;
    if (current == null) return;
    try {
      await _closeEngine(await current);
    } catch (e) {
      debugPrint('⚠️ Error disposing search engine: $e');
    } finally {
      // הביטול עדיין משתמש במנוע הישן בזמן ש-close ממתין לחיפושים פעילים.
      if (identical(_engineInit.current, current)) _engineInit.current = null;
    }
  }

  Future<void> _closeEngine(SearchEngine index) async {
    final gates = _dictionaries[index];
    if (gates != null) {
      // An install or replacement must finish against its original handle
      // before this generation is disposed. Never start a lazy load for close.
      for (final pending in [
        gates.morphology.current,
        gates.lexicons.current,
      ]) {
        if (pending != null) await pending.catchError((Object _) {});
      }
    }
    try {
      // שחרור ה-writer מחכה לתהליכוני האינדוקס; ההמתנה רצה ב-worker.
      await index.closeIndexWriter();
    } catch (e) {
      debugPrint('⚠️ Error closing the index writer: $e');
    }
    try {
      index.dispose();
    } finally {
      await RustSearchEngineOperations.disposeCancellation(index);
    }
  }
}

/// שער לפתיחות-מחדש של המנוע: מונע פתיחות מקבילות (קונפליקט נעילות),
/// אוכף מרווח מינימלי בין פתיחות, ומבטיח ל-[run] עם force פתיחה שמתחילה
/// אחרי הקריאה — ולא reopen ישן שרץ במקביל וקרא מצב שקדם לכשל.
@visibleForTesting
class ReopenGate {
  Future<void>? _inFlight;
  DateTime? _lastRun;

  Future<bool> run(Future<void> Function() reopen, {bool force = false}) async {
    var inFlight = _inFlight;
    if (inFlight != null && !force) {
      debugPrint('⚠️ Index reopen already in progress, awaiting it...');
      await inFlight;
      return true;
    }

    // force: ממתינים ל-reopen הרץ (בלי לרשת את כשלו) ופותחים פתיחה חדשה.
    while (inFlight != null) {
      debugPrint('⚠️ Index reopen already in progress, awaiting it...');
      try {
        await inFlight;
      } catch (e) {
        debugPrint('⚠️ Awaited in-flight reopen failed: $e');
      }
      inFlight = _inFlight;
    }

    // Prevent too frequent reopens (less than 5 seconds apart)
    if (!force &&
        _lastRun != null &&
        DateTime.now().difference(_lastRun!).inSeconds < 5) {
      debugPrint('⚠️ Index reopen too soon after last reopen, skipping...');
      return false;
    }

    _lastRun = DateTime.now();
    final current = reopen();
    final wrapped = current.whenComplete(() => _inFlight = null);
    // כשל מטופל אצל הקורא (await current) ואצל ממתינים; בלי מאזין ריק,
    // העותק שב-_inFlight היה מדווח unhandled async error כשאין ממתין.
    unawaited(wrapped.catchError((_) {}));
    _inFlight = wrapped;
    await current;
    return true;
  }
}

/// מחזיק את ה-Future של אתחול יקר, ומשחרר אותו כשהוא נכשל.
///
/// בלי השחרור, פתיחת מנוע שנכשלה פעם אחת הייתה נענית מהשדה עם אותה שגיאה
/// עד סגירת התוכנה — גם אחרי שהסיבה הזמנית חלפה.
@visibleForTesting
class RetryableInit<T> {
  Future<T>? current;

  /// פותח ניסיון חדש, גם אם קיים ניסיון שמור.
  Future<T> start(Future<T> Function() create) {
    final attempt = create();
    current = attempt;
    // then עם onError גם מסמן את הכשל כמטופל — בלעדיו ניסיון שאיש אינו
    // ממתין לו היה מדווח כשגיאה אסינכרונית לא-מטופלת.
    unawaited(
      attempt.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(current, attempt)) current = null;
        },
      ),
    );
    return attempt;
  }

  /// מחזיר את הניסיון השמור, או פותח חדש אם אין (או שהקודם נכשל).
  Future<T> ensure(Future<T> Function() create) => current ?? start(create);
}
