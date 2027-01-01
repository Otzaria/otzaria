import 'package:otzaria/indexing/models/pdf_indexing_progress.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/utils/book_fingerprints.dart';
import 'package:otzaria/indexing/services/indexing_resource_sampler.dart';
import 'package:otzaria/indexing/utils/indexing_yield.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_index_writer.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/models/pdf_index_setting.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' hide Category;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';
import 'package:otzaria/core/info/personal_folders_info.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/indexing/utils/indexing_crash_canary.dart';
import 'package:otzaria/indexing/utils/pdf_extraction_prefetcher.dart';
import 'package:otzaria/indexing/utils/pdf_indexing_document.dart';
import 'package:otzaria/indexing/utils/pending_reindex_store.dart';
import 'package:otzaria/indexing/repository/index_change_detector.dart';
import 'package:otzaria/indexing/models/index_check_scope.dart';
import 'package:otzaria/indexing/utils/book_source_hashes.dart';
import 'package:otzaria/indexing/models/index_commit_policy.dart';
import 'package:otzaria/indexing/models/indexing_run_result.dart';
import 'package:otzaria/indexing/models/indexing_run_diagnostics.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:otzaria/pdf_book/utils/pdf_viewer_activity.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/indexing/repository/index_write_engine.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/search/utils/search_catalogue_order_helper.dart';
import 'package:otzaria/search/utils/foundational_book_classifier.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/file/document_converter.dart';
import 'package:otzaria/utils/file/document_conversion_exceptions.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria_search/seforim_db.dart'
    show IndexBuildCancelled, IndexBuildProgress, IndexBuildStage;
import 'package:pdfrx/pdfrx.dart';

export 'package:otzaria/indexing/utils/pdf_extraction_prefetcher.dart'
    show PdfExtraction;

typedef PackedPdfPages = ({
  Uint8List bytes,
  Uint32List ends,
  Uint32List pageIndexes,
});

class _PdfExtractionFailure implements Exception {
  const _PdfExtractionFailure(this.cause);

  final Object cause;

  @override
  String toString() => cause.toString();
}

class IndexingRepository {
  final TantivyDataProvider _tantivyDataProvider;

  /// רשימת ההסתרות. ניתנת להחלפה בבדיקות.
  final HiddenLibraryStore hiddenStore;

  /// מצב העדכון; "בלי ספרים אישיים" מוציא אותם גם מאינדוקס ידני.
  final IndexUpdateMode Function() indexUpdateMode;

  /// הגדרת המשתמש; כבויה — ספרי PDF אינם מאונדקסים ומוסרים מהאינדקס.
  final bool Function() indexPdfBooks;

  IndexingRepository(
    this._tantivyDataProvider, {
    this.hiddenStore = const HiddenLibraryStore(),
    this.indexUpdateMode = IndexUpdateMode.readStored,
    this.indexPdfBooks = readIndexPdfBooksSetting,
    this.sampleResources = IndexingResourceSampler.sample,
  });

  final Future<IndexingResourcePolicy> Function() sampleResources;
  IndexingResourcePolicy? _resources;

  /// הספרים שייכנסו לאינדוקס מתוך [ordered].
  ///
  /// ספר מוסתר אינו מאונדקס כלל (issue #1448). הוצאה מהאינדקס, ולא סינון של
  /// התוצאות, היא מה ששומר על מונה התוצאות ועל ספירות חלונית הסינון.
  @visibleForTesting
  static List<Book> booksForIndexing(
    List<Book> ordered, {
    required bool includePdfBooks,
    required HiddenLibrarySelection hidden,
    Library? library,
    IndexUpdateMode mode = IndexUpdateMode.all,
  }) {
    final categoryHiddenBooks = library == null
        ? const <Book>{}
        : hidden.booksHiddenByCategory(library);
    final categoryMemo = Expando<bool>();
    return ordered
        .where(
          (book) =>
              isIndexableBook(book) &&
              (includePdfBooks || book is! PdfBook) &&
              mode.admits(book) &&
              !hidden.excludesFromIndex(
                book,
                categoryHiddenBooks: categoryHiddenBooks,
                categoryMemo: categoryMemo,
              ),
        )
        .toList();
  }

  bool _paused = false;
  Completer<void>? _resumeGate;
  IndexingCancellationToken? _libraryBatchToken;
  static final _cancellationGenerations = Expando<int>();
  int get _cancellationGeneration =>
      _cancellationGenerations[_tantivyDataProvider] ?? 0;

  /// ניתן להחלפה בבדיקות שאינן טוענות את המנוע הנייטיבי.
  @visibleForTesting
  static IndexingCancellationToken Function() newCancellationToken =
      IndexingCancellationToken.new;

  @visibleForTesting
  static Future<BigInt?> Function({
    required LibraryBookSource source,
    required int bookId,
    String? dbTitle,
    String? attachedSlug,
  })
  libraryFingerprint = libraryBookContentFingerprint;

  /// The app's own SQLite reads every database the engine indexes from
  /// (seforim.db, user_books.db, attached libraries): their books go by
  /// database rows. Tests of the per-book file path turn it off.
  @visibleForTesting
  static bool hostReadsDatabases = true;

  @visibleForTesting
  static IndexCommitPolicy Function() newCommitPolicy = IndexCommitPolicy.new;

  @visibleForTesting
  static Future<BookSourceHashes> Function(Iterable<Book> books)
  loadSourceHashes = BookSourceHashes.loadForBooks;

  @visibleForTesting
  static Future<BigInt> Function({required List<int> text}) contentFingerprint =
      computeContentFingerprintBytes;

  /// שלב הבדיקה שבתחילת [runIndexing].
  late IndexChangeDetector changeDetector = StampChangeDetector(this);

  bool get isPaused => _paused;
  bool get isEconomyIndexing => _tantivyDataProvider.isEconomyIndexing;

  /// מצב הלחצן: בחירה מפורשת מוצגת מיד, גם לפני שהמנוע מוחלף
  /// ([applyResourceMode]); "אוטומטי" מציג את מצב המנוע.
  bool get requestsEconomyIndexing => switch (_resourceMode) {
    IndexingResourceMode.economy => true,
    IndexingResourceMode.normal => false,
    IndexingResourceMode.automatic => isEconomyIndexing,
  };

  IndexingResourceMode get _resourceMode => IndexingResourceMode.readStored();

  /// משהה את לולאת האינדוקס לפני הספר הבא; הספר שבעיבוד מסתיים כרגיל, ושאר
  /// ספרי אצוות הספרייה שבעיבוד ינוסו שוב בהמשך.
  void pauseIndexing() {
    if (_paused) return;
    _paused = true;
    _resumeGate = Completer<void>();
    _libraryBatchToken?.cancel();
    SeforimBackend.instance.libraryBuildPaused = true;
  }

  void resumeIndexing() {
    _paused = false;
    _resumeGate?.complete();
    _resumeGate = null;
    SeforimBackend.instance.libraryBuildPaused = false;
  }

  /// בחירה מפורשת נשמרת; המדיניות האוטומטית נבחרת מחדש בתחילת ריצה.
  Future<void> setEconomyIndexing(bool enabled) async {
    await _tantivyDataProvider.setEconomyIndexing(enabled);
    if (Settings.isInitialized) {
      await Settings.setValue(
        SettingsRepository.keyIndexingResourceMode,
        (enabled ? IndexingResourceMode.economy : IndexingResourceMode.normal)
            .name,
      );
    }
  }

  @visibleForTesting
  Future<void> prepareIndexingResources([
    IndexingRunDiagnosticsCollector? diagnostics,
  ]) async {
    _resources = await sampleResources();
    await _applyResourcePolicy(diagnostics);
  }

  /// מחיל את הבחירה על עבודת האינדקס שכבר רצה, גם על עדכון ברקע.
  Future<void> applyResourceMode() async {
    _resources ??= await sampleResources();
    await _applyResourcePolicy();
  }

  Future<void> _applyResourcePolicy([
    IndexingRunDiagnosticsCollector? diagnostics,
  ]) async {
    final resources = _resources;
    if (resources == null) return;
    final mode = _resourceMode;
    final economy = resources.useEconomy(mode);
    if (_tantivyDataProvider.isEconomyIndexing != economy) {
      await _tantivyDataProvider.setEconomyIndexing(economy);
    }
    diagnostics?.recordResources(resources, mode);
  }

  Future<void> _waitWhilePaused() async {
    if (!_paused) return;
    final indexing = _tantivyDataProvider.isIndexing;
    void resumeOnCancellation() {
      if (!indexing.value) resumeIndexing();
    }

    indexing.addListener(resumeOnCancellation);
    try {
      while (_paused && indexing.value) {
        await (_resumeGate?.future ?? Future<void>.value());
      }
    } finally {
      indexing.removeListener(resumeOnCancellation);
    }
  }

  @visibleForTesting
  Future<void> waitWhilePausedForTesting() => _waitWhilePaused();

  @visibleForTesting
  static IndexingFailure classifyFailureForTesting(
    Book book,
    Object error, [
    StackTrace? stackTrace,
  ]) => _classifyFailure(book, error, stackTrace);

  @visibleForTesting
  static IndexingFailure classifyPdfExtractionFailureForTesting(
    PdfBook book,
    Object error,
  ) => _classifyFailure(book, _PdfExtractionFailure(error), null);

  static IndexingFailure _classifyFailure(
    Book book,
    Object error,
    StackTrace? stackTrace,
  ) {
    final sourceError = error is _PdfExtractionFailure ? error.cause : error;
    final message = sourceError.toString();
    final normalized = message.toLowerCase();
    final kind = switch (sourceError) {
      IndexingCrashedBefore _ => IndexingFailureKind.crashedApp,
      _LibraryBatchCleanupFailure _ => IndexingFailureKind.engineWrite,
      final RangeError rangeError
          when rangeError.invalidValue == -1 && rangeError.end == 3 =>
        IndexingFailureKind.pdfUnsupported,
      PdfIndexingWorkerTimeout _ => IndexingFailureKind.timeout,
      PdfIndexingDocumentCloseFailure _ => IndexingFailureKind.unknown,
      // קובץ ש-pdfium לא פותח תוך דקה מסווג כמסמך שאינו קריא.
      final TimeoutException _ when error is _PdfExtractionFailure =>
        IndexingFailureKind.unreadableDocument,
      final TimeoutException _ => IndexingFailureKind.timeout,
      EncryptedDocumentException _ => IndexingFailureKind.passwordProtected,
      CorruptedDocumentException _ || UnsupportedDocumentFormatException _ =>
        IndexingFailureKind.unreadableDocument,
      _
          when normalized.contains('no password supplied') ||
              normalized.contains('password required') ||
              normalized.contains('incorrect password') ||
              normalized.contains('passwordprovider') =>
        IndexingFailureKind.passwordProtected,
      _
          when normalized.contains('access is denied') ||
              normalized.contains('permission denied') ||
              normalized.contains('operation not permitted') ||
              normalized.contains('os error 5') =>
        IndexingFailureKind.permissionDenied,
      _
          when error is! _PdfExtractionFailure &&
              (normalized.contains('timeout') ||
                  normalized.contains('timed out')) =>
        IndexingFailureKind.timeout,
      _ when error is _PdfExtractionFailure =>
        IndexingFailureKind.pdfUnsupported,
      _ => IndexingFailureKind.unknown,
    };

    return IndexingFailure(
      bookTitle: book.title,
      bookPath: BookIdentity.indexedFilePath(book),
      kind: kind,
      error: message,
      stackTrace: stackTrace?.toString(),
    );
  }

  /// בודקת אם בכלל יש טעם להריץ את בדיקת requiresManualReindex.
  /// ספרייה ריקה (כולל המקרה של "אין ספרייה") אין טעם לאפס לה אינדקס,
  /// כי אין מה לאנדקס מחדש.
  @visibleForTesting
  static bool shouldSkipManualReindexCheck(Library library) {
    return !library.hasBooks;
  }

  /// האם ריצה שבוטלה צריכה לבצע commit למה שכבר נכתב.
  ///
  /// רק כשל כתיבה מצדיק זניחה: שם החוצץ הושלך במכוון.
  @visibleForTesting
  static bool shouldCommitCancelledRun({
    required int pendingBooks,
    required bool writeBufferDiscarded,
  }) => pendingBooks > 0 && !writeBufferDiscarded;

  /// סדר העיבוד באינדוקס מלא: ספרי PDF נדחפים לסוף — חילוצם איטי בסדר
  /// גודל מספרי טקסט, וכך שאר הספרייה זמינה לחיפוש מוקדם ככל האפשר.
  @visibleForTesting
  static List<Book> orderBooksForIndexing(List<Book> books) => [
    ...books.where((b) => b is! PdfBook),
    ...books.whereType<PdfBook>(),
  ];

  @visibleForTesting
  static int chronologicalOrderForBook(Book book) {
    final foundationalTier = foundationalTierForBook(book);
    if (foundationalTier != null) return foundationalTier - 1;

    final eraOrder = GenerationCache.instance.getOrderForBook(
      book.id,
      book.source,
    );
    // כל מקור בטווח משלו: רשמי, אחריו אישי, ואחריו מסד מצורף.
    final base = 64 + 32 * book.source.rank;
    return base + eraOrder.clamp(0, 31);
  }

  /// אותו סיווג משמש לאינדוקס ולסינון הערות לפי ממד ספרי היסוד.
  static int? foundationalTierForBook(Book book) {
    final categoryPath = book.categoryPath?.isNotEmpty == true
        ? book.categoryPath
        : _categoryPathForBook(book);
    return FoundationalBookClassifier.classify(categoryPath, book.title);
  }

  static String? _categoryPathForBook(Book book) {
    if (book.source.isOfficial && book.id != null) {
      final cached = ReferenceBooksCache.instance.getCategoryPathForBookSync(
        book.id!,
      );
      if (cached != null && cached.isNotEmpty) return cached;
    }

    final parts = <String>[];
    Category? current = book.category;
    while (current != null && current is! Library) {
      parts.insert(0, current.title);
      current = current.parent;
    }
    return parts.isEmpty ? null : parts.join(', ');
  }

  /// האינדקס אינו נפתח (תיקייה לקריאה בלבד, כונן שנותק) — אין לאן לאנדקס.
  /// מחזיר true ומדווח למשתמש, מלבד בזמן עדכון הספרייה: אז הוא נפתח אחריו.
  /// נבדק אחרי [requiresManualReindex]: אינדקס שדורש בנייה מחדש אינו כשל פתיחה.
  Future<bool> _blockIndexingOnOpenFailure() async {
    try {
      await _writer();
      if (!_tantivyDataProvider.isTempFallback) return false;
    } catch (e) {
      debugPrint('⚠️ האינדקס אינו נפתח — האינדוקס מושהה: $e');
    }
    if (SqliteDataProvider.instance.isClosedForExternalWrite) return true;
    final configuredPath = Settings.isInitialized
        ? Settings.getValue<String>(SettingsRepository.keyIndexPath)
        : null;
    UiSnack.showError(
      LibraryMessages.searchIndexOpenFailed(configuredPath),
    );
    return true;
  }

  static final Map<IndexingRepository, int> _activeRuns = {};
  static Completer<void>? _idle;
  static int _indexingSuspensions = 0;
  static Future<void>? _replacementTail;

  /// מנקז ריצות ומונע התחלת ריצות חדשות עד להשלמת החלפת קובצי האינדקס.
  /// הפעולות סדרתיות; אין לקרוא שוב ל-helper מתוך [action].
  static Future<T> withIndexingSuspended<T>(Future<T> Function() action) {
    _indexingSuspensions++;
    final result = (_replacementTail ?? Future<void>.value()).then((_) async {
      try {
        for (final repository in _activeRuns.keys.toList()) {
          repository.cancelIndexing();
        }
        await whenIdle();
        return await action();
      } finally {
        _indexingSuspensions--;
      }
    });
    final settled = result.then<void>((_) {}, onError: (Object _) {});
    _replacementTail = settled;
    unawaited(
      settled.whenComplete(() {
        if (identical(_replacementTail, settled)) _replacementTail = null;
      }),
    );
    return result;
  }

  /// מסתיים כשאין ריצת אינדוקס שכותבת למנוע. ביטול רק מסמן עצירה, וספר
  /// שבאמצע עוד נכתב ונחתם אחריו.
  static Future<void> whenIdle() => _activeRuns.isEmpty
      ? Future.value()
      : (_idle ??= Completer<void>()).future;

  /// ריצות שטרם הסתיימו, גם בהכנה או בניקוז שאחרי ביטול.
  static bool get hasActiveRuns => _activeRuns.isNotEmpty;

  void _runStarted() => _activeRuns.update(
    this,
    (count) => count + 1,
    ifAbsent: () => 1,
  );

  void _runEnded() {
    final count = _activeRuns[this]!;
    if (count == 1) {
      _activeRuns.remove(this);
    } else {
      _activeRuns[this] = count - 1;
    }
    if (_activeRuns.isNotEmpty) return;
    _idle?.complete();
    _idle = null;
  }

  /// The index the run writes: the seforim engine's user index (the
  /// provider reads which books it holds).
  Future<IndexWriteEngine> _writer() => _tantivyDataProvider.indexWriter();

  /// Where the run keeps its pending / crash-canary state: beside the index
  /// it writes.
  Future<String?> _indexStatePath() async =>
      _tantivyDataProvider.activeIndexPath;

  bool isBookIndexed(Book book) => _tantivyDataProvider.indexedFilePaths
      .contains(BookIdentity.indexedFilePath(book));

  /// האם האינדקס הקיים דורש איפוס ובנייה מחדש, לפי בדיקת התאימות
  /// של מנוע החיפוש (נקראת מהאינדקס עצמו).
  Future<bool> requiresManualReindex(Library library) async {
    if (shouldSkipManualReindexCheck(library)) {
      return false;
    }
    // the seforim engine rebuilds an index of another format itself: no need
    // to open the library here (it fails without seforim.db)
    return _tantivyDataProvider.requiresManualReindex;
  }

  /// האם גרסה קודמת השאירה אינדקס שאינו נקרא עוד, ושום בנייה לא התחילה מאז.
  Future<bool> lostLibraryIndex() => SeforimBackend.instance.lostLibraryIndex();

  /// The user's own documents (not library books) missing from the index,
  /// when the engine recreated the user index and they were not all fed again;
  /// empty otherwise. Consumes the rebuild mark: asked once, at startup.
  List<Book> unindexedUserDocumentsAfterRebuild(Library library) {
    if (!_tantivyDataProvider.takeUserIndexRebuilt()) return const [];
    final missing = _unindexedUserDocuments(library);
    if (missing.isEmpty) unawaited(SeforimBackend.instance.endUserRefeed());
    return missing;
  }

  List<Book> _unindexedUserDocuments(Library library) => booksForIndexing(
    library.getIndexableBooks(),
    includePdfBooks: indexPdfBooks(),
    hidden: hiddenStore.load(),
    library: library,
    mode: indexUpdateMode(),
  ).where((book) => !_isLibraryBook(book) && !isBookIndexed(book)).toList();

  /// ההזנה מחדש של אינדקס המסמכים האישיים נגמרת כשלא חסר בו מסמך, מלבד אלה
  /// שנכשלו ב-[run].
  Future<void> _endUserRefeedAfter(
    IndexingRunResult run,
    Library library,
  ) async {
    final backend = SeforimBackend.instance;
    if (!run.completed || !backend.userRefeedPending) return;
    final failed = {for (final failure in run.failures) failure.bookPath};
    final missing = _unindexedUserDocuments(library).any(
      (book) => !failed.contains(BookIdentity.indexedFilePath(book)),
    );
    if (!missing) await backend.endUserRefeed();
  }

  /// האם קיימים ספרים בני-אינדוקס שאינם באינדקס. השוואה בזיכרון מול
  /// הרשימה שנקראה מהאינדקס עצמו - זולה מספיק לרוץ בכל עלייה.
  /// ספר שממתין להחלפה ([PendingReindexStore]) נחשב כחסר: תוכנו באינדקס ישן.
  /// כשהרשימה לא נקראה אין מה להסיק: השינויים הממתינים נשמרו ויטופלו אחריה.
  Future<bool> hasUnindexedBooks(Library library) async {
    try {
      await _writer();
    } catch (_) {
      // ריצת האינדוקס היא שמודיעה למשתמש שהאינדקס אינו נפתח
      return true;
    }
    final backend = SeforimBackend.instance;
    if (backend.needsLibraryBuild || backend.needsLibraryUpdate) return true;
    if (!await _tantivyDataProvider.indexedBooksReady()) return false;
    final store = PendingReindexStore.forIndex(
      await _indexStatePath(),
    );
    final stored = await store?.read();
    if (stored?.checkLibrary ?? false) {
      return true;
    }
    final pending = {...?stored?.keys, ...?stored?.checkKeys};
    return booksForIndexing(
      library.getIndexableBooks(),
      includePdfBooks: indexPdfBooks(),
      hidden: hiddenStore.load(),
      library: library,
      mode: indexUpdateMode(),
    ).any(
      (book) =>
          !isBookIndexed(book) ||
          pending.contains(BookIdentity.indexedFilePath(book)),
    );
  }

  int eligibleBookCount(
    Library library, {
    List<Book>? books,
    bool includePdfBooks = true,
  }) => booksForIndexing(
    books ?? library.getIndexableBooks(),
    includePdfBooks: includePdfBooks && indexPdfBooks(),
    hidden: hiddenStore.load(),
    library: library,
    mode: indexUpdateMode(),
  ).length;

  /// מאנדקס את כל ספרי הספרייה שחסרים באינדקס — [runIndexing] על כל הספרייה.
  Future<IndexingRunResult> indexAllBooks(
    Library library, {
    void Function()? onActualIndexingStarted,
    required void Function(int processed, int total) onProgress,
    void Function()? onFinalizing,
    bool includePdfBooks = true,
  }) => runIndexing(
    library,
    includePdfBooks: includePdfBooks,
    onActualIndexingStarted: onActualIndexingStarted,
    onProgress: onProgress,
    onFinalizing: onFinalizing,
  );

  /// המקום הפנוי בכונן שהמנוע כותב אליו בפועל; -1 כשלא ידוע.
  Future<int> indexDriveFreeBytes() async {
    final path = _writableIndexPath;
    if (path == null) return -1;
    final freeBytes = await _readIndexDriveFreeBytes(path);
    return _writableIndexPath == path ? freeBytes : -1;
  }

  String? get _writableIndexPath =>
      _tantivyDataProvider.isInitialized.value &&
          !_tantivyDataProvider.isTempFallback
      ? _tantivyDataProvider.activeIndexPath
      : null;

  // בדיקות הנתיב ו-GetDiskFreeSpaceEx סינכרוניות ועלולות להמתין לכונן.
  static Future<int> _readIndexDriveFreeBytes(String path) =>
      Isolate.run(() async => (await getDiskSpaceInfo(path)).freeBytes);

  /// בדיקה ([check]) ← לולאה אחת לספרים חדשים ([books], null לכל הספרייה)
  /// ושהשתנו, שמסמכיהם הישנים נמחקים רגע לפני כתיבתם ← commit ואיחוד אחד.
  Future<IndexingRunResult> runIndexing(
    Library library, {
    List<Book>? books,
    List<Book> changedBooks = const [],
    IndexCheckScope check = IndexCheckScope.none,
    bool includePdfBooks = true,
    void Function(int processed, int total)? onScanProgress,
    void Function(int total)? onWorkListReady,
    void Function(PdfIndexingProgress? progress)? onPdfProgress,
    void Function()? onActualIndexingStarted,
    required void Function(int processed, int total) onProgress,
    void Function()? onFinalizing,
  }) async {
    if (_indexingSuspensions != 0) {
      return const IndexingRunResult.cancelled(
        processedBooks: 0,
        totalBooks: 0,
        indexedBooks: 0,
      );
    }
    final cancellationGeneration = _cancellationGeneration;
    final diagnostics = IndexingRunDiagnosticsCollector();
    // ספרי הבנייה המלאה של הספרייה נבנים במנוע, מחוץ ללולאת הספרים.
    var built = 0;
    _runStarted();
    try {
      final result = await NativeIncidentContext.track(
        IncidentActivity.indexing,
        () => _runIndexing(
          library,
          diagnostics: diagnostics,
          cancellationGeneration: cancellationGeneration,
          books: books,
          changedBooks: changedBooks,
          check: check,
          includePdfBooks: includePdfBooks,
          onScanProgress: onScanProgress,
          onWorkListReady: onWorkListReady,
          onPdfProgress: onPdfProgress,
          onActualIndexingStarted: onActualIndexingStarted,
          onProgress: onProgress,
          onFinalizing: onFinalizing,
          onLibraryBuilt: (books) => built = books,
        ),
      );
      await _endUserRefeedAfter(result, library);
      return result.cancelled
          ? IndexingRunResult.cancelled(
              processedBooks: result.processedBooks + built,
              totalBooks: result.totalBooks + built,
              indexedBooks: result.indexedBooks + built,
              failures: result.failures,
              diagnostics: diagnostics.snapshot(),
            )
          : IndexingRunResult.completed(
              processedBooks: result.processedBooks + built,
              totalBooks: result.totalBooks + built,
              indexedBooks: result.indexedBooks + built,
              failures: result.failures,
              diagnostics: diagnostics.snapshot(),
            );
    } finally {
      _runEnded();
    }
  }

  static bool _isLibraryBook(Book book) =>
      SeforimIndexWriteEngine.isLibraryKey(BookIdentity.indexedFilePath(book));

  /// מפנה מקום לאינדקס ספרי הספרייה; כשאינו נכנס בכונן מודיע ומחזיר false.
  Future<bool> _makeRoomForLibraryBuild() async {
    final freeBytes = await indexDriveFreeBytes();
    if (await SeforimBackend.instance.makeRoomForLibraryBuild(freeBytes)) {
      return true;
    }
    UiSnack.showError(
      LibraryMessages.indexDiskSpaceLow(
        freeBytes,
        canMove: DeviceChrome.hasWindowCaption,
      ),
    );
    return false;
  }

  /// בונה או מעדכן את אינדקס ספרי הספרייה, גם מה שנקטע. false כשהמשתמש עצר;
  /// ספרים שכבר נכתבו נשארים.
  Future<bool> _buildLibraryIndex(
    IndexingRunDiagnosticsCollector diagnostics, {
    required int cancellationGeneration,
    void Function(int total)? onWorkListReady,
    void Function()? onActualIndexingStarted,
    required void Function(int processed, int total) onProgress,
    void Function()? onFinalizing,
    void Function(int books)? onBuilt,
  }) async {
    final backend = SeforimBackend.instance;
    if (_indexingSuspensions != 0 ||
        cancellationGeneration != _cancellationGeneration) {
      return false;
    }
    final indexing = _tantivyDataProvider.isIndexing..value = true;
    final onFirstBook = _callOnce(onActualIndexingStarted);
    var total = 0;
    try {
      await prepareIndexingResources(diagnostics);
      await diagnostics.measure(
        IndexingStage.engine,
        () => _untilSearchable(
          backend,
          onProgress: (p) {
            if (!indexing.value) {
              backend.cancelLibraryBuild();
            } else if (p.stage == IndexBuildStage.merging) {
              onFinalizing?.call();
            } else if (p.total > 0) {
              if (total != p.total) {
                total = p.total;
                onWorkListReady?.call(total);
              }
              onFirstBook();
              onProgress(p.done, p.total);
            }
          },
          onBooksWritten: _readIndexedBooks,
        ),
      );
      if (indexing.value) onBuilt?.call(total);
      return indexing.value;
    } on IndexBuildCancelled {
      return false;
    } finally {
      indexing.value = false;
      await _readIndexedBooks();
    }
  }

  /// בונה עד שכל הספרים ניתנים לחיפוש; מיזוג הקבצים נמשך אחר כך ברקע.
  static Future<void> _untilSearchable(
    SeforimBackend backend, {
    required void Function(IndexBuildProgress progress) onProgress,
    required void Function() onBooksWritten,
  }) {
    final searchable = Completer<void>();
    final build = backend.buildLibraryIndex(
      onProgress: (p) {
        if (!searchable.isCompleted) onProgress(p);
      },
      onBooksWritten: onBooksWritten,
      onSearchable: () {
        if (!searchable.isCompleted) searchable.complete();
      },
    )..ignore();
    return Future.any([build, searchable.future]);
  }

  /// גם באמצע הבנייה ואחרי עצירה: מה שכבר נבנה זמין לחיפוש.
  Future<void> _readIndexedBooks() async {
    try {
      final generation = _tantivyDataProvider.indexedFilePathsGeneration;
      final keys = await (await _writer()).getIndexedFilePaths();
      if (generation == _tantivyDataProvider.indexedFilePathsGeneration) {
        _tantivyDataProvider.addBuiltLibraryKeys(keys);
      }
    } catch (e) {
      debugPrint('⚠️ רשימת הספרים שבאינדקס לא נקראה: $e');
    }
  }

  Future<IndexingRunResult> _runIndexing(
    Library library, {
    required IndexingRunDiagnosticsCollector diagnostics,
    required int cancellationGeneration,
    List<Book>? books,
    List<Book> changedBooks = const [],
    IndexCheckScope check = IndexCheckScope.none,
    bool includePdfBooks = true,
    void Function(int processed, int total)? onScanProgress,
    void Function(int total)? onWorkListReady,
    void Function(PdfIndexingProgress? progress)? onPdfProgress,
    void Function()? onActualIndexingStarted,
    required void Function(int processed, int total) onProgress,
    void Function()? onFinalizing,
    void Function(int books)? onLibraryBuilt,
  }) async {
    final mode = indexUpdateMode();
    final hidden = hiddenStore.load();
    final includePdfs = includePdfBooks && indexPdfBooks();
    List<Book> eligible(List<Book> source, {bool? pdf}) => booksForIndexing(
      source,
      includePdfBooks: pdf ?? includePdfs,
      hidden: hidden,
      library: library,
      mode: mode,
    );
    final wholeLibrary = books == null;
    final scope = eligible(
      orderBooksForIndexing(books ?? library.getIndexableBooks()),
    );
    final explicitChanged = eligible(changedBooks);
    if (!wholeLibrary &&
        scope.isEmpty &&
        explicitChanged.isEmpty &&
        check.isNone) {
      return const IndexingRunResult.completed(
        processedBooks: 0,
        totalBooks: 0,
        indexedBooks: 0,
      );
    }

    // ההמתנה למנוע נמדדת בנפרד: בלעדיה ריצה שחיכתה לפתיחתו נראית כמשך ארוך
    // בלי שלב ארוך.
    final requiresReindex = await diagnostics.measure(
      IndexingStage.engineWait,
      () => requiresManualReindex(library),
    );
    if (requiresReindex) {
      debugPrint(
        '⚠️ האינדקס דורש איפוס ובנייה מחדש באישור המשתמש - מדלג על אינדוקס אוטומטי',
      );
      return IndexingRunResult.cancelled(
        processedBooks: 0,
        totalBooks: scope.length,
        indexedBooks: 0,
      );
    }
    // מה שהריצה הייתה מחליפה ובודקת נשמר לריצה שאחרי פתיחת האינדקס.
    Future<IndexingRunResult> waitForIndex() async {
      await rememberChangedBooks(
        changedBooks,
        checkBooks: check.books,
        checkLibrary: check.wholeLibrary,
      );
      return const IndexingRunResult.cancelled(
        processedBooks: 0,
        totalBooks: 0,
        indexedBooks: 0,
      );
    }

    if (await diagnostics.measure(
      IndexingStage.engineWait,
      _blockIndexingOnOpenFailure,
    )) {
      return waitForIndex();
    }

    final coversLibrary =
        wholeLibrary || [...scope, ...explicitChanged].any(_isLibraryBook);
    final backend = SeforimBackend.instance;
    final build = backend.needsLibraryBuild;
    if (coversLibrary && (build || backend.needsLibraryUpdate)) {
      if (build && !await _makeRoomForLibraryBuild()) {
        // למסמכים האישיים אינדקס קטן משלהם; בלי ספרי הספרייה הריצה לא הושלמה.
        List<Book> personal(List<Book> books) =>
            books.where((book) => !_isLibraryBook(book)).toList();
        final run = await _runIndexing(
          library,
          diagnostics: diagnostics,
          cancellationGeneration: cancellationGeneration,
          books: personal(scope),
          changedBooks: personal(changedBooks),
          check: IndexCheckScope.books(
            personal(
              check.wholeLibrary ? library.getIndexableBooks() : check.books,
            ),
          ),
          includePdfBooks: includePdfBooks,
          onScanProgress: onScanProgress,
          onWorkListReady: onWorkListReady,
          onPdfProgress: onPdfProgress,
          onActualIndexingStarted: onActualIndexingStarted,
          onProgress: onProgress,
          onFinalizing: onFinalizing,
        );
        return IndexingRunResult.cancelled(
          processedBooks: run.processedBooks,
          totalBooks: run.totalBooks,
          indexedBooks: run.indexedBooks,
          failures: run.failures,
        );
      }
      bool built;
      try {
        built = await _buildLibraryIndex(
          diagnostics,
          cancellationGeneration: cancellationGeneration,
          onWorkListReady: onWorkListReady,
          onActualIndexingStarted: onActualIndexingStarted,
          onProgress: onProgress,
          onFinalizing: onFinalizing,
          onBuilt: onLibraryBuilt,
        );
      } on HeldForExternalWrite {
        if (cancellationGeneration == _cancellationGeneration) {
          return waitForIndex();
        }
        built = false;
      }
      if (!built) {
        return IndexingRunResult.cancelled(
          processedBooks: 0,
          totalBooks: scope.length,
          indexedBooks: 0,
        );
      }
    }

    await diagnostics.measure(
      IndexingStage.preparation,
      () => syncBookOrder(library),
    );
    final libraryBooks = wholeLibrary
        ? scope
        : eligible(library.getIndexableBooks());
    // מפתח רשימת ההחלפה שאינו עוד ספר בר-אינדוקס נזרק: ניקוי היתומים מטפל בו.
    final pendingStore = PendingReindexStore.forIndex(
      await _indexStatePath(),
    );
    final stored = await pendingStore?.read();
    final storedPending = stored?.keys ?? const <String>{};
    final storedChecks = stored?.checkKeys ?? const <String>{};
    // בדיקה או עדכון מטא־דאטה שלא נחתמו נבדקים שוב: בדיקה מלאה — בריצה על
    // כל הספרייה; של ספרים מסוימים — בכל ריצה.
    final deferredCheck = wholeLibrary && (stored?.checkLibrary ?? false);
    if (deferredCheck) {
      check = IndexCheckScope.library;
    } else if (!check.wholeLibrary && storedChecks.isNotEmpty) {
      check = IndexCheckScope.books([
        ...check.books,
        for (final book in libraryBooks)
          if (storedChecks.contains(BookIdentity.indexedFilePath(book))) book,
      ]);
    }
    final checkKeys = {
      for (final book in check.books) BookIdentity.indexedFilePath(book),
    };
    final changedByKey = <String, Book>{
      for (final book in explicitChanged)
        BookIdentity.indexedFilePath(book): book,
    };
    if (storedPending.isNotEmpty) {
      for (final book in libraryBooks) {
        final key = BookIdentity.indexedFilePath(book);
        if (storedPending.contains(key)) {
          changedByKey.putIfAbsent(key, () => book);
        }
      }
    }
    final pending = changedByKey.keys.toSet();
    checkKeys.removeAll(pending);
    final pendingChecks = {...checkKeys};
    if (!setEquals(pending, storedPending) ||
        (check.wholeLibrary && !deferredCheck) ||
        !setEquals(checkKeys, storedChecks)) {
      await pendingStore?.save(
        pending,
        checkLibrary: check.wholeLibrary ? true : null,
        checkKeys: check.wholeLibrary ? null : checkKeys,
      );
    }

    // השינויים כבר נשמרו; בלי רשימת הספרים כל ספר היה נראה חסר.
    final booksReady = await diagnostics.measure(
      IndexingStage.engineWait,
      _tantivyDataProvider.indexedBooksReady,
    );
    if (_indexingSuspensions != 0 ||
        cancellationGeneration != _cancellationGeneration) {
      return IndexingRunResult.cancelled(
        processedBooks: 0,
        totalBooks: scope.length,
        indexedBooks: 0,
      );
    }

    if (!booksReady) {
      throw StateError('Reading the indexed books from the index failed');
    }

    // מפתחות שהוצאו מהמעקב וטרם נמחקו חוזרים אליו בסוף: מסמכיהם עדיין באינדקס.
    final removedFromIndexed = <String>{};
    List<Book> buildWorkList() {
      final indexed = _tantivyDataProvider.indexedFilePaths;
      removedFromIndexed.addAll(changedByKey.keys.where(indexed.contains));
      indexed.removeAll(changedByKey.keys);
      final seen = <String>{};
      return orderBooksForIndexing([
        for (final book in [...scope, ...changedByKey.values])
          if (!isBookIndexed(book) &&
              seen.add(BookIdentity.indexedFilePath(book)))
            book,
      ]);
    }

    var allBooks = const <Book>[];
    if (check.isNone) {
      allBooks = buildWorkList();
      if (allBooks.isEmpty) {
        debugPrint('⚡ אין ספרים לאינדוקס — כל הספרים כבר מאונדקסים');
        return const IndexingRunResult.completed(
          processedBooks: 0,
          totalBooks: 0,
          indexedBooks: 0,
        );
      }
    }

    _tantivyDataProvider.isIndexing.value = true;
    bool cancelled = false;
    // כשל כתיבה מרוקן את חוצץ ה-writer; commit אחריו היה חותם מצב חלקי.
    bool writeBufferDiscarded = false;
    final onFirstActualIndexing = _callOnce(onActualIndexingStarted);

    // חילוץ ה-PDF איטי בסדר גודל מאינדוקס ספר טקסט, ולכן חילוצי ה-PDF הבאים
    // רצים מראש ברקע בזמן שהמנוע מאנדקס את הספרים שלפניהם.
    PdfExtractionPrefetcher? prefetcher;
    var processedBooks = 0;
    var actuallyIndexed = 0;
    final commitPolicy = newCommitPolicy();
    final libraryBatches = _LibraryBatches();
    var skipped = 0;
    var errors = 0;
    final failures = <IndexingFailure>[];
    // מפתחות שמסמכיהם הישנים טרם נמחקו מה-writer.
    final replaceKeys = {...pending};

    // ספר יוצא מהרשימה רק כשנכתב מחדש ונחתם; ספר שמסמכיו הישנים נמחקו ולא
    // נכתב (ביטול, כשל) נשאר בה, אחרת היה נעלם מהאינדקס עד ריצה מלאה.
    _writtenThisRun.clear();
    Future<void> savePendingAfterCommit() async {
      final remaining = pending
          .where((k) => !_writtenThisRun.contains(k))
          .toSet();
      if (remaining.length == pending.length) return;
      pending
        ..clear()
        ..addAll(remaining);
      pendingChecks.removeAll(_writtenThisRun);
      await pendingStore?.save(
        pending.difference(pendingChecks),
        checkKeys: pendingChecks,
      );
    }

    try {
      if (!check.isNone) {
        final candidates = [
          for (final book
              in check.wholeLibrary ? libraryBooks : eligible(check.books))
            if (!changedByKey.containsKey(BookIdentity.indexedFilePath(book)))
              book,
        ];
        final metadataChanged = <String>{};
        final detected = await diagnostics.measure(
          IndexingStage.scan,
          () => changeDetector.detectChanged(
            candidates,
            library: library,
            isCancelled: () => !_tantivyDataProvider.isIndexing.value,
            waitWhilePaused: _waitWhilePaused,
            onMetadataOnlyChanged: (book) =>
                metadataChanged.add(BookIdentity.indexedFilePath(book)),
            onProgress: onScanProgress,
          ),
        );
        if (detected == null || !_tantivyDataProvider.isIndexing.value) {
          return IndexingRunResult.cancelled(
            processedBooks: 0,
            totalBooks: candidates.length,
            indexedBooks: 0,
          );
        }
        final replacements = [
          ...detected,
          for (final book in candidates)
            if (storedChecks.contains(BookIdentity.indexedFilePath(book)) &&
                !isBookIndexed(book))
              book,
        ];
        for (final book in replacements) {
          changedByKey.putIfAbsent(
            BookIdentity.indexedFilePath(book),
            () => book,
          );
        }
        if (changedByKey.length != pending.length) {
          debugPrint(
            '🔁 בדיקה: ${changedByKey.length - pending.length} ספרים השתנו — מוחלפים',
          );
        }
        // שינוי מטא־דאטה נשאר בדיקה עד commit: חזרה לקטגוריה המקורית
        // עשויה לבטל אותו. שינוי תוכן ידוע נשאר החלפה מחייבת.
        pendingChecks
          ..clear()
          ..addAll(metadataChanged.where((key) => !pending.contains(key)));
        pending.addAll(changedByKey.keys);
        replaceKeys.addAll(pending);
        await pendingStore?.save(
          pending.difference(pendingChecks),
          checkLibrary: check.wholeLibrary ? false : null,
          checkKeys: pendingChecks,
        );
        allBooks = buildWorkList();
        if (allBooks.isEmpty) {
          debugPrint('🔎 בדיקה: האינדקס תואם את הספרייה — אין מה לעדכן');
          return const IndexingRunResult.completed(
            processedBooks: 0,
            totalBooks: 0,
            indexedBooks: 0,
          );
        }
      }
      final totalBooks = allBooks.length;
      final replacing = pending.isNotEmpty;
      await diagnostics.measure(
        IndexingStage.preparation,
        () => prepareIndexingResources(diagnostics),
      );
      if (!_tantivyDataProvider.isIndexing.value) {
        return IndexingRunResult.cancelled(
          processedBooks: 0,
          totalBooks: totalBooks,
          indexedBooks: 0,
        );
      }
      onWorkListReady?.call(totalBooks);

      final canaryWatch = Stopwatch()..start();
      IndexingCrashCanary.start(
        await _indexStatePath(),
        // ספר שקרס נשאר חסום כל עוד הוא בספרייה; ריצה חלקית אינה מנקה חסימות.
        pendingKeys: wholeLibrary
            ? () =>
                  (includePdfs
                          ? libraryBooks
                          : eligible(library.getIndexableBooks(), pdf: true))
                      .map(BookIdentity.indexedFilePath)
            : null,
      );
      final canary = IndexingCrashCanary.current;
      diagnostics.recoveryStarted = canary?.recovering ?? false;
      if (canary?.recovering ?? false) {
        // ספר שהוחלף נשאר באינדקס החתום בתוכנו הישן — אינו מעיד שלא קרס.
        canary!.forgetIndexed(
          (await (await _writer()).getIndexedFilePaths()).where(
            (key) => !pending.contains(key),
          ),
        );
      }
      diagnostics.addTime(IndexingStage.preparation, canaryWatch.elapsed);
      prefetcher = PdfExtractionPrefetcher(
        extract: (book) => diagnostics.measure(
          IndexingStage.pdfExtraction,
          () => extractPdfPagesGuarded(book, onProgress: onPdfProgress),
        ),
        canPrefetch: () => !(canary?.recovering ?? false),
      );
      final sourceHashes = await diagnostics.measure(
        IndexingStage.preparation,
        () => loadSourceHashes(allBooks),
      );
      await diagnostics.measure(
        IndexingStage.preparation,
        () => Future.wait([
          GenerationCache.instance.warmUp(),
          ReferenceBooksCache.instance.warmUp(),
          BookFacetMetadataCache.instance.warmUp(),
        ]),
      );

      final totalStopwatch = Stopwatch()..start();
      final commitStopwatch = Stopwatch();

      debugPrint(
        '📚 התחלת אינדוקס: $totalBooks ספרים (${pending.length} מוחלפים)',
      );

      // ספרי PDF שטופלו בניקוז המוקדם (הצלחה או כשל) — הלולאה לא מנסה
      // אותם שוב ולא סופרת אותם כמדולגים (כבר נספרו כאינדוקס/שגיאה).
      final earlyHandledBooks = <Book>{};
      bool shouldPrefetch(PdfBook candidate) => !isBookIndexed(candidate);

      bookLoop:
      for (var bookIndex = 0; bookIndex < allBooks.length; bookIndex++) {
        final book = allBooks[bookIndex];
        await _waitWhilePaused();
        await yieldToIndexingForeground();
        if (!_tantivyDataProvider.isIndexing.value) {
          debugPrint('⚠️ אינדוקס בוטל על ידי המשתמש');
          cancelled = true;
          break;
        }
        await _applyResourcePolicy(diagnostics);
        await _waitWhilePaused();
        if (!_tantivyDataProvider.isIndexing.value) {
          cancelled = true;
          break;
        }
        await prefetcher.fill(
          allBooks,
          bookIndex,
          shouldPrefetch: shouldPrefetch,
        );

        // ניקוז: חילוץ שהסתיים מאונדקס מיד וסלוטו מתמלא, כך שהצינור אינו
        // נעצר. הספר הנוכחי מוחרג — מסלול הצריכה הרגיל מטפל בו.
        var reportedForDrain = false;
        while (true) {
          final ready = prefetcher.takeReady(exclude: book);
          if (ready == null) break;
          final readyBook = ready.book;
          await prefetcher.fill(
            allBooks,
            bookIndex,
            shouldPrefetch: shouldPrefetch,
          );
          earlyHandledBooks.add(readyBook);
          // דיווח לפני הכתיבה, אחרת המונה נראה תקוע לאורך אינדוקס PDF גדול.
          // פעם אחת לסבב — המיקום המדווח הוא של הלולאה ואינו זז בין הניקוזים.
          if (!reportedForDrain) {
            reportedForDrain = true;
            onProgress(bookIndex + 1, totalBooks);
          }
          try {
            await _dropReplacedDocs(replaceKeys, [readyBook]);
            final pdfResult = await _indexPdfBook(
              readyBook,
              diagnostics: diagnostics,
              sourceHashes: sourceHashes,
              preExtracted: ready.extraction,
              onPdfProgress: onPdfProgress,
              onActualIndexingStarted: onFirstActualIndexing,
            );
            if (!_tantivyDataProvider.isIndexing.value) {
              writeBufferDiscarded = !await _discardCancelledBookWrites(
                readyBook,
              );
              cancelled = true;
              break bookLoop;
            }
            _recordPartialPdfFailure(
              readyBook,
              pdfResult.droppedPages,
              failures,
            );
            _markWritten(BookIdentity.indexedFilePath(readyBook));
            actuallyIndexed++;
            commitPolicy.recordBook(docs: pdfResult.docs);
          } catch (e, stackTrace) {
            debugPrint('❌ שגיאה באינדוקס מוקדם של ${readyBook.title}: $e');
            errors++;
            final failure = _classifyFailure(readyBook, e, stackTrace);
            failures.add(failure);
            final handled = await _markPermanentFailure(
              readyBook,
              failure,
              sourceHashes,
              failures,
              diagnostics: diagnostics,
              replaceKeys: replaceKeys,
            );
            if (handled) {
              commitPolicy.recordBook();
            } else if (!isBookIndexed(readyBook) &&
                !await _discardPartialBookWrites(readyBook)) {
              await _recoverEngineAfterWriteFailure();
              cancelled = true;
              writeBufferDiscarded = true;
              break bookLoop;
            }
          }
          IndexingCrashCanary.current?.end(
            BookIdentity.indexedFilePath(readyBook),
          );
        }

        var bookWasIndexed = false;
        try {
          // ספרי מסמך עוברים בזרימת TextBook; העטיפה שומרת id, categoryId,
          // נתיב ו-fileType, ולכן BookIdentity.keyOf שלה זהה למקור.
          final TextBook? textBookForIndex = _asTextBookForIndex(book);
          if (textBookForIndex != null) {
            if (libraryBatches.handled.remove(book)) {
              // נוסף באצוות ספרייה קודמת, ונספר שם.
              bookWasIndexed = true;
            } else if (!isBookIndexed(book)) {
              // דיווח הספר הנוכחי כבר בתחילת עיבודו — אחרת המונה נראה
              // תקוע על הספר הקודם לאורך כל עיבוד ספר גדול.
              onProgress(bookIndex + 1, totalBooks);
              final batch = await _indexLibraryBatch(
                allBooks,
                bookIndex,
                libraryBatches,
                diagnostics: diagnostics,
                replaceKeys: replaceKeys,
                sourceHashes: sourceHashes,
                onActualIndexingStarted: onFirstActualIndexing,
              );
              for (final docs in batch) {
                actuallyIndexed++;
                commitPolicy.recordBook(docs: docs);
              }
              if (libraryBatches.handled.remove(book)) {
                bookWasIndexed = true;
              } else {
                if (!_tantivyDataProvider.isIndexing.value) {
                  cancelled = true;
                  break;
                }
                await _dropReplacedDocs(replaceKeys, [book]);
                final docs = await _indexTextBook(
                  textBookForIndex,
                  diagnostics: diagnostics,
                  sourceHashes: sourceHashes,
                  onActualIndexingStarted: onFirstActualIndexing,
                );
                if (!_tantivyDataProvider.isIndexing.value) {
                  writeBufferDiscarded = !await _discardCancelledBookWrites(
                    book,
                  );
                  cancelled = true;
                  break;
                }
                _markWritten(BookIdentity.indexedFilePath(book));
                actuallyIndexed++;
                commitPolicy.recordBook(docs: docs);
                bookWasIndexed = true;
              }
            } else {
              // דילוג שקט — debugPrint לכל ספר מדולג הציף את תור ההדפסה
              // המוגבל של Flutter באלפי שורות בכל הפעלה שגרתית.
              skipped++;
            }
          } else if (book is PdfBook) {
            if (earlyHandledBooks.contains(book)) {
              // טופל בניקוז המוקדם — כבר נספר שם (אינדוקס או שגיאה).
            } else if (!isBookIndexed(book)) {
              onProgress(bookIndex + 1, totalBooks);
              final preExtracted = prefetcher.take(book);
              // PDFium מעבד קריאה אחת בכל פעם: החילוץ הבא מוזנק רק כשזה הסתיים,
              // ורץ במקביל לאינדוקס של הספר הזה.
              if (preExtracted != null) await preExtracted;
              await prefetcher.fill(
                allBooks,
                bookIndex + 1,
                shouldPrefetch: shouldPrefetch,
              );
              await _dropReplacedDocs(replaceKeys, [book]);
              final pdfResult = await _indexPdfBook(
                book,
                diagnostics: diagnostics,
                sourceHashes: sourceHashes,
                preExtracted: preExtracted,
                onPdfProgress: onPdfProgress,
                onActualIndexingStarted: onFirstActualIndexing,
              );
              if (!_tantivyDataProvider.isIndexing.value) {
                writeBufferDiscarded = !await _discardCancelledBookWrites(book);
                cancelled = true;
                break;
              }
              _recordPartialPdfFailure(book, pdfResult.droppedPages, failures);
              _markWritten(BookIdentity.indexedFilePath(book));
              actuallyIndexed++;
              commitPolicy.recordBook(docs: pdfResult.docs);
              bookWasIndexed = true;
            } else {
              skipped++;
            }
          }

          processedBooks++;
          if (commitPolicy.isDue) {
            commitStopwatch
              ..reset()
              ..start();
            await _commitIndex(diagnostics);
            debugPrint(
              '💾 commit אחרי ${commitPolicy.pendingBooks} ספרים '
              '(${commitPolicy.pendingDocs} מסמכים): '
              '${commitStopwatch.elapsedMilliseconds}ms',
            );
            // גם כאן, ולא רק ב-commit הסופי: ביטול או קריסה אחרי מאות
            // ספרים שנשמרו היו מותירים אינדקס מלא בלי חותם.
            commitPolicy.committed();
            await savePendingAfterCommit();
          }

          if (processedBooks % 50 == 0) {
            debugPrint(
              '📈 התקדמות: $processedBooks/$totalBooks (מאונדקסים: $actuallyIndexed, דולגו: $skipped, שגיאות: $errors, ${totalStopwatch.elapsed})',
            );
          }

          // אירוע התקדמות לכל ספר שאונדקס בפועל; בסריקת מדולגים — רק אחת
          // ל-25, כדי לא לייצר אירוע BLoC ורינדור UI לכל ספר מדולג.
          if (bookWasIndexed ||
              processedBooks % 25 == 0 ||
              processedBooks == totalBooks) {
            onProgress(processedBooks, totalBooks);
          }
        } catch (e, stackTrace) {
          debugPrint('❌ שגיאה באינדוקס של ${book.title}: $e');
          errors++;
          final failure = _classifyFailure(book, e, stackTrace);
          failures.add(failure);
          processedBooks++;
          onProgress(processedBooks, totalBooks);
          final handled = await _markPermanentFailure(
            book,
            failure,
            sourceHashes,
            failures,
            diagnostics: diagnostics,
            replaceKeys: replaceKeys,
          );
          if (handled) {
            commitPolicy.recordBook();
          } else if (e is _LibraryBatchCleanupFailure ||
              (!isBookIndexed(book) &&
                  !await _discardPartialBookWrites(book))) {
            // ניקוי כושל ⇒ commit היה חותם ספר חלקי; משליכים את כל החוצץ
            // ועוצרים בלי commit — מה שלא נחתם ינוסה שוב בריצה הבאה.
            await _recoverEngineAfterWriteFailure();
            cancelled = true;
            writeBufferDiscarded = true;
            break;
          }
        }

        IndexingCrashCanary.current?.end(BookIdentity.indexedFilePath(book));
        await Future<void>.delayed(Duration.zero);
      }

      if (!cancelled) {
        // מחיקה רק מסמנת את המסמכים הישנים; בלי איחוד הם נשארים בדיסק.
        final compact = wholeLibrary || replacing;
        if (compact) onFinalizing?.call();
        debugPrint('✅ אינדוקס הושלם!');
        debugPrint('   📊 סה"כ: $totalBooks ספרים');
        debugPrint('   ✅ מאונדקסים: $actuallyIndexed');
        debugPrint('   ⏭️ דולגו: $skipped');
        debugPrint('   ❌ שגיאות: $errors');

        commitStopwatch
          ..reset()
          ..start();
        final index = await _commitIndex(diagnostics);
        debugPrint('💾 commit סופי: ${commitStopwatch.elapsedMilliseconds}ms');
        await savePendingAfterCommit();
        if (compact) {
          final optimizeStopwatch = Stopwatch()..start();
          await diagnostics.measure(
            IndexingStage.optimize,
            () => optimizeIndexBestEffort(index.optimize),
          );
          debugPrint(
            '⚙️ optimize: ${optimizeStopwatch.elapsedMilliseconds}ms',
          );
        }
        debugPrint('⏱️ סה"כ אינדוקס: ${totalStopwatch.elapsed}');
      } else if (shouldCommitCancelledRun(
        pendingBooks: commitPolicy.pendingBooks,
        writeBufferDiscarded: writeBufferDiscarded,
      )) {
        // בלי commit בביטול, כל מה שאונדקס מאז ה-commit האחרון אבד.
        await _commitIndex(diagnostics);
        debugPrint('💾 commit אחרי ביטול: ${commitPolicy.pendingBooks} ספרים');
        await savePendingAfterCommit();
      }
      return cancelled
          ? IndexingRunResult.cancelled(
              processedBooks: processedBooks,
              totalBooks: totalBooks,
              indexedBooks: actuallyIndexed,
              failures: List.unmodifiable(failures),
            )
          : IndexingRunResult.completed(
              processedBooks: processedBooks,
              totalBooks: totalBooks,
              indexedBooks: actuallyIndexed,
              failures: List.unmodifiable(failures),
            );
    } finally {
      _tantivyDataProvider.indexedFilePaths.addAll(
        removedFromIndexed.where(replaceKeys.contains),
      );
      prefetcher?.dispose();
      await IndexingCrashCanary.current?.finish();
      _tantivyDataProvider.isIndexing.value = false;
    }
  }

  /// מוחק את מסמכיהם הישנים של ספרים שהוחלפו, רגע לפני כתיבתם — באותו
  /// commit, כך שהספר אינו נעלם מהחיפוש לאורך הריצה.
  Future<void> _dropReplacedDocs(
    Set<String> replaceKeys,
    Iterable<Book> books,
  ) async {
    if (replaceKeys.isEmpty) return;
    final keys = [
      for (final book in books)
        if (replaceKeys.contains(BookIdentity.indexedFilePath(book)))
          BookIdentity.indexedFilePath(book),
    ];
    if (keys.isEmpty) return;
    final engine = await _writer();
    await engine.deleteDocumentsByFilePaths(filePaths: keys);
    replaceKeys.removeAll(keys);
  }

  /// מחזיר את מספר המסמכים שנוספו (0 כשנכתב סמן ספר ריק).
  Future<int> _indexTextBook(
    TextBook book, {
    required IndexingRunDiagnosticsCollector diagnostics,
    required BookSourceHashes sourceHashes,
    void Function()? onActualIndexingStarted,
  }) async {
    // כל הכנת הספר רצה במנוע בקריאת FFI אחת. ספר מ-DB נמסר כבייטי UTF-8
    // גולמיים, בלי פענוח ל-String וקידוד חוזר על הגשר (~180ms/MB).
    await _beginBook(book);
    final loadStopwatch = Stopwatch()..start();
    final source = await diagnostics.measure(
      IndexingStage.sourceLoading,
      () => loadTextBookSource(book),
    );
    final bytes = source.bytes;
    final text = source.text;
    loadStopwatch.stop();

    final hasBytes = bytes != null && bytes.isNotEmpty;
    final hasText = text != null && text.isNotEmpty;
    var added = 0;

    if (hasBytes || hasText) {
      // הביטול נבדק לפני הקריאה; בתוך ספר בודד הכתיבה אטומית מבחינתנו.
      onActualIndexingStarted?.call();
      if (!_tantivyDataProvider.isIndexing.value) {
        return 0;
      }
      final engine = await _writer();
      final title = book.title;
      final topics = _bookTopics(book);
      final filePath = BookIdentity.indexedFilePath(book);
      final engineStopwatch = Stopwatch()..start();
      final extraFacets = _bookExtraFacets(book);
      final textStorage = textStorageFor(
        filePath: filePath,
        libraryDbBookId: source.libraryDbBookId,
        userBooksDbBookId: source.userBooksDbBookId,
        attachedDbBookId: source.attachedDbBookId,
        hostApiReady: hostReadsDatabases,
        userBooksConfigured: hostReadsDatabases,
      );
      final storedLines = textStorage == TextStorage.libraryDb
          ? source.dataUriLines
          : null;
      // קידוד String על גשר המנוע רץ על ה-UI isolate (337ms לספר של 18M תווים).
      final payload = hasBytes
          ? bytes
          : await diagnostics.measure(
              IndexingStage.sourceLoading,
              () => _utf8EncodeOffFrame(text!),
            );
      added = await diagnostics.measure(
        IndexingStage.engine,
        () => engine.addTextBookBytes(
          title: title,
          topics: topics,
          filePath: filePath,
          text: payload,
          sourceHash: _dbSourceHash(book, sourceHashes),
          extraFacets: extraFacets,
          textStorage: textStorage,
          storedLines: storedLines,
        ),
      );
      diagnostics.increment(IndexingCounter.documents, added);
      engineStopwatch.stop();
      final size = hasBytes
          ? '${bytes.length} בייטים'
          : '${text!.length} תווים';
      debugPrint(
        '📖 "${book.title}": $size → $added מסמכים | '
        'טעינה ${loadStopwatch.elapsedMilliseconds}ms, '
        'מנוע ${engineStopwatch.elapsedMilliseconds}ms',
      );
    } else {
      debugPrint('⚠️ ספר ריק: ${book.title} - מדלג');
    }

    if (added == 0) {
      // אין תוכן ⇒ אין טביעת אצבע; במסלול המלא המנוע חותם אותה בעצמו.
      await _writeEmptyBookMarker(
        book,
        diagnostics: diagnostics,
        sourceHashes: sourceHashes,
      );
    }
    return added;
  }

  /// המסד שהמנוע קורא ממנו בעצמו את שורות הספר (`addLibraryBooks`), או null
  /// למסלול הרגיל: אותם ספרים שנשמרים כ-[TextStorage.libraryDb] היום.
  @visibleForTesting
  static LibraryBookSource? engineBookSource(
    Book book, {
    required bool hostApiReady,
    required bool userBooksConfigured,
    bool Function(String slug) attachedConfigured = _noAttachedSource,
  }) {
    final id = book.id;
    if (!hostApiReady || book is! TextBook || id == null) return null;
    if (book.categoryId == null) return null;
    final key = BookIdentity.indexedFilePath(book);
    return switch (book.source) {
      OfficialBookSource() when key == BookIdentity.officialBookKey(id) =>
        LibraryBookSource.library_,
      // ספר מקובץ: השורות במסד נבנות בסריקה, והתצוגה קוראת את הקובץ.
      UserBookSource()
          when userBooksConfigured &&
              key == BookIdentity.userBookKey(id) &&
              (book.filePath?.trim().isEmpty ?? true) =>
        LibraryBookSource.userBooks,
      AttachedBookSource(:final slug)
          when attachedConfigured(slug) &&
              key == BookIdentity.attachedBookKey(slug, id) =>
        LibraryBookSource.attached,
      _ => null,
    };
  }

  LibraryBookSource? _engineBookSource(Book book) => engineBookSource(
    book,
    hostApiReady: hostReadsDatabases,
    userBooksConfigured: hostReadsDatabases,
  );

  static String? _attachedSlug(Book book) => switch (book.source) {
    AttachedBookSource(:final slug) => slug,
    _ => null,
  };

  LibraryBookInput _libraryBookInput(
    TextBook book,
    LibraryBookSource source,
    BookSourceHashes sourceHashes,
  ) => LibraryBookInput(
    source: source,
    attachedSlug: _attachedSlug(book),
    bookId: book.id!,
    // כמו קריאת האפליקציה: id שעבר לספר אחר בעדכון ספרייה אינו נקרא.
    dbTitle: book.title,
    title: book.title,
    topics: _bookTopics(book),
    filePath: BookIdentity.indexedFilePath(book),
    extraFacets: _bookExtraFacets(book),
    textStorage: TextStorage.libraryDb,
    sourceHash: _dbSourceHash(book, sourceHashes),
  );

  /// מאנדקס במנוע את רצף ספרי הספרייה מ-[start] ומחזיר את מסמכי כל ספר שנוסף.
  /// ספר שהמנוע לא הוסיף נשאר למסלול הרגיל; ספר שהאצווה בוטלה לפניו — לאצווה הבאה.
  Future<List<int>> _indexLibraryBatch(
    List<Book> books,
    int start,
    _LibraryBatches batches, {
    required IndexingRunDiagnosticsCollector diagnostics,
    required Set<String> replaceKeys,
    required BookSourceHashes sourceHashes,
    void Function()? onActualIndexingStarted,
  }) async {
    final added = <int>[];
    final first = books[start];
    while (!batches.disabled &&
        _engineBookSource(first) != null &&
        !batches.attempted.contains(first) &&
        !isBookIndexed(first)) {
      await _waitWhilePaused();
      await yieldToIndexingForeground();
      if (!_tantivyDataProvider.isIndexing.value) break;
      await _applyResourcePolicy(diagnostics);
      await _waitWhilePaused();
      if (!_tantivyDataProvider.isIndexing.value) break;
      final canary = IndexingCrashCanary.current;
      // אחרי קריסה מאנדקסים ספר-ספר, כדי שרק האשם ייספר.
      final limit = canary?.recovering ?? false ? 1 : batches.sizer.size;
      final picked = <(TextBook, LibraryBookSource)>[];
      final pickedKeys = <String>{};
      for (var i = start; i < books.length && picked.length < limit; i++) {
        final book = books[i];
        final key = BookIdentity.indexedFilePath(book);
        if (batches.handled.contains(book) ||
            isBookIndexed(book) ||
            pickedKeys.contains(key)) {
          continue;
        }
        final source = _engineBookSource(book);
        if (source == null ||
            batches.attempted.contains(book) ||
            canary?.begin(key) == false) {
          break;
        }
        pickedKeys.add(key);
        picked.add((book as TextBook, source));
      }
      await canary?.flush();
      if (picked.isEmpty) break;

      final engine = await _writer();
      await _waitWhilePaused();
      if (!_tantivyDataProvider.isIndexing.value) break;
      final token = newCancellationToken();
      void cancelOnStop() {
        if (_paused || !_tantivyDataProvider.isIndexing.value) token.cancel();
      }

      _tantivyDataProvider.isIndexing.addListener(cancelOnStop);
      _libraryBatchToken = token;
      cancelOnStop();
      final stopwatch = Stopwatch()..start();
      final List<LibraryBookResult> results;
      try {
        onActualIndexingStarted?.call();
        if (!_tantivyDataProvider.isIndexing.value) break;
        await engine.openIndexWriter();
        if (!_tantivyDataProvider.isIndexing.value) break;
        await _dropReplacedDocs(replaceKeys, [
          for (final (book, _) in picked) book,
        ]);
        results = await engine.addLibraryBooks(
          books: [
            for (final (book, source) in picked)
              _libraryBookInput(book, source, sourceHashes),
          ],
          cancel: token,
        );
      } catch (error) {
        // ספרי האצווה עלולים להיות ב-writer חלקית; המסלול הרגיל ינסה אותם
        // ספר-ספר, ומחיקה שנכשלה עוצרת את הריצה כמו כשל כתיבה של ספר.
        debugPrint('⚠️ אצוות ספרייה נכשלה, חוזרים לאינדוקס ספר-ספר: $error');
        batches.disabled = true;
        try {
          await engine.deleteDocumentsByFilePaths(
            filePaths: [
              for (final (book, _) in picked)
                BookIdentity.indexedFilePath(book),
            ],
          );
        } catch (error) {
          throw _LibraryBatchCleanupFailure(error);
        }
        break;
      } finally {
        diagnostics.addTime(IndexingStage.engine, stopwatch.elapsed);
        _libraryBatchToken = null;
        _tantivyDataProvider.isIndexing.removeListener(cancelOnStop);
      }
      stopwatch.stop();

      var docs = 0;
      var indexedBooks = 0;
      var cancelledBooks = 0;
      for (var i = 0; i < picked.length; i++) {
        final (book, _) = picked[i];
        final result = results[i];
        switch (result.status) {
          case LibraryBookStatus.indexed:
            final key = BookIdentity.indexedFilePath(book);
            _markWritten(key);
            batches.handled.add(book);
            canary?.end(key);
            added.add(result.docs);
            indexedBooks++;
            docs += result.docs;
            diagnostics.increment(IndexingCounter.documents, result.docs);
          case LibraryBookStatus.cancelled:
            cancelledBooks++;
          case LibraryBookStatus.missing ||
              LibraryBookStatus.unavailable ||
              LibraryBookStatus.failed:
            batches.attempted.add(book);
        }
      }
      if (cancelledBooks == 0) {
        batches.sizer.recordBatch(picked.length, stopwatch.elapsed);
      }
      debugPrint(
        '📚 אצוות ספרייה: ${picked.length} ספרים → $indexedBooks נוספו '
        '($docs מסמכים), $cancelledBooks בוטלו | '
        '${stopwatch.elapsedMilliseconds}ms',
      );
      if (!token.isCancelled) break;
    }
    return added;
  }

  Future<({int docs, int droppedPages})> _indexPdfBook(
    PdfBook book, {
    required IndexingRunDiagnosticsCollector diagnostics,
    required BookSourceHashes sourceHashes,
    void Function()? onActualIndexingStarted,
    Future<PdfExtraction>? preExtracted,
    void Function(PdfIndexingProgress? progress)? onPdfProgress,
  }) async {
    // חילוץ מוקדם וישיר שומרים שגיאות בתוצאה; חסימת קריסה חלה גם על OCR.
    final extracted =
        await (preExtracted ??
            diagnostics.measure(
              IndexingStage.pdfExtraction,
              () => extractPdfPagesGuarded(book, onProgress: onPdfProgress),
            ));
    if (preExtracted != null) {
      diagnostics.increment(IndexingCounter.prefetchedPdfBooks);
    }
    diagnostics.increment(IndexingCounter.pdfPages, extracted.pages.length);
    diagnostics.increment(
      IndexingCounter.droppedPdfPages,
      extracted.droppedPages,
    );
    final pages = extracted.pages;
    final outline = extracted.outline;
    final openError = extracted.error;
    final openStackTrace = extracted.stackTrace;
    if (openError is IndexingCrashedBefore) {
      Error.throwWithStackTrace(openError, openStackTrace!);
    }

    if (openError != null) {
      debugPrint('❌ שגיאה בפתיחת PDF לאינדוקס: ${book.title}: $openError');
    }
    debugPrint(
      '📄 "${book.title}": חולצו ${pages.length} עמודים '
      'ב-${extracted.extractMs}ms${preExtracted != null ? ' (prefetch)' : ''}',
    );
    if (!_tantivyDataProvider.isIndexing.value) {
      return (docs: 0, droppedPages: extracted.droppedPages);
    }

    // המנוע מכריע אם ל-PDF יש טקסט שמיש: addPdfBookBytes מנרמל, מסנן זבל
    // ומחזיר כמה מסמכים נוספו.
    var added = 0;
    if (pages.isNotEmpty) {
      added = await _addPdfBookToEngine(
        book,
        pages,
        diagnostics: diagnostics,
        sourceHashes: sourceHashes,
        onActualIndexingStarted: onActualIndexingStarted,
      );
    }

    if (added == 0 && _tantivyDataProvider.isIndexing.value) {
      // אין שכבת טקסט שמישה (PDF סרוק) או שהפתיחה נכשלה — sidecar OCR.
      final sidecarPages = await diagnostics.measure(
        IndexingStage.sourceLoading,
        () => _loadPdfSidecar(book, outline),
      );
      if (sidecarPages.isNotEmpty) {
        added = await _addPdfBookToEngine(
          book,
          sidecarPages,
          diagnostics: diagnostics,
          sourceHashes: sourceHashes,
          onActualIndexingStarted: onActualIndexingStarted,
        );
      }

      if (added == 0 && openError != null) {
        // כשל בטעינת ה-PDF עצמו (להבדיל מטקסט סרוק): בלי sidecar מפיצים את
        // השגיאה, אלא אם ה-sidecar הוסיף בפועל תוכן שמיש.
        Error.throwWithStackTrace(
          _PdfExtractionFailure(openError),
          openStackTrace!,
        );
      }
      if (added == 0 && extracted.droppedPages > 0) {
        // אפס תוכן לאינדוקס אחרי שעמודים חרגו מה-timeout (worker של pdfium
        // שנתקע, או עומס רגעי). sidecar נחשב רק אם המנוע קיבל את תוכנו.
        throw TimeoutException(
          'חילוץ הטקסט של "${book.title}" לא הניב תוכן; '
          '${extracted.droppedPages} עמודים חרגו מה-timeout',
        );
      }
    }

    if (added == 0) {
      await _writeEmptyBookMarker(
        book,
        diagnostics: diagnostics,
        sourceHashes: sourceHashes,
      );
    }
    return (docs: added == 0 ? 1 : added, droppedPages: extracted.droppedPages);
  }

  void _recordPartialPdfFailure(
    PdfBook book,
    int droppedPages,
    List<IndexingFailure> failures,
  ) {
    if (droppedPages == 0) return;
    failures.add(
      IndexingFailure(
        bookTitle: book.title,
        bookPath: book.path,
        kind: IndexingFailureKind.partialPdf,
        error: '$droppedPages עמודים נשמטו מהחילוץ עקב timeout',
      ),
    );
  }

  /// שולח את עמודי ה-PDF למנוע בקריאת FFI אחת (נרמול, סינון זבל ואינדוקס
  /// בתוך המנוע) ומחזיר את מספר המסמכים שנוספו.
  Future<int> _addPdfBookToEngine(
    PdfBook book,
    List<({String reference, String text, int pageIndex})> pages, {
    required IndexingRunDiagnosticsCollector diagnostics,
    required BookSourceHashes sourceHashes,
    void Function()? onActualIndexingStarted,
  }) async {
    onActualIndexingStarted?.call();
    // קידוד רשימת עמודים גדולה על ה-UI thread מקפיא אותו (#3443); חוצץ בתים
    // שנארז ב-isolate עובר כהעתקה אחת.
    final packed = await diagnostics.measure(
      IndexingStage.sourceLoading,
      () => _packPdfPagesOffFrame(pages),
    );
    if (!_tantivyDataProvider.isIndexing.value) {
      return 0;
    }
    final engine = await _writer();
    final engineStopwatch = Stopwatch()..start();
    final added = await diagnostics.measure(
      IndexingStage.engine,
      () => engine.addPdfBookBytes(
        title: book.title,
        topics: _bookTopics(book),
        filePath: BookIdentity.indexedFilePath(book),
        extraFacets: _bookExtraFacets(book),
        bytes: packed.bytes,
        ends: packed.ends,
        pageIndexes: packed.pageIndexes,
      ),
    );
    diagnostics.increment(IndexingCounter.documents, added);
    engineStopwatch.stop();
    debugPrint(
      '📄 "${book.title}": ${pages.length} עמודים → $added מסמכים | '
      'מנוע ${engineStopwatch.elapsedMilliseconds}ms',
    );
    return added;
  }

  static Future<PackedPdfPages> _packPdfPagesOffFrame(
    List<({String reference, String text, int pageIndex})> pages,
  ) => Isolate.run(() => packPdfPages(pages));

  /// אורז את העמודים לפורמט של `addPdfBookBytes`: לכל עמוד ההפניה ואחריה
  /// הטקסט ב-UTF-8, ו-[PackedPdfPages.ends] מחזיק את סוף כל אחד מהם.
  @visibleForTesting
  static PackedPdfPages packPdfPages(
    List<({String reference, String text, int pageIndex})> pages,
  ) {
    final builder = BytesBuilder(copy: false);
    final ends = Uint32List(pages.length * 2);
    final pageIndexes = Uint32List(pages.length);
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      builder.add(utf8.encode(page.reference));
      ends[2 * i] = builder.length;
      builder.add(utf8.encode(page.text));
      ends[2 * i + 1] = builder.length;
      pageIndexes[i] = page.pageIndex;
    }
    return (
      bytes: builder.takeBytes(),
      ends: ends,
      pageIndexes: pageIndexes,
    );
  }

  /// רושם באינדקס מסמך ריק יחיד עבור ספר שלא הניב תוכן לאינדוקס (למשל PDF
  /// סרוק ללא שכבת טקסט). מסמך ריק לעולם לא עולה בתוצאות חיפוש, אבל הוא
  /// גורם לאינדקס עצמו לזכור שהספר כבר עובד — כך הוא לא יעובד מחדש בכל
  /// הפעלה. בלי זה, מצב האינדוקס (שנקרא מהאינדקס) לעולם לא היה שלם.
  Future<void> _writeEmptyBookMarker(
    Book book, {
    IndexingRunDiagnosticsCollector? diagnostics,
    required BookSourceHashes sourceHashes,
  }) async {
    if (!_tantivyDataProvider.isIndexing.value) {
      return;
    }
    final index = await _writer();
    // add (ולא upsert): כל מסלולי הכתיבה מדלגים על ספר שכבר מאונדקס
    // (isBookIndexed), כך שהספר כאן תמיד חדש ואין מה למחוק.
    final stopwatch = Stopwatch()..start();
    try {
      await index.addDocumentsBatch(
        docs: [
          DocumentInput(
            ordinal: 0,
            title: book.title,
            reference: '',
            topics: _bookTopics(book),
            text: '',
            segment: BigInt.zero,
            isPdf: book is PdfBook,
            filePath: BookIdentity.indexedFilePath(book),
            extraFacets: _bookExtraFacets(book),
            sourceHash: _dbSourceHash(book, sourceHashes),
            // טביעת הטקסט הריק: כך ספר שנשאר ריק נמצא תואם בבדיקה הבאה.
            textHash: await contentFingerprint(text: const []),
          ),
        ],
      );
      diagnostics?.increment(IndexingCounter.documents);
    } finally {
      diagnostics?.addTime(IndexingStage.engine, stopwatch.elapsed);
    }
  }

  /// כשל קבוע מקבל סמן ריק באינדקס, אחרת הספר "חסר" לנצח ומפעיל ריצת
  /// אינדוקס מלאה בכל עלייה.
  Future<bool> _markPermanentFailure(
    Book book,
    IndexingFailure failure,
    BookSourceHashes sourceHashes,
    List<IndexingFailure> failures, {
    IndexingRunDiagnosticsCollector? diagnostics,
    Set<String> replaceKeys = const {},
  }) async {
    if (failure.isRetryable) return false;
    if (!_tantivyDataProvider.isIndexing.value) return false;

    try {
      await _dropReplacedDocs(replaceKeys, [book]);
      await _writeEmptyBookMarker(
        book,
        diagnostics: diagnostics,
        sourceHashes: sourceHashes,
      );
    } catch (error, stackTrace) {
      failures.add(
        IndexingFailure(
          bookTitle: book.title,
          bookPath: BookIdentity.indexedFilePath(book),
          kind: IndexingFailureKind.engineWrite,
          error: error.toString(),
          stackTrace: stackTrace.toString(),
        ),
      );
      debugPrint('⚠️ כתיבת סמן כשל קבוע עבור ${book.title} נכשלה: $error');
      return false;
    }
    if (!_tantivyDataProvider.isIndexing.value) return false;

    _markWritten(BookIdentity.indexedFilePath(book));
    return true;
  }

  /// ספרים שנכתבו בריצה הנוכחית — רק הם יוצאים מרשימת ההחלפה אחרי commit.
  final Set<String> _writtenThisRun = {};

  void _markWritten(String key) {
    _tantivyDataProvider.indexedFilePaths.add(key);
    _writtenThisRun.add(key);
  }

  /// מוחק את המסמכים החלקיים של ספר שכתיבתו למנוע נכשלה באמצע: בלעדי זה
  /// ה-commit הבא חותם ספר חלקי, שנחשב "מאונדקס" ולעולם לא מנוסה שוב.
  Future<bool> _discardPartialBookWrites(Book book) async {
    try {
      final engine = await _writer();
      await engine.deleteDocumentsByFilePaths(
        filePaths: [BookIdentity.indexedFilePath(book)],
      );
      return true;
    } catch (e) {
      debugPrint('⚠️ מחיקת מסמכים חלקיים של ${book.title} נכשלה: $e');
      return false;
    }
  }

  /// ביטול עשוי להגיע אחרי שהמנוע כתב ספר אך לפני שנרשם במעקב. אין לחתום
  /// אותו יחד עם הספרים הקודמים; מחיקה לפי מפתח הספר בטוחה גם אם טרם נכתב.
  Future<bool> _discardCancelledBookWrites(Book book) async {
    if (await _discardPartialBookWrites(book)) return true;
    await _recoverEngineAfterWriteFailure();
    return false;
  }

  /// שחזור בטוח אחרי כשל כתיבה/commit, כשמצב המנוע אינו ידוע: commit עלול
  /// היה להיחתם בדיסק גם כשהקריאה זרקה (כשל ב-reload של ה-reader בלבד).
  Future<void> _recoverEngineAfterWriteFailure() async {
    // rollback קודם — משליך כתיבות ממתינות גם אם ה-reopen ידולג (throttle).
    try {
      await (await _writer()).rollback();
    } catch (e) {
      debugPrint('⚠️ rollback אחרי כשל כתיבה נכשל: $e');
    }
    // reader טרי מהמצב החתום בדיסק + טעינת indexedFilePaths מחדש — קריאה
    // מה-reader הישן עלולה להחזיר מצב מעופש שמשחזר מעקב שגוי.
    try {
      final reopened = await _tantivyDataProvider.reopenIndex(force: true);
      if (!reopened) {
        debugPrint('⚠️ פתיחת המנוע מחדש אחרי כשל כתיבה דולגה');
      }
    } catch (e) {
      debugPrint('⚠️ פתיחת המנוע מחדש אחרי כשל כתיבה נכשלה: $e');
    }
  }

  // ספר שהפיל את התהליך פעמיים ברצף נזרק, ומסומן ככשל קבוע במקום לנסותו לעד.
  Future<void> _beginBook(Book book) async {
    final canary = IndexingCrashCanary.current;
    if (canary?.begin(BookIdentity.indexedFilePath(book)) == false) {
      throw const IndexingCrashedBefore();
    }
    await canary?.flush();
  }

  /// עוטפת את [_extractPdfPages] כך שהתוצאה לעולם אינה זריקה: שגיאת פתיחה
  /// נשמרת בתוצאה (הקורא מכריע בין sidecar להפצתה), ומשך החילוץ נמדד כאן —
  /// כך גם חילוץ שרץ מראש (prefetch) מדווח את זמנו האמיתי.
  @visibleForTesting
  Future<PdfExtraction> extractPdfPagesGuarded(
    PdfBook book, {
    void Function(PdfIndexingProgress? progress)? onProgress,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      await _beginBook(book);
      // pdfium של האינדוקס ממתין בתור ה-worker לכל עבודה אחרת (הקורא קודם).
      final extracted = await Pdfrx.runAsBackgroundWork(
        () => _extractPdfPages(book, onProgress: onProgress),
      );
      return (
        pages: extracted.pages,
        outline: extracted.outline,
        error: null,
        stackTrace: null,
        extractMs: stopwatch.elapsedMilliseconds,
        droppedPages: extracted.droppedPages,
      );
    } catch (e, st) {
      return (
        pages: const <({String reference, String text, int pageIndex})>[],
        outline: const <PdfOutlineNode>[],
        error: e,
        stackTrace: st,
        extractMs: stopwatch.elapsedMilliseconds,
        droppedPages: 0,
      );
    } finally {
      onProgress?.call(null);
    }
  }

  /// חילוץ טקסט העמודים וה-outline מה-PDF עצמו, בלי לבדוק אם הטקסט שמיש
  /// (המנוע מסנן זבל). כשל בפתיחת הקובץ מופץ לקורא, שמחליט בין sidecar להפצתו.
  Future<
    ({
      List<({String reference, String text, int pageIndex})> pages,
      List<PdfOutlineNode> outline,
      int droppedPages,
    })
  >
  _extractPdfPages(
    PdfBook book, {
    void Function(PdfIndexingProgress? progress)? onProgress,
  }) async {
    const empty = (
      pages: <({String reference, String text, int pageIndex})>[],
      outline: <PdfOutlineNode>[],
      droppedPages: 0,
    );
    final generation = _cancellationGeneration;
    bool isCancelled() =>
        !_tantivyDataProvider.isIndexing.value ||
        generation != _cancellationGeneration;
    final file = File(book.path);
    if (!await file.exists() || isCancelled()) return empty;

    // הקורא קודם — טאב שממתין לעמוד היעד לא יחכה בתור מאחורי האינדוקס.
    await PdfViewerActivity.instance.waitUntilIdle();
    final document = await openIndexingPdf(
      open: () => PdfFontFallback.openFile(book.path),
      isCancelled: isCancelled,
      cancellationChanges: _tantivyDataProvider.isIndexing,
    );
    if (document == null) return empty;
    final textTokens = <PdfPageRenderCancellationToken>{};
    final indexing = _tantivyDataProvider.isIndexing;
    void cancelTextJobs() {
      for (final token in textTokens) {
        token.cancel();
      }
    }

    void onIndexingChanged() {
      if (isCancelled()) cancelTextJobs();
    }

    indexing.addListener(onIndexingChanged);
    var extractionFailed = false;
    try {
      if (isCancelled()) return empty;
      final outline = await document.loadOutline().timeout(
        const Duration(seconds: 15),
        onTimeout: () => <PdfOutlineNode>[],
      );

      final extracted = await extractPageTextsWithRetry(
        pageCount: document.pages.length,
        onProgress: onProgress,
        loadPageText: (i) async {
          if (isCancelled()) return null;
          final page = document.pages[i];
          final token = page.createCancellationToken();
          textTokens.add(token);
          try {
            return (await page.loadTextCancellable(token))?.fullText;
          } finally {
            textTokens.remove(token);
          }
        },
        beforeEachPage: () async {
          if (isCancelled()) return false;
          await PdfViewerActivity.instance.waitUntilIdle();
          return !isCancelled();
        },
      );
      if (extracted == null || isCancelled()) return empty;

      final references = PdfPageReferenceLookup(outline, book.title);
      final pages = <({String reference, String text, int pageIndex})>[];
      for (final entry in extracted.texts.entries) {
        final i = entry.key;
        final bookmark = references.referenceAt(i + 1);
        final ref = bookmark.isNotEmpty
            ? '${book.title}, $bookmark, עמוד ${i + 1}'
            : '${book.title}, עמוד ${i + 1}';
        pages.add((reference: ref, text: entry.value, pageIndex: i));
      }

      if (extracted.droppedPages > 0) {
        debugPrint(
          '⚠️ "${book.title}": ${extracted.droppedPages} עמודים נשמטו '
          'מהחילוץ (timeout)',
        );
      }

      return (
        pages: pages,
        outline: outline,
        droppedPages: extracted.droppedPages,
      );
    } catch (_) {
      extractionFailed = true;
      rethrow;
    } finally {
      indexing.removeListener(onIndexingChanged);
      try {
        cancelTextJobs();
      } finally {
        try {
          await closeIndexingPdf(document);
        } catch (error) {
          if (!extractionFailed) rethrow;
          debugPrint('⚠️ סגירת PDF אחרי כשל חילוץ נכשלה: $error');
        }
      }
    }
  }

  /// טקסט העמודים לפי אינדקס. אחרי timeout ממתינים שוב לאותה עבודה בסוף
  /// הספר; null שהתקבל מהעבודה עצמה מאפשר ניסיון חילוץ חדש.
  @visibleForTesting
  static Future<({Map<int, String> texts, int droppedPages})?>
  extractPageTextsWithRetry({
    required int pageCount,
    required Future<String?> Function(int pageIndex) loadPageText,
    required Future<bool> Function() beforeEachPage,
    Duration pageTimeout = const Duration(seconds: 5),
    int maxPendingPages = 4,
    Duration Function()? progressElapsed,
    void Function(PdfIndexingProgress? progress)? onProgress,
  }) async {
    if (maxPendingPages < 1) {
      throw ArgumentError.value(maxPendingPages, 'maxPendingPages');
    }
    final progressClock = onProgress == null || progressElapsed != null
        ? null
        : (Stopwatch()..start());
    const progressIntervalMicros = 250 * Duration.microsecondsPerMillisecond;
    var lastReportMicros = 0;
    var phase = PdfIndexingPhase.extraction;
    var phaseTotal = pageCount;
    void report(int processed, {bool force = false}) {
      if (onProgress == null) return;
      final elapsedMicros =
          progressElapsed?.call().inMicroseconds ??
          progressClock!.elapsedMicroseconds;
      if (force || elapsedMicros - lastReportMicros >= progressIntervalMicros) {
        onProgress(
          PdfIndexingProgress(
            processed: processed,
            total: phaseTotal,
            phase: phase,
          ),
        );
        lastReportMicros = elapsedMicros;
      }
    }

    report(0, force: true);
    final pending = <int, Future<String?>>{};
    // Future<String> דוחה null ב-timeout גם כשהמשתנה הוא Future<String?>.
    final deadline = Object();
    Future<String?> load(int index) async {
      final future = pending[index] ??= loadPageText(index);
      try {
        final text = await future.timeout(
          pageTimeout,
          onTimeout: () => throw deadline,
        );
        pending.remove(index);
        return text;
      } catch (error) {
        if (identical(error, deadline)) return null;
        rethrow;
      }
    }

    final texts = SplayTreeMap<int, String>();
    Future<bool> beforeLoad(int index) async {
      if (!await beforeEachPage()) return false;
      if (pending.containsKey(index) || pending.length < maxPendingPages) {
        return true;
      }
      final oldest = pending.keys.first;
      final text = await load(oldest);
      if (!await beforeEachPage()) return false;
      if (pending.containsKey(oldest)) {
        throw PdfIndexingWorkerTimeout(
          'PDF indexing: page queue stalled',
          pageTimeout,
        );
      }
      if (text != null) texts[oldest] = text;
      return true;
    }

    final retryPages = <int>[];
    for (int i = 0; i < pageCount; i++) {
      if (!await beforeLoad(i)) return null;
      final text = await load(i);
      if (text == null) {
        retryPages.add(i);
      } else {
        texts[i] = text;
      }
      if (i + 1 < pageCount) report(i + 1);
    }

    report(pageCount, force: true);
    retryPages.removeWhere(texts.containsKey);
    if (retryPages.isNotEmpty) {
      phase = PdfIndexingPhase.retry;
      phaseTotal = retryPages.length;
      report(0, force: true);
    }
    var retried = 0;
    for (final i in retryPages) {
      if (!texts.containsKey(i)) {
        if (!await beforeLoad(i)) return null;
        final reusingPending = pending.containsKey(i);
        var text = await load(i);
        if (reusingPending && text == null && !pending.containsKey(i)) {
          if (!await beforeLoad(i)) return null;
          text = await load(i);
        }
        if (text != null) texts[i] = text;
      }
      retried++;
      if (retried < phaseTotal) report(retried);
    }
    if (retryPages.isNotEmpty) report(retried, force: true);
    final droppedPages = retryPages
        .where((index) => !texts.containsKey(index))
        .length;
    return (texts: texts, droppedPages: droppedPages);
  }

  Future<List<({String reference, String text, int pageIndex})>>
  _loadPdfSidecar(PdfBook book, List<PdfOutlineNode> outline) async {
    final candidates = <String>{
      '${book.path}.txt',
      p.setExtension(book.path, '.txt'),
    };

    File? sidecar;
    for (final candidate in candidates) {
      final f = File(candidate);
      if (await f.exists()) {
        sidecar = f;
        break;
      }
    }

    if (sidecar == null) return const [];

    final ocrText = await sidecar.readAsString();
    final pagesText = ocrText.contains('\f')
        ? ocrText.split('\f')
        : <String>[ocrText];

    final references = PdfPageReferenceLookup(outline, book.title);
    final pages = <({String reference, String text, int pageIndex})>[];
    for (int pageIndex = 0; pageIndex < pagesText.length; pageIndex++) {
      final bookmark = references.referenceAt(pageIndex + 1);
      final ref = bookmark.isNotEmpty
          ? '${book.title}, $bookmark, עמוד ${pageIndex + 1}'
          : '${book.title}, עמוד ${pageIndex + 1}';
      pages.add((
        reference: ref,
        text: pagesText[pageIndex],
        pageIndex: pageIndex,
      ));
    }
    return pages;
  }

  /// data URIs (תמונות מוטמעות בספרי EPUB/DOCX מומרים) — עשרות MB לספר
  /// מצויר. אינם ניתנים לחיפוש, מנפחים את האינדקס, וגרמו ל-abort של ה-VM
  /// בזמן אינדוקס. ההחלפה משמרת את מבנה השורות (אין מחיקת שורות).
  ///
  /// סריקה ידנית ולא RegExp — מנוע ה-regex של Dart ממוטט את המחסנית
  /// (Stack Overflow) על data URI באורך מיליוני תווים.
  @visibleForTesting
  static String stripDataUrisForIndex(String text) {
    const scheme = 'data:';
    const minPayloadLength = _minDataUriPayload;
    var matchStart = text.indexOf(scheme);
    if (matchStart < 0) return text;

    final buffer = StringBuffer();
    var copiedUpTo = 0;
    while (matchStart >= 0) {
      var end = matchStart + scheme.length;
      while (end < text.length && _isDataUriChar(text.codeUnitAt(end))) {
        end++;
      }
      if (end - matchStart - scheme.length >= minPayloadLength) {
        buffer.write(text.substring(copiedUpTo, matchStart));
        copiedUpTo = end;
      }
      matchStart = text.indexOf(scheme, end);
    }
    if (copiedUpTo == 0) return text;
    buffer.write(text.substring(copiedUpTo));
    return buffer.toString();
  }

  /// סריקת bytes ל-'data:' (ASCII, ולכן תקפה על UTF-8) — מכריעה אם מסלול
  /// ה-bytes המהיר חייב לרדת לפענוח וניקוי. false = אין מה לנקות.
  @visibleForTesting
  static bool bytesContainDataUriScheme(Uint8List bytes) {
    const scheme = [0x64, 0x61, 0x74, 0x61, 0x3A]; // 'data:'
    final last = bytes.length - scheme.length;
    for (var i = 0; i <= last; i++) {
      if (bytes[i] != scheme[0]) continue;
      var j = 1;
      while (j < scheme.length && bytes[i + j] == scheme[j]) {
        j++;
      }
      if (j == scheme.length) return true;
    }
    return false;
  }

  static const _minDataUriPayload = 64;

  /// השורות (0-based, לפי `\n`) ש-[stripDataUrisForIndex] מסיר מהן data URI.
  /// המנוע שומר את הטקסט המנוקה שלהן באינדקס במקום לקרוא מהמסד את התמונה.
  @visibleForTesting
  static Uint32List dataUriLineOrdinals(Uint8List bytes) =>
      Uint32List.fromList(_scanDataUriBytes(bytes));

  static List<int> _scanDataUriBytes(
    Uint8List bytes, {
    void Function(int start, int end)? onSpan,
  }) {
    final lines = <int>[];
    var line = 0;
    var i = 0;
    while (i < bytes.length) {
      final byte = bytes[i];
      if (byte == 0x0A) {
        line++;
      } else if (byte == 0x64 &&
          i + 5 <= bytes.length &&
          bytes[i + 1] == 0x61 &&
          bytes[i + 2] == 0x74 &&
          bytes[i + 3] == 0x61 &&
          bytes[i + 4] == 0x3A) {
        var end = i + 5;
        while (end < bytes.length && _isDataUriChar(bytes[end])) {
          end++;
        }
        if (end - i - 5 >= _minDataUriPayload) {
          if (lines.isEmpty || lines.last != line) lines.add(line);
          onSpan?.call(i, end);
        }
        i = end;
        continue;
      }
      i++;
    }
    return lines;
  }

  static bool _isDataUriChar(int c) =>
      (c >= 0x41 && c <= 0x5A) || // A-Z
      (c >= 0x61 && c <= 0x7A) || // a-z
      (c >= 0x30 && c <= 0x39) || // 0-9
      c == 0x2B || // +
      c == 0x2F || // /
      c == 0x3B || // ;
      c == 0x2C || // ,
      c == 0x3D || // =
      c == 0x2E || // .
      c == 0x2D; // -

  /// מעל הסף הזה עבודת ה-data URI נפרסת למנות או עוברת ל-isolate.
  static const int _dataUriOffFrameThreshold = 1 << 20;

  /// מנת הסריקה. נמדד 0.72ms/MiB, ולכן 4MiB ≈ 4.4ms — בתוך תקציב פריים גם
  /// ב-120Hz, בלי לפרק את הסריקה ליותר מדי סבבי event loop.
  static const int _dataUriScanChunk = 4 << 20;

  /// זהה ל-[bytesContainDataUriScheme] + [stripDataUrisForIndex], בלי לחסום
  /// פריים בספר גדול: הסריקה נפרסת למנות על ה-thread הקורא, ורק כשנמצא
  /// `data:` הניקוי ופענוח הטקסט הנותר עוברים ל-isolate. [bytes] נשמר רק כשהוא
  /// נקי; אחרת [text] מחזיק את המקור המנוקה, ו-[dataUriLines] את
  /// [dataUriLineOrdinals] שלו (null כשאין).
  ///
  /// הסריקה רצה **פעם אחת**, וכאן — תוצאתה היא שמכריעה אם צריך isolate
  /// בכלל.
  @visibleForTesting
  static Future<({Uint8List? bytes, String? text, Uint32List? dataUriLines})>
  cleanDataUrisOffFrame(Uint8List bytes) async {
    if (bytes.length < _dataUriOffFrameThreshold) {
      if (!bytesContainDataUriScheme(bytes)) {
        return (bytes: bytes, text: null, dataUriLines: null);
      }
      final cleaned = _stripDataUriBytes(bytes);
      return (bytes: null, text: cleaned.text, dataUriLines: cleaned.lines);
    }
    if (!await _containsDataUriInChunks(bytes)) {
      return (bytes: bytes, text: null, dataUriLines: null);
    }
    // מעבירים בעלות על הבתים במקום ללכוד Uint8List ב-closure: שליחת רשימה
    // mutable ל-isolate מעתיקה אותה, ובספר מצויר גדול מוסיפה עותק שלם לשיא
    // הזיכרון. אחרי הסריקה החיובית אין עוד צורך להחזיק במסלול ה-bytes.
    final transferable = TransferableTypedData.fromList([bytes]);
    final cleaned = await Isolate.run(
      () => _stripDataUriBytes(transferable.materialize().asUint8List()),
    );
    return (bytes: null, text: cleaned.text, dataUriLines: cleaned.lines);
  }

  static ({String text, Uint32List? lines}) _stripDataUriBytes(
    Uint8List bytes,
  ) {
    const decoder = Utf8Decoder(allowMalformed: true);
    final text = StringBuffer();
    var copiedUpTo = 0;

    void decodeRetained(int end) {
      // המפענח מדלג על BOM בתחילת כל מקטע; רק BOM בתחילת המקור מושמט.
      if (copiedUpTo != 0 &&
          end - copiedUpTo >= 3 &&
          bytes[copiedUpTo] == 0xef &&
          bytes[copiedUpTo + 1] == 0xbb &&
          bytes[copiedUpTo + 2] == 0xbf) {
        text.writeCharCode(0xfeff);
      }
      text.write(decoder.convert(bytes, copiedUpTo, end));
    }

    final lines = _scanDataUriBytes(
      bytes,
      onSpan: (start, end) {
        // פענוח נפרד בכל צד של ה-URI שומר על התנהגות ב-UTF-8 פגום.
        decodeRetained(start);
        copiedUpTo = end;
      },
    );
    if (lines.isEmpty) return (text: decoder.convert(bytes), lines: null);
    decodeRetained(bytes.length);
    return (text: text.toString(), lines: Uint32List.fromList(lines));
  }

  /// המנות חופפות ב-4 בייטים — בלי החפיפה `data:` שיושב על תפר בין מנות
  /// נעלם, וספר מצויר נחשב נקי.
  static Future<bool> _containsDataUriInChunks(Uint8List bytes) async {
    const overlap = 4; // 'data:'.length - 1
    for (var start = 0; start < bytes.length; start += _dataUriScanChunk) {
      var end = start + _dataUriScanChunk + overlap;
      if (end > bytes.length) end = bytes.length;
      if (bytesContainDataUriScheme(Uint8List.sublistView(bytes, start, end))) {
        return true;
      }
      await Future<void>.delayed(Duration.zero);
    }
    return false;
  }

  static Future<Uint8List> _utf8EncodeOffFrame(String text) =>
      Isolate.run(() => utf8.encode(text));

  /// [stripDataUrisForIndex] בלי לחסום פריים בספר גדול. כאן, בשונה ממסלול
  /// ה-bytes, גם הסריקה עוברת ל-isolate: מחרוזת אינה מועתקת בהעברה (נמדד
  /// 0ms על 20M תווים), ולכן בדיקה מקדימה כאן רק הייתה מכפילה את החסימה.
  @visibleForTesting
  static Future<String> stripDataUrisOffFrame(String text) {
    if (text.length < _dataUriOffFrameThreshold) {
      return Future.value(stripDataUrisForIndex(text));
    }
    return Isolate.run(() => stripDataUrisForIndex(text));
  }

  /// מקור הספר בדיוק כפי שנמסר למנוע באינדוקס: bytes גולמיים מה-DB כשאפשר
  /// (בלי פענוח/קידוד על ה-UI isolate), וירידה לטקסט מפוענח ומנוקה רק
  /// כשחייבים (תמונות מוטמעות, פורמט מומר, ספר בלי categoryId). משותף
  /// לאינדוקס ולאימות הטריות — כך שתי החתימות מחושבות על אותו קלט בדיוק.
  /// [libraryDbBookId] — ה-id ב-seforim.db כשהמקור הוא שורות הספר משם;
  /// [userBooksDbBookId] — כמוהו ב-user_books.db, [attachedDbBookId] — במסד מצורף.
  /// [dataUriLines] — השורות שנוקו מהן תמונות; ראו [dataUriLineOrdinals].
  @visibleForTesting
  Future<
    ({
      Uint8List? bytes,
      String? text,
      int? libraryDbBookId,
      int? userBooksDbBookId,
      int? attachedDbBookId,
      Uint32List? dataUriLines,
    })
  >
  loadTextBookSource(TextBook book) async {
    Uint8List? bytes;
    String? text;
    int? libraryDbBookId;
    int? userBooksDbBookId;
    int? attachedDbBookId;
    Uint32List? dataUriLines;
    if (book.categoryId != null) {
      final fromDb = await SqliteDataProvider.instance.getBookTextBytesFromDb(
        book.title,
        book.categoryId,
        book.fileType ?? 'txt',
        book.source,
      );
      bytes = fromDb?.bytes;
      libraryDbBookId = fromDb?.officialBookId;
      userBooksDbBookId = fromDb?.userBookId;
      attachedDbBookId = fromDb?.attachedBookId;
      if (bytes != null && libraryDbBookId != null) {
        final notes = await _dbBookNotes(book);
        if (!notes.isEmpty) {
          // הטקסט המאונדקס שונה משורות המסד, ולכן המנוע שומר אותו בעצמו.
          final stored = bytes;
          bytes = await Isolate.run(
            () => utf8.encode(
              rehydrateInlineNotesInText(utf8.decode(stored), notes),
            ),
          );
          libraryDbBookId = null;
        }
      }
      // ניקוי תמונות מוטמעות חייב לרוץ בשני הצדדים — אחרת חתימת האינדוקס
      // לעולם לא תתאים לאימות ו-reconcile יאנדקס את הספר מחדש בכל ריצה.
      if (bytes != null) {
        // כשהמקור מצויר, cleanDataUrisOffFrame מעביר אותו ל-isolate. מאפסים
        // את ההפניה המקומית לפני ה-await; במקרה הנקי היא מוחזרת בתוצאה.
        final rawBytes = bytes;
        bytes = null;
        final cleaned = await cleanDataUrisOffFrame(rawBytes);
        bytes = cleaned.bytes;
        text = cleaned.text;
        dataUriLines = cleaned.dataUriLines;
      }
    }
    if ((bytes == null || bytes.isEmpty) && (text == null || text.isEmpty)) {
      libraryDbBookId = null;
      userBooksDbBookId = null;
      attachedDbBookId = null;
      dataUriLines = null;
      text = await _loadTextForIndex(book);
    }
    return (
      bytes: bytes,
      text: text,
      libraryDbBookId: libraryDbBookId,
      userBooksDbBookId: userBooksDbBookId,
      attachedDbBookId: attachedDbBookId,
      dataUriLines: dataUriLines,
    );
  }

  /// הערות השוליים שהוצאו משורות הספר במסד — האינדקס מכיל אותן כמו בסכמה 6,
  /// כדי שמילה שמופיעה רק בהערה תימצא. בלי מטמון: האינדוקס עובר על כל הספרייה.
  static Future<BookNotes> _dbBookNotes(TextBook book) {
    if (!book.source.isOfficial) return Future.value(BookNotes.empty);
    return DatabaseLibraryProvider.instance.getBookNotes(
      book.title,
      categoryId: book.categoryId,
      source: book.source,
    );
  }

  /// טוען את טקסט הספר לאינדוקס, בלי להטמיע תמונות כשהממיר תומך בכך.
  ///
  /// לאינדקס אין שימוש ב-base64 של התמונות, והטמעתן מקצה מחרוזות של עשרות
  /// MB לכל ספר. פורמט שאין לו וריאנט חסר-תמונות נופל לניקוי ה-data URI
  /// אחרי ההמרה (§63, §65).
  Future<String> _loadTextForIndex(TextBook book) async {
    final filePath = book.filePath;
    final format = documentFormatOf(fileType: book.fileType, path: filePath);
    if (format != null &&
        format.supportsImageFreeConversion &&
        filePath != null) {
      final file = File(filePath);
      if (await file.exists()) {
        return convertDocumentForIndex(file, book.title, format);
      }
    }
    return stripDataUrisOffFrame(await book.text);
  }

  /// ממדי ה-facet הנוספים של הספר (מחבר/תקופה/ספר-יסוד) — משותף לכל
  /// מסלולי הכתיבה, כמו [_bookTopics]. null כשאין ממדים (המנוע מקבל
  /// `extraFacets: null` ולא רשימה ריקה — אותה משמעות, פחות העברה).
  List<String>? _bookExtraFacets(Book book) {
    final facets = BookFacetMetadataCache.instance.extraFacetsForBook(
      book,
      isFoundational: foundationalTierForBook(book) != null,
    );
    return facets.isEmpty ? null : facets;
  }

  /// נתיב ה-facet של הספר — משותף לכל מסלולי הכתיבה (טקסט, PDF, סמן-ריק),
  /// כדי שהמסלולים לא יסטו זה מזה.
  String _bookTopics(Book book) => BookFacet.buildFacetPath(
    title: book.title,
    topics: book.topics,
    externalLibraryId: book.externalLibraryId,
    bookId: book.id,
    source: book.source,
    categoryPath: book.category?.path ?? book.categoryPath,
    fileType: book.fileType,
    filePath: book is FileBook ? book.path : book.filePath,
  );

  @visibleForTesting
  static Future<bool> optimizeIndexBestEffort(
    Future<void> Function() optimize, {
    void Function(Object error, StackTrace stackTrace)? onFailure,
  }) async {
    try {
      await optimize();
      return true;
    } catch (error, stackTrace) {
      if (onFailure != null) {
        onFailure(error, stackTrace);
      } else {
        debugPrint('⚠️ optimize נכשל אחרי commit; האינדקס כבר נשמר: $error');
        debugPrintStack(
          label: 'optimize failed after final commit',
          stackTrace: stackTrace,
        );
      }
      return false;
    }
  }

  /// commit לאינדקס ורישום הספרים שנחתמו בקנרית הקריסות.
  Future<IndexWriteEngine> _commitIndex([
    IndexingRunDiagnosticsCollector? diagnostics,
  ]) async {
    final index = await _writer();
    final stopwatch = Stopwatch()..start();
    try {
      await index.commit();
    } finally {
      diagnostics?.addTime(IndexingStage.commit, stopwatch.elapsed);
    }
    IndexingCrashCanary.current?.committed(
      _tantivyDataProvider.indexedFilePaths,
    );
    return index;
  }

  /// עוטף את [callback] כך שיופעל רק בקריאה הראשונה — דיווח "האינדוקס
  /// בפועל התחיל" נשלח פעם אחת לריצה, גם כשכל ספר מדווח עליו.
  static void Function() _callOnce(void Function()? callback) {
    var called = false;
    return () {
      if (called) return;
      called = true;
      callback?.call();
    };
  }

  /// חותם התוכן של המסד לספר שנקרא מהמסד (רשמי או מצורף); null לכל השאר.
  static BigInt? _dbSourceHash(Book book, BookSourceHashes hashes) {
    final id = BookSourceHashes.sourceBookId(book);
    return id == null ? null : hashes.forSource(book.source, id);
  }

  /// סדר הקטלוג והדורות של כל ספר בר-אינדוקס בעץ [library], לפי מפתח האינדקס.
  /// [library] חייב להיות העץ המלא: ספר שחסר במיפוי ממוין בסוף התוצאות.
  static Future<List<BookOrderEntry>> buildBookOrder(Library library) async {
    final cached = _lastOrder;
    if (cached != null && identical(cached.library, library)) {
      return cached.entries;
    }
    // הבנייה מוותרת על השליטה במהלכה; קורא מקביל מצטרף אליה במקום לבנות שוב.
    final pending = _pendingOrder;
    if (pending != null && identical(pending.library, library)) {
      return pending.entries;
    }
    final entries = _buildBookOrder(library);
    final building = _pendingOrder = (library: library, entries: entries);
    try {
      return await entries;
    } finally {
      if (identical(_pendingOrder, building)) _pendingOrder = null;
    }
  }

  static Future<List<BookOrderEntry>> _buildBookOrder(Library library) async {
    final generation = _orderGeneration;
    await Future.wait([
      GenerationCache.instance.warmUp(),
      ReferenceBooksCache.instance.warmUp(),
    ]);
    final orderedBooks = SearchCatalogueOrderHelper.buildOrderedKeys<Book>(
      library,
      keyOf: (book) => book as Book,
    );
    final positions = <String, int>{};
    final entries = <String, BookOrderEntry>{};
    final slice = Stopwatch()..start();
    for (var index = 0; index < orderedBooks.length; index++) {
      // לולאה אחת על כל הספרייה תוקעת את ה-UI שניות (#5065).
      if (slice.elapsedMilliseconds >= 8) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
      final book = orderedBooks[index];
      final identity = BookIdentity.keyOf(book);
      final position = positions.putIfAbsent(identity, () => index);
      if (!isIndexableBook(book)) continue;
      final key = BookIdentity.indexedFilePath(book, catalogueKey: identity);
      entries[key] ??= BookOrderEntry(
        filePath: key,
        catalogueOrder: _catalogueOrderOf(identity, position),
        generationOrder: chronologicalOrderForBook(book),
      );
    }
    final result = entries.values.toList();
    if (generation != _orderGeneration) return result;
    _bookOrderRanks = {
      for (final entry in entries.values) entry.filePath: entry.catalogueOrder,
    };
    _lastOrder = (library: library, entries: result);
    return result;
  }

  // אותו עץ נבנה פעם אחת לטעינה: הדחיפה בטעינה וריצות האינדוקס שאחריה חולקות אותו.
  static ({Library library, List<BookOrderEntry> entries})? _lastOrder;
  static ({Library library, Future<List<BookOrderEntry>> entries})?
  _pendingOrder;
  static int _orderGeneration = 0;

  /// נקרא בכל טעינת ספרייה בכל חלון; הסדר נבנה מחדש כשיידרש.
  static void invalidateBookOrder() {
    _orderGeneration++;
    _lastOrder = null;
    _pendingOrder = null;
    _bookOrderRanks = null;
  }

  // ספרים אישיים ממוינים אחרי כל הספרייה והמסדים המצורפים, לפי id; הבסיס
  // מעל כל מקום אפשרי ברצף, והסכום חייב להיכנס ב-u32 של המיפוי.
  static const _personalOrderBase = 1 << 23;
  static const _maxCatalogueOrder = 0xFFFFFFFF;

  static int _catalogueOrderOf(String key, int position) {
    if (!key.startsWith('uid:')) return position;
    final id = int.tryParse(key.substring(4));
    if (id == null || id < 0 || 'uid:$id' != key) return position;
    final order = _personalOrderBase + id;
    return order > _maxCatalogueOrder ? position : order;
  }

  static Map<String, int>? _bookOrderRanks;

  /// מיקום כל ספר במיפוי הסדר — כפי שהמנוע ממיין בסדר הקטלוג.
  static Future<Map<String, int>> bookOrderRanks() async {
    final cached = _bookOrderRanks;
    if (cached != null) return cached;
    try {
      await buildBookOrder(await DataRepository.instance.library);
    } catch (e) {
      debugPrint('⚠️ בניית סדר הספרים נכשלה: $e');
    }
    return _bookOrderRanks ?? const {};
  }

  /// מעדכן במנוע את מיפוי הסדר; מיון התוצאות משתנה בלי אינדוקס מחדש.
  Future<void> syncBookOrder(Library library) async {
    try {
      final entries = await buildBookOrder(library);
      final engine = await _writer();
      await engine.setBookOrder(entries: entries);
    } catch (e) {
      debugPrint('⚠️ עדכון סדר הספרים במנוע נכשל: $e');
    }
  }

  /// [TextStorage.libraryDb] רק לשורות ספר שמפתחו `id:`/`uid:`/`db:<slug>:` של
  /// אותו id, כשהמנוע קורא את המסד הזה; אחרת הטקסט נשמר באינדקס.
  @visibleForTesting
  static TextStorage textStorageFor({
    required String filePath,
    required int? libraryDbBookId,
    required int? userBooksDbBookId,
    int? attachedDbBookId,
    required bool hostApiReady,
    required bool userBooksConfigured,
    bool Function(String slug) attachedConfigured = _noAttachedSource,
  }) {
    if (!hostApiReady) return TextStorage.inIndex;
    if (libraryDbBookId != null &&
        filePath == BookIdentity.officialBookKey(libraryDbBookId)) {
      return TextStorage.libraryDb;
    }
    if (userBooksConfigured &&
        userBooksDbBookId != null &&
        filePath == BookIdentity.userBookKey(userBooksDbBookId)) {
      return TextStorage.libraryDb;
    }
    final slug = BookIdentity.attachedSlugOfKey(filePath);
    if (slug != null &&
        attachedDbBookId != null &&
        attachedConfigured(slug) &&
        filePath == BookIdentity.attachedBookKey(slug, attachedDbBookId)) {
      return TextStorage.libraryDb;
    }
    return TextStorage.inIndex;
  }

  static bool _noAttachedSource(String slug) => false;

  /// האם תוכן הספר עדיין תואם את `textHash` שבאינדקס (בלי metadata — #828).
  /// בדיקה רכה: `true` כשאין חתימה או כשהספר אינו בר-אימות.
  Future<bool> textBookContentMatchesIndex(Book book, BigInt indexHash) async {
    if (indexHash == BigInt.zero) return true;
    final current = await currentTextFingerprint(book);
    return current == null || current == indexHash;
  }

  /// טביעת הטקסט הנוכחית של ספר טקסט, כפי שהאינדוקס היה חותם, או null כשאין
  /// לספר מקור. ספר שהתרוקן במסד מקבל את טביעת הטקסט הריק — לא "לא ידוע".
  Future<BigInt?> currentTextFingerprint(Book book) async {
    final textBook = _asTextBookForIndex(book);
    if (textBook == null) return null;
    final engineSource = _engineBookSource(book);
    if (engineSource != null) {
      try {
        final hash = await libraryFingerprint(
          source: engineSource,
          bookId: book.id!,
          attachedSlug: _attachedSlug(book),
          dbTitle: book.title,
        );
        if (hash != null) return hash;
      } catch (error) {
        debugPrint('⚠️ טביעת תוכן מהמנוע נכשלה ל-${book.title}: $error');
      }
    }
    final source = await loadTextBookSource(textBook);
    final text = source.text;
    final bytes =
        source.bytes ??
        (text == null || text.isEmpty ? null : await _utf8EncodeOffFrame(text));
    if (bytes != null && bytes.isNotEmpty) {
      return contentFingerprint(text: bytes);
    }
    // המנוע ומסלול הבייטים אינם מבחינים בין ספר ריק לספר חסר; המסד כן.
    if (textBook.categoryId == null) return null;
    final dbText = await SqliteDataProvider.instance.getBookTextFromDb(
      textBook.title,
      textBook.categoryId,
      textBook.fileType ?? 'txt',
      textBook.source,
      true,
    );
    return dbText == null ? null : contentFingerprint(text: const []);
  }

  /// שומר לריצה הבאה את מה שריצה שבוטלה לפני שהתחילה הייתה מחליפה ובודקת.
  Future<void> rememberChangedBooks(
    List<Book> books, {
    List<Book> checkBooks = const [],
    bool checkLibrary = false,
  }) async {
    if (books.isEmpty && checkBooks.isEmpty && !checkLibrary) return;
    final store = PendingReindexStore.forIndex(
      await _indexStatePath(),
    );
    if (store == null) return;
    final stored = await store.read();
    final changedKeys = {
      ...stored.keys,
      for (final book in books) BookIdentity.indexedFilePath(book),
    };
    await store.save(
      changedKeys,
      checkLibrary: checkLibrary ? true : null,
      checkKeys: {
        ...stored.checkKeys,
        for (final book in checkBooks) BookIdentity.indexedFilePath(book),
      }.difference(changedKeys),
    );
  }

  /// Cancels the ongoing indexing process.
  void cancelIndexing() {
    _cancellationGenerations[_tantivyDataProvider] =
        _cancellationGeneration + 1;
    _tantivyDataProvider.isIndexing.value = false;
    SeforimBackend.instance.cancelLibraryBuild();
    // ביטול בזמן השהיה מעיר את הלולאה כדי שתפגוש את דגל הביטול.
    resumeIndexing();
  }

  /// עוצר גם את עדכון ספרי הספרייה שרץ ברקע. לעצירה של המשתמש, לפני
  /// [cancelIndexing].
  static void stopLibraryUpdate() =>
      SeforimBackend.instance.stopLibraryUpdate();

  /// Clears the index and resets the list of indexed books.
  Future<bool> clearIndex() async {
    final schemaCheck = SqliteDataProvider.instance.checkUnsupportedDbSchema();
    if (schemaCheck is bool ? schemaCheck : await schemaCheck) {
      return false;
    }
    return withIndexingSuspended(() async {
      await _tantivyDataProvider.clear();
      return true;
    });
  }

  /// מסיר מהאינדקס את רשומות הספרים הנתונים — מחיקה מדויקת לפי מפתח
  /// ה-filePath שהמסמכים נכתבו איתו ([BookIdentity.indexedFilePath]), כך שספר
  /// אחר החולק את אותה כותרת אינו נפגע. מחזיר האם המחיקה נקלטה.
  Future<bool> dropBookIndexEntries(Iterable<Book> books) async {
    final keys = <String>{
      for (final book in books) BookIdentity.indexedFilePath(book),
    }..remove('');
    return _deleteIndexedFilePaths(keys);
  }

  Future<bool> dropHiddenIndexEntries(Library library) async {
    final hidden = hiddenStore.load();
    if (hidden.isEmpty) return true;
    if (!await _tantivyDataProvider.indexedBooksReady()) return false;
    final categoryHiddenBooks = hidden.booksHiddenByCategory(library);
    final categoryMemo = Expando<bool>();
    return dropBookIndexEntries(
      library.getIndexableBooks().where(
        (book) =>
            hidden.excludesFromIndex(
              book,
              categoryHiddenBooks: categoryHiddenBooks,
              categoryMemo: categoryMemo,
            ) &&
            isBookIndexed(book),
      ),
    );
  }

  // גם שחזור גיבוי והעברת ספרייה מוחקים מחוץ לתור ה-BLoC. rollback של
  // מחיקה שנכשלה היה משליך גם מחיקה אחרת שעוד לא נחתמה.
  static Future<void> _indexDeletionTail = Future<void>.value();

  /// מוחק רשומות אינדקס לפי מפתחות ה-filePath שלהן ומעדכן את המעקב בזיכרון
  /// רק אחרי commit מאושר. בכשל delete/commit מבצע שחזור מנוע אמין
  /// ([_recoverEngineAfterWriteFailure]: rollback + reopen מאולץ) ומחזיר
  /// false — כך המעקב לא מסומן כמנוקה בעוד מחיקה עלולה להיכתב לדיסק מאוחר.
  Future<bool> _deleteIndexedFilePaths(
    Set<String> keys, {
    Future<bool> Function()? canDelete,
  }) {
    if (keys.isEmpty) return Future.value(true);

    final result = _indexDeletionTail.then((_) async {
      final engine = await _writer();
      if (canDelete != null && !await canDelete()) return false;
      try {
        await engine.deleteDocumentsByFilePaths(filePaths: keys.toList());
        await engine.commit();
      } catch (e) {
        // המחיקה עלולה להיקלט ב-writer ולהיחתם בפעולה מאוחרת ללא rollback.
        debugPrint('⚠️ מחיקת רשומות אינדקס נכשלה: $e');
        await _recoverEngineAfterWriteFailure();
        return false;
      }
      _tantivyDataProvider.indexedFilePaths.removeAll(keys);
      return true;
    });
    _indexDeletionTail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// מוחק את כל רשומות הספרים האישיים (`uid:`); false כשהמחיקה נכשלה.
  Future<bool> dropUserBookEntries() async {
    if (!await _tantivyDataProvider.indexedBooksReady()) return false;
    return _deleteIndexedFilePaths({
      for (final key in _tantivyDataProvider.indexedFilePaths)
        if (key.startsWith('uid:')) key,
    });
  }

  /// מסיר מהאינדקס רשומות "יתומות" — ספרים שכבר אינם בספרייה (למשל ספר
  /// אישי שנמחק או תיקייה מותאמת שהוסרה). בלעדי זה מסמכי הספר ממשיכים
  /// לעלות בחיפוש ולהיפתח לספר שגוי.
  ///
  /// נוגע במפתחות ספרים אישיים (`uid:`), מסדים מצורפים (`db:`, ראה
  /// [_attachedOrphanRule]), במפתחות נתיב-מוחלט (PDF) שהקובץ מאחוריהם כבר
  /// לא קיים בדיסק, ובמפתחות חיצוניים (`ext:`) שאינם בקטלוג (#8052). מפתח
  /// חיצוני נמחק רק כשהקטלוג הנוכחי מכיל ספרים מהמסד והמנוע פתוח בנתיב
  /// האינדקס המבוקש. ספרי המסד (`id:`) מתעדכנים מהמסד עצמו, לא כאן.
  ///
  /// מחזיר את מספר הספרים שהוסרו.
  Future<int> dropOrphanedIndexEntries(
    Library library, {
    bool compact = false,
    @visibleForTesting List<CustomFolder>? customFolders,
    @visibleForTesting Set<String>? preservedHiddenUserBookKeys,
    @visibleForTesting List<AttachedLibrary>? attachedLibraries,
    @visibleForTesting String? libraryRoot,
  }) async {
    final books = library.getIndexableBooks();
    if (books.isEmpty) return 0;

    // בלי הרשימה מהאינדקס אין לדעת אילו רשומות יתומות.
    if (!await _tantivyDataProvider.indexedBooksReady()) return 0;

    // ספרים אישיים ב"בלי ספרים אישיים" ו-PDF כשאינדוקסם כבוי נמחקים כמו יתומים.
    final mode = indexUpdateMode();
    final includePdfs = indexPdfBooks();
    bool admits(Book book) =>
        mode.admits(book) && (includePdfs || book is! PdfBook);
    final libraryKeys = <String>{
      for (final book in books)
        if (admits(book)) BookIdentity.indexedFilePath(book),
    };
    final excludedKeys = <String>{
      for (final book in books)
        if (!admits(book)) BookIdentity.indexedFilePath(book),
    };

    // כונן חיצוני מנותק: השורש אינו קיים, ולכן הקבצים שתחתיו אינם יתומים
    // אלא בלתי-נגישים — מחיקתם הייתה מאנדקסת אותם מחדש בכל חיבור.
    final folders =
        customFolders ?? PersonalFoldersInfo.readConfiguredFolders();
    final unreachableRoots = <String>[];
    for (final folder in folders) {
      if (!await Directory(folder.path).exists()) {
        unreachableRoots.add(folder.path);
      }
    }

    // תיקייה מוסתרת אינה נכנסת לעץ, אבל הספרים שלה נשארים ב-user_books.db.
    // מפתחות `uid:` של ספר קיים מאותה תיקייה נשמרים; מפתח של ספר שנמחק
    // באמת אינו מופיע במסד ולכן ממשיך להימחק כיתום.
    final hiddenUserBookKeys = !mode.indexesPersonalBooks
        ? const <String>{}
        : preservedHiddenUserBookKeys ??
              await _hiddenUserBookIndexKeys(folders);

    final attached = attachedLibraries ?? _registeredAttachedLibraries();
    final isAttachedOrphan = _attachedOrphanRule(books, attached);

    // תיקייה מוסתרת מזוהה לפי שורשה; ספרים ממסדים מזוהים בנפרד לפי מקורם.
    // null — השורשים המוגנים אינם ידועים, ולכן לא מוחקים לפי מיקום בתיקייה.
    final hiddenFolderNames = CustomFoldersManager.hiddenFolderNames(folders);
    final hiddenPersonalRoots = [
      for (final folder in folders)
        if (hiddenFolderNames.contains(folder.name) &&
            !unreachableRoots.contains(folder.path))
          folder.path,
    ];
    final protectedRoots =
        mode.indexesPersonalBooks || hiddenPersonalRoots.isEmpty
        ? null
        : await _nonPersonalRoots(libraryRoot, attached);

    // ספר חיצוני שהוסר מהספרייה נשאר באינדקס ולא נפתח (#8052). קטלוג בלי
    // אף ספר מהמסד (המסד לא נטען) אינו מעיד שספריו נמחקו.
    final officialCatalogueLoaded = libraryKeys
        .followedBy(excludedKeys)
        .any((key) => key.startsWith('id:'));

    final orphans = <String>{};
    final externalOrphans = <String>{};
    // snapshot — הלולאה מכילה await ואסור שהסט החי ישתנה תחתיה.
    for (final key in _tantivyDataProvider.indexedFilePaths.toList()) {
      if (libraryKeys.contains(key)) continue;
      if (excludedKeys.contains(key)) {
        orphans.add(key);
      } else if (key.startsWith('ext:')) {
        if (officialCatalogueLoaded) externalOrphans.add(key);
      } else if (key.startsWith('uid:')) {
        // null = כשל בקריאת user_books.db: נשארים שמרניים ולא מוחקים ספרי
        // תיקייה מוסתרת שעלולים לחזור לעץ בלי אינדוקס מחדש.
        if (hiddenUserBookKeys == null || !hiddenUserBookKeys.contains(key)) {
          orphans.add(key);
        }
      } else if (key.startsWith('db:')) {
        if (!mode.indexesPersonalBooks || isAttachedOrphan(key)) {
          orphans.add(key);
        }
      } else if (p.isAbsolute(key) &&
          protectedRoots != null &&
          hiddenPersonalRoots.any((root) => p.isWithin(root, key)) &&
          !protectedRoots.any(
            (root) => p.equals(root, key) || p.isWithin(root, key),
          )) {
        orphans.add(key);
      } else if (p.isAbsolute(key) &&
          !unreachableRoots.any((root) => p.isWithin(root, key)) &&
          !await File(key).exists()) {
        orphans.add(key);
      }
    }
    // כשל delete/commit ⇒ שחזור מנוע והחזרת 0: המעקב לא סומן כמנוקה, כך
    // שקובץ שיחזור לספרייה לא יידלג בטעות כ"מאונדקס".
    if (!await _deleteIndexedFilePaths(orphans)) return 0;
    var dropped = orphans.length;
    final activeIndexPath = externalOrphans.isEmpty
        ? null
        : _tantivyDataProvider.activeIndexPath;
    if (activeIndexPath != null) {
      final data = DataRepository.instance;
      final catalog = data.libraryCacheIdentity;
      // רענון יכול להחליף את הקטלוג בעוד האירוע ממתין בתור, וגם במהלך מחיקה.
      if (catalog is Future<Library> && identical(await catalog, library)) {
        final deleted = await _deleteIndexedFilePaths(
          externalOrphans,
          canDelete: () async =>
              p.equals(activeIndexPath, await SeforimBackend.userIndexDir()) &&
              identical(data.libraryCacheIdentity, catalog),
        );
        if (deleted) dropped += externalOrphans.length;
      }
    }
    if (dropped == 0) return 0;
    // תחזוקה מפורשת בלבד: ניקוי היתומים בעלייה אינו מבקש איחוד כבד.
    if (compact && !indexPdfBooks()) {
      final index = await _writer();
      await optimizeIndexBestEffort(index.optimize);
    }
    debugPrint('🧹 נוקו $dropped ספרים יתומים מהאינדקס');
    return dropped;
  }

  static Future<List<String>?> _nonPersonalRoots(
    String? libraryRoot,
    List<AttachedLibrary>? attached,
  ) async {
    if (attached == null) return null;
    String? root = libraryRoot;
    if (root == null) {
      try {
        root = await AppPaths.getLibraryPath();
      } catch (error) {
        debugPrint('⚠️ לא ניתן לקרוא את נתיב הספרייה: $error');
        return null;
      }
    }
    return [root, for (final library in attached) p.dirname(library.path)];
  }

  /// null — הרשימה לא נקראה, ולכן אי אפשר לזהות מסד שהוסר.
  static List<AttachedLibrary>? _registeredAttachedLibraries() {
    try {
      return AttachedLibraryRegistry.instance.librariesIfKnown;
    } catch (error) {
      debugPrint('⚠️ לא ניתן לקרוא את רשימת המסדים המצורפים: $error');
      return null;
    }
  }

  /// מפתח `db:` יתום רק כשהמסד הוסר מהרשימה, או כשהמסד זמין ונטען לעץ
  /// והספר כבר אינו בו. מסד לא-זמין או מוסתר שומר את האינדקס שלו (#1295).
  static bool Function(String key) _attachedOrphanRule(
    List<Book> books,
    List<AttachedLibrary>? libraries,
  ) {
    if (libraries == null) return (_) => false;
    final registered = {for (final library in libraries) library.slug};
    final loaded = {
      for (final book in books)
        if (book.source case AttachedBookSource(:final slug)) slug,
    };
    final visible = {
      for (final library in libraries)
        if (library.isVisibleInLibrary) library.slug,
    };
    return (key) {
      final slug = BookIdentity.attachedSlugOfKey(key);
      if (slug == null) return false;
      if (!registered.contains(slug)) return true;
      return visible.contains(slug) && loaded.contains(slug);
    };
  }

  /// מפתחות האינדקס של ספרים שקיימים רק בתיקיות שמוסתרות מהעץ.
  ///
  /// ל-`uid:` אין נתיב, ולכן הקריאה נשענת על `source` של user_books.db
  /// במקום לדלג על כל המפתחות ברגע שקיימת תיקייה מוסתרת אחת.
  Future<Set<String>?> _hiddenUserBookIndexKeys(
    List<CustomFolder> folders,
  ) async {
    final hiddenFolderNames = CustomFoldersManager.hiddenFolderNames(folders);
    if (hiddenFolderNames.isEmpty) return const {};

    final hiddenFolders = folders
        .where((folder) => hiddenFolderNames.contains(folder.name))
        .toList(growable: false);
    final hiddenSources = {
      for (final folder in hiddenFolders)
        CustomFolderSource.nameForFolder(folder.path),
    };

    try {
      final repository = await UserBooksDatabaseHolder.instance.repository;
      final books = await repository.getAllBooksLean();
      final sourceNames = <int, String?>{};
      for (final sourceId in books.map((book) => book.sourceId).toSet()) {
        sourceNames[sourceId] = (await repository.getSourceById(
          sourceId,
        ))?.name;
      }

      return {
        for (final book in books)
          if (_isHiddenFolderBook(
            sourceName: sourceNames[book.sourceId],
            filePath: book.filePath,
            hiddenSources: hiddenSources,
            hiddenFolders: hiddenFolders,
          ))
            BookIdentity.userBookKey(book.id),
      };
    } catch (error) {
      debugPrint('⚠️ לא ניתן לזהות ספרי תיקיות מוסתרות באינדקס: $error');
      return null;
    }
  }

  static bool _isHiddenFolderBook({
    required String? sourceName,
    required String? filePath,
    required Set<String> hiddenSources,
    required List<CustomFolder> hiddenFolders,
  }) {
    if (sourceName != CustomFolderSource.legacyExternalSourceName) {
      return hiddenSources.contains(sourceName);
    }
    if (filePath == null || filePath.isEmpty) return false;
    return hiddenFolders.any(
      (folder) =>
          p.equals(folder.path, filePath) || p.isWithin(folder.path, filePath),
    );
  }

  /// מסיר מהאינדקס רשומות של ספרי-קובץ שנתיבם השתנה בהעברת הספרייה.
  ///
  /// רשומות אלו מאונדקסות לפי נתיב מוחלט (PDF, וספרי קובץ ללא id יציב),
  /// ולכן אחרי העברה הן מצביעות לנתיב הישן. בלי הסרתן, האינדוקס האוטומטי
  /// שלאחר הרענון מוסיף את אותם ספרים בנתיב החדש ⇒ כפילויות ותוצאות שבורות.
  Future<bool> dropRelocatedFileBookEntries(
    Iterable<Book> relocatedBooks,
  ) async => dropBookIndexEntries(relocatedBooks);

  /// סוגי הספרים שהאינדוקס מעבד (ספרי מסמך דרך [_asTextBookForIndex]). שאר
  /// הסוגים מדולגים בשקט, ולכן חייבים להיות מחוץ לבדיקות הסטטוס.
  static bool isIndexableBook(Book book) =>
      book is TextBook ||
      (book is PdfBook && !isBundledTalmudBavliPdf(book)) ||
      book is ConvertibleDocumentBook;

  /// מסכת PDF מצורפת אינה מאונדקסת: הטקסט המלא שלה כבר באינדקס, ותוצאת
  /// טקסט נפתחת ב-PDF לפי הגדרת פורמט הפתיחה — האינדוקס רק הכפיל תוצאות.
  static bool isBundledTalmudBavliPdf(PdfBook book) =>
      book.source.isOfficial &&
      DatabaseConstants.isTalmudBavliPdfExternalLibraryId(
        book.externalLibraryId,
      );

  /// ממפה ספר לזרימת האינדוקס של TextBook; null לסוגים שאינם טקסטואליים.
  static TextBook? _asTextBookForIndex(Book book) => switch (book) {
    final TextBook b => b,
    final ConvertibleDocumentBook b => b.toTextBook(),
    _ => null,
  };

  /// Waits until the underlying data provider is fully initialized
  /// (indexedFilePaths loaded from the index itself).
  Future<void> awaitReady() async {
    await _writer();
  }

  /// Checks if indexing is currently in progress.
  bool isIndexing() {
    return _tantivyDataProvider.isIndexing.value;
  }
}

class _LibraryBatchCleanupFailure implements Exception {
  const _LibraryBatchCleanupFailure(this.cause);
  final Object cause;

  @override
  String toString() => cause.toString();
}

/// מצב אצוות הספרייה לאורך ריצת אינדוקס אחת.
class _LibraryBatches {
  final sizer = LibraryBatchSizer();

  /// נוספו באצווה ונרשמו במעקב; הלולאה ספר-ספר רק סופרת אותם.
  final handled = <Book>{};

  /// המנוע לא הוסיף אותם (חסר/לא זמין/כשל) — למסלול הרגיל.
  final attempted = <Book>{};

  /// כשל writer באצווה: שאר הריצה במסלול הרגיל.
  bool disabled = false;
}

/// בדיקה במעבר אחד על חותמות המנוע: metadata לכל ספר בלי לקרוא טקסט, ותוכן
/// לפי חותם המסד — ובהיעדרו לפי טביעת הטקסט. PDF וספר אישי: רק metadata.
class StampChangeDetector implements IndexChangeDetector {
  StampChangeDetector(
    this._repository, {
    @visibleForTesting this._loadSourceHashes,
    @visibleForTesting this._textMatchesIndex,
    @visibleForTesting
    this._metadataFingerprint = computeBookMetadataFingerprint,
  });

  final IndexingRepository _repository;
  final Future<BookSourceHashes> Function(List<Book> books)? _loadSourceHashes;
  final Future<bool> Function(Book book, BigInt textHash)? _textMatchesIndex;
  final BigInt Function({
    required String title,
    required String topics,
    List<String>? extraFacets,
  })
  _metadataFingerprint;

  @override
  Future<List<Book>?> detectChanged(
    List<Book> candidates, {
    required Library library,
    required bool Function() isCancelled,
    required Future<void> Function() waitWhilePaused,
    void Function(Book book)? onMetadataOnlyChanged,
    void Function(int processed, int total)? onProgress,
  }) async {
    final engine = await _repository._writer();
    final stamps = {
      for (final stamp in await engine.getBookStamps()) stamp.filePath: stamp,
    };
    final indexed = [
      for (final book in candidates)
        if (stamps.containsKey(
          BookIdentity.indexedFilePath(book),
        ))
          book,
    ];
    if (indexed.isEmpty) return const [];
    await Future.wait([
      GenerationCache.instance.warmUp(),
      ReferenceBooksCache.instance.warmUp(),
      BookFacetMetadataCache.instance.warmUp(),
    ]);
    final sourceHashes =
        await (_loadSourceHashes?.call(indexed) ??
            IndexingRepository.loadSourceHashes(indexed));

    final total = indexed.length;
    onProgress?.call(0, total);
    final changed = <Book>[];
    final stopwatch = Stopwatch()..start();
    var textReads = 0;
    for (final (index, book) in indexed.indexed) {
      await waitWhilePaused();
      if (isCancelled()) return null;
      final stamp = stamps[BookIdentity.indexedFilePath(book)]!;
      final metadata = _metadataFingerprint(
        title: book.title,
        topics: _repository._bookTopics(book),
        extraFacets: _repository._bookExtraFacets(book),
      );
      // חותם אפס מזהה PDF שאונדקס בשורות וצריך להיכתב מחדש בעמודים.
      if (book is PdfBook && stamp.textHash == BigInt.zero) {
        changed.add(book);
      } else if (stamp.metadataHash == BigInt.zero ||
          stamp.metadataHash != metadata) {
        changed.add(book);
        final sourceHash = IndexingRepository._dbSourceHash(book, sourceHashes);
        if (sourceHash == null ||
            stamp.sourceHash == BigInt.zero ||
            sourceHash == stamp.sourceHash) {
          onMetadataOnlyChanged?.call(book);
        }
      } else {
        final sourceHash = IndexingRepository._dbSourceHash(book, sourceHashes);
        if (sourceHash != null && stamp.sourceHash != BigInt.zero) {
          if (sourceHash != stamp.sourceHash) changed.add(book);
        } else if (_needsTextCheck(book)) {
          textReads++;
          // textHash אפס = "לא ניתן לאימות" — מאנדקסים כדי לרכוש חותם תקין.
          if (stamp.textHash == BigInt.zero ||
              !await _textMatches(book, stamp.textHash)) {
            changed.add(book);
          }
          if (isCancelled()) return null;
        }
      }
      onProgress?.call(index + 1, total);
      if (index % 50 == 49) await Future<void>.delayed(Duration.zero);
    }
    debugPrint(
      '🔎 בדיקה: $total ספרים, $textReads בטביעת טקסט, '
      '${changed.length} השתנו, ב-${stopwatch.elapsed}',
    );
    return isCancelled() ? null : changed;
  }

  // ספר פגום אחד אינו מבטל את הבדיקה — הוא רק אינו בר-השוואה.
  Future<bool> _textMatches(Book book, BigInt textHash) async {
    try {
      final injected = _textMatchesIndex;
      if (injected != null) return await injected(book, textHash);
      return await _repository.textBookContentMatchesIndex(book, textHash);
    } on DocumentConversionException catch (e) {
      debugPrint('🔎 בדיקה: דילוג על "${book.title}" — $e');
      return true;
    }
  }

  /// שינוי בספר אישי או בקובץ מדווח במדויק בסריקת התיקיות.
  static bool _needsTextCheck(Book book) =>
      book is! PdfBook &&
      !book.source.isUser &&
      (book is TextBook || book is ConvertibleDocumentBook);
}
