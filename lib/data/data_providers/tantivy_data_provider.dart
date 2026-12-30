import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/indexing/repository/index_write_engine.dart';
import 'package:otzaria/indexing/utils/pending_reindex_store.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

/// The app's full-text index state over the seforim engine
/// ([SeforimBackend]: seforim.db + the engine's library index, and the user
/// index of the app's own documents).
///
/// Which books are indexed is read from the index itself (the user index's
/// documents and the library catalogue), never from app storage.
class TantivyDataProvider {
  static const SearchEngineGateway _searchGateway = SearchEngineGateway();

  final ReopenGate _reopenGate = ReopenGate();

  static TantivyDataProvider? _instance;
  static TantivyDataProvider get instance =>
      _instance ??= TantivyDataProvider._internal();
  static set instance(TantivyDataProvider value) => _instance = value;

  /// The provider only when it already exists; memory upkeep opens nothing.
  static TantivyDataProvider? get instanceIfCreated => _instance;

  /// Indicates whether the indexing process is currently running
  ValueNotifier<bool> isIndexing = ValueNotifier(false);

  /// Books missing from the index whose indexing waits for the startup
  /// library update to finish.
  final ValueNotifier<bool> isIndexingDeferred = ValueNotifier(false);

  /// The seforim index opens on its own folder; there is no temporary
  /// fallback index (kept for the indexing run's guard).
  bool isTempFallback = false;

  /// The folder of the index the indexing run writes (the seforim user
  /// index), where the run keeps its pending / crash-canary state.
  String? activeIndexPath;

  /// Set once [indexedFilePaths] was read from the index; until then an empty
  /// set says nothing about the index.
  final ValueNotifier<bool> isInitialized = ValueNotifier(false);

  /// Whether clearing the index failed: files of it are left, and it has to
  /// be cleared again before it is used.
  final ValueNotifier<bool> indexResetFailed = ValueNotifier(false);

  /// Whether the indexed books were read from the index; a read that failed is
  /// tried again.
  Future<bool> indexedBooksReady() async {
    if (!isInitialized.value) await (_initializing ?? _init());
    return isInitialized.value;
  }

  /// A memory-only snapshot for reports, without paths; opens nothing.
  Map<String, Object?> collectDiagnostics({bool includeActiveElapsed = true}) =>
      {
        'initialized': isInitialized.value,
        if (_indexedBooksRead case final read?)
          'indexedBooksRead': read ? 'loaded' : 'failed',
        'indexedBooks': indexedFilePaths.length,
        'indexing': isIndexing.value,
        'deferred': isIndexingDeferred.value,
        'economy': isEconomyIndexing,
        if (indexResetFailed.value) 'resetFailed': true,
        ...SeforimBackend.instance.collectDiagnostics(
          includeActiveElapsed: includeActiveElapsed,
        ),
      };

  /// The indexed books' keys (the file path the results carry).
  final Set<String> indexedFilePaths = {};

  /// Signals the first searchable books of a running library build.
  final indexedBooksAvailabilityChanges = ValueNotifier<int>(0);

  void addBuiltLibraryKeys(Iterable<String> keys) {
    final wasEmpty = indexedFilePaths.isEmpty;
    indexedFilePaths.addAll(keys);
    if (wasEmpty && indexedFilePaths.isNotEmpty) {
      indexedBooksAvailabilityChanges.value++;
    }
  }

  /// Bumped whenever [indexedFilePaths] is reloaded from the index, and when the
  /// index is closed.
  int indexedFilePathsGeneration = 0;

  final Future<List<String>> Function() _loadIndexed;

  TantivyDataProvider._internal() : _loadIndexed = _indexedOfBackend {
    unawaited(
      _init().then(
        (_) {},
        onError: (Object e) => debugPrint('index open failed: $e'),
      ),
    );
  }

  /// A provider over [loadIndexed] instead of the seforim backend; [open]
  /// false leaves it unopened (not initialized) until [reopenIndex].
  @visibleForTesting
  TantivyDataProvider.forTesting({
    Future<List<String>> Function()? loadIndexed,
    bool open = true,
  }) : _loadIndexed = loadIndexed ?? (() async => const <String>[]) {
    if (open) unawaited(_init().then((_) {}, onError: (Object _) {}));
  }

  static Future<List<String>> _indexedOfBackend() async {
    final backend = SeforimBackend.instance;
    await backend.operations();
    return (await backend.indexWriter()).getIndexedFilePaths();
  }

  /// The last [_init], while it runs.
  Future<void>? _initializing;

  /// Whether the last read of the indexed books worked (null before one ended).
  bool? _indexedBooksRead;

  /// Opens the index and reads which books it holds.
  Future<void> _init() {
    final done = _initializing = _readIndex();
    return done.whenComplete(() {
      if (identical(_initializing, done)) _initializing = null;
    });
  }

  Future<void> _readIndex() async {
    isInitialized.value = false;
    try {
      activeIndexPath = await SeforimBackend.userIndexDir();
    } catch (_) {
      activeIndexPath = null;
    }
    final read = await _loadIndexedFilePaths();
    _indexedBooksRead = read;
    isInitialized.value = read;
  }

  /// Reads the indexed books from the index; false when the read failed (an
  /// empty set after a failure is not an empty index).
  Future<bool> _loadIndexedFilePaths() async {
    indexedFilePathsGeneration++;
    indexedFilePaths.clear();
    try {
      indexedFilePaths.addAll(await _loadIndexed());
      return true;
    } catch (e, stack) {
      debugPrint('reading the indexed books failed: $e');
      // a StateError: there is no library, or it is being replaced
      if (!kDebugMode && e is! StateError) {
        ErrorLogFile.appendInBackground(
          title: 'Search Index Open Failure',
          error: e,
          stackTrace: stack,
          details: {'Phase': 'open index', 'Index path': activeIndexPath},
        );
      }
      return false;
    }
  }

  /// The index the indexing run writes (the seforim user index).
  Future<IndexWriteEngine> indexWriter() async =>
      await SeforimBackend.instance.indexWriter();

  bool get isEconomyIndexing => SeforimBackend.instance.economyIndexing;

  /// The user's choice: the index writers work at background priority
  /// (SeforimBackend.economyIndexing).
  Future<void> setEconomyIndexing(bool enabled) async =>
      SeforimBackend.instance.economyIndexing = enabled;

  /// Runs [replace] while the engine does not hold the morphology dictionary;
  /// the searches after it use the new one.
  Future<void> replaceMagicDictionaryDetached(
    Future<void> Function() replace,
  ) => SeforimBackend.instance.replaceMagicDictionary(replace);

  /// An index of another version is replaced by the indexing run itself; only
  /// one that could not be deleted has to be cleared again.
  bool get requiresManualReindex => indexResetFailed.value;

  /// True (once) when the engine recreated the user index from an older
  /// layout: the user's own documents must be indexed again even with
  /// automatic index updates off.
  bool takeUserIndexRebuilt() => SeforimBackend.instance.takeUserIndexRebuilt();

  /// Opens the library of the settings and reads the index state again. False
  /// only when throttled; [force] bypasses the five-second limit, and closes
  /// also a library that is open where it should be. After [dispose] only
  /// [force] opens it.
  Future<bool> reopenIndex({bool force = false}) {
    if (force) {
      // before the gate: a reopen that runs in it may wait for this
      _endHold?.call();
      _endHold = null;
    }
    return _reopenGate.run(() async {
      final backend = SeforimBackend.instance;
      await (force ? backend.close() : backend.closeIfMoved());
      await _init();
    }, force: force);
  }

  /// Deletes the indexes and the folder [indexPath] they are in.
  Future<void> resetIndex(String indexPath) async {
    await SeforimBackend.instance.clearIndexes();
    final dir = Directory(indexPath);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Releases the engine's caches when the library is open.
  Future<void> releaseMemoryIfInitialized() async {
    if (!isInitialized.value) return;
    await SeforimBackend.instance.releaseMemoryIfOpen();
  }

  /// Cancels the engine calls of [requestId].
  Future<void> cancelLexicalSearch(int requestId) =>
      SearchRepository.cancelEngineSearch(requestId);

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
      await SearchRepository.engineOperations(),
      request,
    );
    return Map<String, int>.from(results);
  }

  /// Deletes the indexes of the library and of the user's documents; the next
  /// indexing run builds them again.
  Future<void> clear() async {
    isIndexing.value = false;
    indexedFilePaths.clear();
    PendingReindexStore.clearMemory();
    try {
      await SeforimBackend.instance.clearIndexes();
    } catch (error, stackTrace) {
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
    await _init();
  }

  /// Ends the hold of [dispose]; null when the index is not held closed.
  void Function()? _endHold;

  /// Releases the engine and keeps it closed, for searches too, until
  /// [reopenIndex] with force.
  Future<void> dispose() async {
    isInitialized.value = false;
    // an offer to update that was made before the close is no longer current
    indexedFilePathsGeneration++;
    _endHold ??= await SeforimBackend.instance.holdIndexClosed();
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
