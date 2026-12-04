import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart'
    show bookSearchWordMatchesFuzzy, bookSearchWordPairMatches;
import 'package:otzaria/find_ref/book_name_match.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/category.dart' as db_models;
import 'package:otzaria/migration/models/pdf_outline_cache_entry.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/pdf_book/utils/pdf_viewer_activity.dart';
import 'package:otzaria/search/utils/foundational_book_classifier.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:pdfrx/pdfrx.dart';

/// In-memory cache for reference finding.
///
/// Uses shared caches:
/// - BooksCache: shared with library screen (book table)
/// - AcronymsCache: exclusive to FindRef (book_acronym table)
///
/// This avoids loading the same data twice into memory.
/// Scope: only the "book selection" phase. TOC lookup is handled elsewhere.
class ReferenceBooksCache {
  ReferenceBooksCache._();

  static final ReferenceBooksCache instance = ReferenceBooksCache._();
  static const Duration _persistentPdfOutlineCacheTtl = Duration(days: 90);

  /// רענון accessedAt רק כשהתיישן כך: החימום קורא כל PDF בכל הפעלה, ו-UPDATE
  /// לכל אחד היה כתיבה ל-cache.db בכל עלייה. נשאר מרווח גדול לפני ה-TTL.
  static const Duration _persistentPdfOutlineTouchAge = Duration(days: 30);

  bool _isLoaded = false;
  Future<void>? _loadingFuture;
  Object? _loadedAcronyms;

  /// מונה דורות לזיהוי [clear] שקרה במהלך טעינה.
  int _generation = 0;

  /// מתחלף רק ב-[clear]. נתיבי הקטגוריות נבנים רק בטעינה שאחרי ניקוי או
  /// אחרי כשל, ולכן כל עוד הקאש טעון הם קבועים בתוך דור.
  int get generation => _generation;

  /// מנוע ההתאמה על קטלוג הספרייה הרשמית.
  late final BookTitleIndex _official = BookTitleIndex._official(
    () => debugCatalogScans++,
    _matchFsPdfBooks,
    (book) =>
        FoundationalBookClassifier.classify(
          _categoryPaths[book.id],
          book.title,
        ) ==
        2,
  );

  // PDF books from file system (not in DB) — stored as (normalizedTitle, hit)
  final List<(String, ReferenceBookHit)> _fsPdfBooks =
      <(String, ReferenceBookHit)>[];
  final Set<String> _dbPdfTitles = <String>{};

  // Lazy PDF outline cache: filePath → Future of outline entries
  // Populated on demand (and optionally pre-warmed in background after warmUp).
  final Map<String, Future<List<(String, String, int)>>> _pdfOutlineCache =
      <String, Future<List<(String, String, int)>>>{};

  /// פונקציית הפענוח של outline מ-PDF. ניתן להחליפה בבדיקות כדי להחליף את
  /// ה-I/O הממשי בפעולה דטרמיניסטית, בלי להוציא את התלות ב-pdfrx לחוץ.
  @visibleForTesting
  Future<List<(String, String, int)>> Function(String filePath)
  pdfOutlineParser = _parsePdfOutlineEntries;

  /// Injection לבדיקות בלבד: repository ייעודי ל-persistent cache של
  /// outlines. אם לא סופק — נשתמש ב-[SqliteDataProvider.instance.repository].
  @visibleForTesting
  SeforimRepository? pdfOutlineCacheRepositoryOverride;

  /// Injection לבדיקות בלבד: קריאת metadata של הקובץ (size + mtime).
  /// מחזיר `null` אם הקובץ לא זמין ולכן אין טעם לגשת ל-persistent cache.
  @visibleForTesting
  Future<({int fileSize, int lastModified})?> Function(String filePath)?
  pdfFileMetadataProviderOverride;

  /// Injection לבדיקות בלבד: שעון מילישניות.
  @visibleForTesting
  int Function()? nowProviderOverride;

  /// Injection לבדיקות בלבד: ספק הקטגוריות עבור [_prewarmCategoryPaths]. אם
  /// `null` (ברירת מחדל) — `_prewarmCategoryPaths` ניגש ל-[SqliteDataProvider].
  /// טסטים יכולים להציב פונקציה זורקת חריגה לבדיקת מסלול הכשל, או רשימה
  /// קונקרטית לבדיקת הצלחה.
  @visibleForTesting
  Future<List<db_models.Category>> Function()? categoriesProviderOverride;

  bool get isLoaded =>
      _isLoaded &&
      identical(_loadedAcronyms, AcronymsCache.instance.officialSnapshot);

  bool get needsWarmUp =>
      !isLoaded ||
      (!AcronymsCache.instance.isLoaded &&
          SqliteDataProvider.instance.repository != null);

  Future<void> warmUp() async {
    if (!needsWarmUp) return;
    if (isLoaded) {
      await AcronymsCache.instance.warmUp();
      if (isLoaded) return;
    }
    if (_loadingFuture != null) return _loadingFuture;

    final loading = _loadingFuture = _loadInternal();

    try {
      await loading;
    } finally {
      if (identical(_loadingFuture, loading)) _loadingFuture = null;
    }
  }

  Future<void> _loadInternal() async {
    final myGen = _generation;
    try {
      // Warm up shared caches
      await BooksCache.instance.warmUp();
      if (myGen != _generation) return;
      // רשימה ריקה תקינה; רק טעינה שלא הושלמה מעידה שאין עדיין במה לחפש.
      if (!BooksCache.instance.isLoaded) {
        debugPrint(
          '[ReferenceBooksCache] aborting warmUp — BooksCache not loaded; '
          'next warmUp() will retry',
        );
        return;
      }
      await AcronymsCache.instance.warmUp();
      if (myGen != _generation) return;
      final acronyms = AcronymsCache.instance.officialSnapshot;

      // Pre-compute normalized titles for fast matching.
      // בונים למפה מקומית — ה-cache החי לא נוגע עד ה-swap בסוף.
      // יציאה ל-event loop כל chunk כדי לא לחסום את ה-UI thread על
      // ספריות גדולות (~50K ספרים × regex לנורמליזציה).
      final localNormalizedTitles = <int, String>{};
      final localTitleTokens = <int, List<String>>{};
      final localMatchTitles = <int, String>{};
      const yieldBatch = 1000;
      var processed = 0;
      // עותק: הלולאה ממתינה באמצע, ו-books הוא תצוגה חיה של הקאש.
      for (final book in BooksCache.instance.books.toList(growable: false)) {
        final normalized = _normalizeForMatch(book.title);
        localNormalizedTitles[book.id] = normalized;
        localTitleTokens[book.id] = _splitTitleTokens(normalized);
        localMatchTitles[book.id] = bookNameMatchForm(normalized);
        if (++processed % yieldBatch == 0) {
          await Future<void>.delayed(Duration.zero);
          if (myGen != _generation) return;
        }
      }

      // Duplicate FS PDFs stay in the cache so one can surface if its DB twin is hidden.
      final dbPdfTitles = BooksCache.instance.books
          .where((b) => b.fileType == 'pdf')
          .map((b) => b.title)
          .toSet();

      // מפה מכותרת → orderIndex הנמוך ביותר מקרב כל ספרי ה-DB (כולל טקסט).
      // FS PDF בעל אותה כותרת כספר DB יירש את ה-orderIndex שלו, כדי שלא
      // ידחק לסוף הרשימה (999.0 קבוע).
      final titleToDbOrderIndex = <String, double>{};
      for (final book in BooksCache.instance.books) {
        final existing = titleToDbOrderIndex[book.title];
        if (existing == null || book.orderIndex < existing) {
          titleToDbOrderIndex[book.title] = book.orderIndex;
        }
      }

      // Load file-system PDFs, including titles also present in the DB.
      // PDF outline parsing is NOT done here — it happens lazily via getPdfOutlineEntries().
      final localFsPdfBooks = <(String, ReferenceBookHit)>[];
      if (FileSystemLibraryProvider.instance.isInitialized) {
        final keyToPath =
            await FileSystemLibraryProvider.instance.physicalKeyToPath;
        if (myGen != _generation) return;
        var processedPdfs = 0;
        for (final entry in keyToPath.entries) {
          final key = BookCompositeKey.tryParse(entry.key);
          if (key == null || key.fileType != 'pdf') continue;
          final normalizedTitle = _normalizeForMatch(key.title);
          if (normalizedTitle.isEmpty) continue;

          // FS PDF inherits the DB book's orderIndex when one exists with the same title,
          // preventing it from being pushed behind all text books (default 999.0).
          final orderIdx = titleToDbOrderIndex[key.title] ?? 999.0;

          localFsPdfBooks.add((
            normalizedTitle,
            ReferenceBookHit(
              bookId: -1,
              title: key.title,
              normalizedTitle: normalizedTitle,
              filePath: entry.value,
              fileType: 'pdf',
              matchRank: 0,
              orderIndex: orderIdx,
            ),
          ));
          if (++processedPdfs % yieldBatch == 0) {
            await Future<void>.delayed(Duration.zero);
            if (myGen != _generation) return;
          }
        }
      }

      // Swap אטומי — רק אם הדור עדיין שלנו.
      if (myGen != _generation) return;

      _official.installTitles(
        localNormalizedTitles,
        titleTokens: localTitleTokens,
        matchTitles: localMatchTitles,
      );
      _fsPdfBooks
        ..clear()
        ..addAll(localFsPdfBooks);
      _dbPdfTitles
        ..clear()
        ..addAll(dbPdfTitles);
      _categoryPaths.clear();
      _eraBooks = null;

      await _official.prewarmDerivedAliases();
      if (myGen != _generation) return;
      if (!await _prewarmFuzzyVocabulary(localNormalizedTitles, myGen)) return;
      if (myGen != _generation) return;

      // Pre-warm category paths **לפני** סימון הקאש כ-loaded — דירוג ה-FindRef
      // מסתמך על resolver סינכרוני שיחזיר null אם הקאש עוד לא מוכן, ואז
      // כל הסיווג "ספר יסוד" מבוטל בחיפוש הראשון. שאילתה אחת + walk בזיכרון
      // היא חבילה זולה (~hundreds of ms על ספרייה של ~10K ספרים), שווה
      // לחסום את ה-warmUp עליה. PDF outline pre-warm נשאר בריקה כי הוא
      // יקר משמעותית (file I/O).
      //
      // אם prewarm נכשל (לדוגמה, lock זמני על ה-DB) — נחזור בלי לסמן
      // `_isLoaded = true`, כך שה-warmUp הבא יזכה לנסות שוב במקום להישאר
      // עם classifier מבוטל לכל ה-session.
      final pathsOk = await _prewarmCategoryPaths(myGen);
      if (myGen != _generation) return;
      if (!pathsOk) {
        debugPrint(
          '[ReferenceBooksCache] aborting warmUp — category-path prewarm failed; '
          'next warmUp() will retry',
        );
        return;
      }

      _loadedAcronyms = acronyms;
      _isLoaded = true;
      unawaited(
        _official._prepareFuzzyVocabularyIndex().catchError((Object e) {
          debugPrint('[ReferenceBooksCache] Fuzzy vocabulary index failed: $e');
        }),
      );
      debugPrint(
        '[ReferenceBooksCache] Ready with ${BooksCache.instance.books.length} DB books'
        ' + ${_fsPdfBooks.length} FS PDF books',
      );

      final knownFsPdfPaths = FileSystemLibraryProvider.instance.isInitialized
          ? localFsPdfBooks
                .map((entry) => entry.$2.filePath)
                .where((path) => path.isNotEmpty)
                .toSet()
          : null;

      unawaited(
        _prunePersistentPdfOutlineCache(
          generation: myGen,
          knownFilePaths: knownFsPdfPaths,
        ).catchError((Object e) {
          debugPrint('[ReferenceBooksCache] PDF outline prune failed: $e');
        }),
      );

      // Pre-warm PDF outlines in the background — typically 20-40 FS PDFs,
      // each requiring a file open + outline parse on first FindRef hit.
      // Running here (post-swap) keeps `warmUp()`'s returned Future fast,
      // while the throttled parse fills the cache before the user types.
      unawaited(
        prewarmAllPdfOutlines().catchError((Object e) {
          debugPrint('[ReferenceBooksCache] PDF outline pre-warm failed: $e');
        }),
      );
    } catch (e) {
      debugPrint('[ReferenceBooksCache] Warmup failed: $e');
      // לא מסמנים loaded: כשל זמני (למשל DB נעול ביציאה ממצב שינה) יאופשר
      // retry ב-warmUp הבא, במקום קאש ריק שמחזיר "לא נמצא ספר" לכל ה-session.
      if (myGen == _generation) {
        _official.clearTitles();
        _fsPdfBooks.clear();
        _categoryPaths.clear();
        _eraBooks = null;
        _isLoaded = false;
      }
    }
  }

  void clear() {
    _generation++;
    _official.clearTitles();
    _fsPdfBooks.clear();
    _dbPdfTitles.clear();
    _pdfOutlineCache.clear();
    _categoryPaths.clear();
    _eraBooks = null;
    _isLoaded = false;
    _loadedAcronyms = null;
    _loadingFuture = null;
    // Note: We don't clear the shared caches here as they may be used by other components
  }

  // Category-path cache: bookId → category path string of the book's category
  // chain, **excluding** the book itself. e.g. for book "בראשית" (categoryId
  // points to "תורה"), the path is "תנ"ך, תורה" — אורך 2. עבור "משנה תורה,
  // הלכות שבת" (categoryId="ספר זמנים"), הנתיב הוא
  // "הלכה, משנה תורה, ספר זמנים" — אורך 3.
  //
  // הקאש נטען ב-[_prewarmCategoryPaths] לפני שהקאש מסומן כ-loaded (single
  // SQL + O(books) in-memory walk), כדי שדירוג ה-FindRef יוכל לסווג "ספר
  // יסוד" מול "מפרש" סינכרונית בלי race עם ה-warmUp.
  final Map<int, String> _categoryPaths = <int, String>{};

  // הספרים בקבוצות נשמרים בסדר הקטלוג של הדור שממנו נבנו.
  ({
    int booksGeneration,
    int generationsRevision,
    Map<CommentaryEra, List<BookCacheEntry>> buckets,
  })?
  _eraBooks;

  /// גרסה סינכרונית של [getCategoryPathForBook]: מחזירה `null` אם הערך
  /// אינו בקאש (למשל לפני warmUp או עבור ספרים שאינם ב-DB).
  String? getCategoryPathForBookSync(int bookId) {
    if (bookId < 0) return null;
    return _categoryPaths[bookId];
  }

  /// מחזיר את נתיב הקטגוריה עבור ספר לפי מזההו.
  /// הנתיב נבנה בפעם הראשונה בלבד ונשמר בזיכרון.
  Future<String> getCategoryPathForBook(int bookId) async {
    if (bookId < 0) return '';
    if (_categoryPaths.containsKey(bookId)) return _categoryPaths[bookId]!;

    final book = BooksCache.instance.getBookById(bookId);
    if (book == null) {
      _categoryPaths[bookId] = '';
      return '';
    }

    final repository = SqliteDataProvider.instance.repository;
    if (repository == null) {
      _categoryPaths[bookId] = '';
      return '';
    }

    final myGen = _generation;
    final booksGeneration = BooksCache.instance.generation;
    try {
      final path = await BookDatabaseResolver.buildCategoryPath(
        repository,
        book.categoryId,
      );
      if (myGen == _generation &&
          booksGeneration == BooksCache.instance.generation &&
          _categoryPaths[bookId] != path) {
        _categoryPaths[bookId] = path;
        _eraBooks = null;
      }
      return path;
    } catch (e) {
      debugPrint('[ReferenceBooksCache] getCategoryPathForBook error: $e');
      if (myGen == _generation &&
          booksGeneration == BooksCache.instance.generation) {
        _categoryPaths.putIfAbsent(bookId, () => '');
      }
      return '';
    }
  }

  /// בונה ב-pass יחיד את כל ה-categoryPaths מ-`book.categoryId` לעלה.
  /// מיועד לקריאה בתוך ה-warmUp **לפני** סימון הקאש כ-loaded.
  ///
  /// ערכי החזרה:
  ///   `true`  — הצלחה (כולל המקרה של "אין DB"), הקאש מוכן לשימוש.
  ///   `false` — כשל בפועל (חריגה בקריאה לשאילתת DB וכד'). הקורא חייב
  ///             *לא* לסמן את הקאש כ-loaded, כך שה-warmUp הבא ינסה שוב.
  ///   ביטול (myGen != _generation) — `true`. הקורא יבדוק את הדור בעצמו
  ///   ויחזור בלי לסמן loaded; זה לא כשל לוגי אלא בקשת הפסקה.
  Future<bool> _prewarmCategoryPaths(int myGen) async {
    final override = categoriesProviderOverride;
    final repository = SqliteDataProvider.instance.repository;
    if (override == null && repository == null) {
      return true; // אין DB — אין מה לחמם, לא נחשב כשל.
    }

    try {
      final categories = override != null
          ? await override()
          : await repository!.getAllCategories();
      if (myGen != _generation) return true; // ביטול, לא כשל.

      final byId = <int, ({int? parentId, String title})>{
        for (final c in categories)
          c.id: (parentId: c.parentId, title: c.title),
      };

      // Memoization של נתיב לפי categoryId — כל נתיב מחושב פעם אחת.
      final pathByCategoryId = <int, String>{};
      String pathFor(int? categoryId) {
        if (categoryId == null) return '';
        final cached = pathByCategoryId[categoryId];
        if (cached != null) return cached;

        final visited = <int>{};
        final parts = <String>[];
        int? cur = categoryId;
        while (cur != null && visited.add(cur)) {
          final entry = byId[cur];
          if (entry == null) break;
          parts.insert(0, entry.title);
          cur = entry.parentId;
        }
        final path = parts.join(', ');
        pathByCategoryId[categoryId] = path;
        return path;
      }

      const yieldBatch = 1000;
      var processed = 0;
      final booksGeneration = BooksCache.instance.generation;
      final generationsRevision = GenerationCache.instance.revision;
      final paths = <int, String>{};
      final erasByPath = <String, CommentaryEra>{};
      final buckets = <CommentaryEra, List<BookCacheEntry>>{};
      // עותק: הלולאה ממתינה באמצע, ו-books הוא תצוגה חיה של הקאש.
      for (final book in BooksCache.instance.books.toList(growable: false)) {
        final path = pathFor(book.categoryId);
        paths[book.id] = path;
        _addEraBook(buckets, erasByPath, book, path);
        if (++processed % yieldBatch == 0) {
          await Future<void>.delayed(Duration.zero);
          if (myGen != _generation) return true; // ביטול.
        }
      }
      _categoryPaths.addAll(paths);
      _eraBooks = (
        booksGeneration: booksGeneration,
        generationsRevision: generationsRevision,
        buckets: buckets,
      );
      return true;
    } catch (e) {
      debugPrint('[ReferenceBooksCache] _prewarmCategoryPaths failed: $e');
      return false;
    }
  }

  /// Returns outline entries for a file-system PDF, parsed lazily and cached.
  /// Each entry is (normalizedTitle, originalTitle, pageNumber).
  Future<List<(String, String, int)>> getPdfOutlineEntries(
    String filePath,
  ) async {
    return _pdfOutlineCache.putIfAbsent(filePath, () async {
      if (filePath.isEmpty) return const [];

      final fileMetadata = await _readPdfFileMetadata(filePath);
      if (fileMetadata.isMissing) {
        await _deletePersistentPdfOutline(filePath);
        return const [];
      }

      final persistentEntry = await _loadPersistentPdfOutline(filePath);
      if (fileMetadata.metadata == null) {
        if (persistentEntry != null) {
          try {
            final entries = persistentEntry.decodeEntries();
            _touchPersistentPdfOutlineIfStale(persistentEntry);
            return entries;
          } catch (e) {
            debugPrint(
              '[ReferenceBooksCache] Failed to decode cached outline for '
              '$filePath after metadata read failure: $e',
            );
          }
        }

        return pdfOutlineParser(filePath);
      }

      final metadata = fileMetadata.metadata!;
      if (persistentEntry != null) {
        final matchesCurrentFile =
            persistentEntry.fileSize == metadata.fileSize &&
            persistentEntry.lastModified == metadata.lastModified;
        if (matchesCurrentFile) {
          try {
            final entries = persistentEntry.decodeEntries();
            _touchPersistentPdfOutlineIfStale(persistentEntry);
            return entries;
          } catch (e) {
            debugPrint(
              '[ReferenceBooksCache] Failed to decode cached outline for '
              '$filePath: $e',
            );
            await _deletePersistentPdfOutline(filePath);
          }
        } else {
          await _deletePersistentPdfOutline(filePath);
        }
      }

      final entries = await pdfOutlineParser(filePath);
      if (entries.isNotEmpty) {
        await _savePersistentPdfOutline(
          PdfOutlineCacheEntry(
            filePath: filePath,
            fileSize: metadata.fileSize,
            lastModified: metadata.lastModified,
            outlineJson: PdfOutlineCacheEntry.encodeOutlineEntries(entries),
            createdAt: _nowMillis(),
            accessedAt: _nowMillis(),
          ),
        );
      }
      return entries;
    });
  }

  /// Pre-warms the PDF outline cache for all currently-known FS PDF books.
  ///
  /// Runs in bounded batches of [maxConcurrent] files at a time. pdfrx
  /// serializes all PDFium work through a single worker isolate, so a larger
  /// batch only holds more documents in memory and lengthens that queue —
  /// hence the default of 1.
  ///
  /// Idempotent and cheap to re-run: entries already cached are skipped
  /// automatically by [getPdfOutlineEntries]'s `putIfAbsent`.
  ///
  /// Respects [clear] via the generation counter — if the cache is cleared
  /// mid-run, the remaining batches are aborted.
  Future<void> prewarmAllPdfOutlines({int maxConcurrent = 1}) async {
    // ולידציה רצה גם ב-release: ערך לא חיובי יוצר לולאה אינסופית
    // (i += 0), עדיף להיכשל בקול מאשר להקפיא את ה-isolate.
    if (maxConcurrent <= 0) {
      throw ArgumentError.value(maxConcurrent, 'maxConcurrent', 'must be > 0');
    }
    final gen = _generation;
    final paths = _fsPdfBooks
        .map((entry) => entry.$2.filePath)
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    if (paths.isEmpty) return;

    for (var i = 0; i < paths.length; i += maxConcurrent) {
      // הקורא קודם — טאב שממתין לעמוד היעד לא יחכה בתור מאחורי ה-outline.
      await PdfViewerActivity.instance.waitUntilIdle();
      if (gen != _generation) return;
      final end = (i + maxConcurrent < paths.length)
          ? i + maxConcurrent
          : paths.length;
      await Pdfrx.runAsBackgroundWork(
        () => Future.wait([
          for (var j = i; j < end; j++) getPdfOutlineEntries(paths[j]),
        ]),
      );
    }
    debugPrint(
      '[ReferenceBooksCache] PDF outline pre-warm complete '
      '(${paths.length} files)',
    );
  }

  /// בדיקות בלבד — מאפשר למלא את רשימת ה-FS PDFs בלי לעבור דרך
  /// [FileSystemLibraryProvider].
  @visibleForTesting
  void setFsPdfBooksForTesting(List<(String, ReferenceBookHit)> books) {
    _fsPdfBooks
      ..clear()
      ..addAll(books);
  }

  /// בדיקות בלבד — מזריק את הכותרות המנורמלות ונתיבי הקטגוריה ישירות, כדי
  /// לבדוק את [searchByEraAndTopic] בלי warmUp מלא מול DB.
  @visibleForTesting
  void seedForTesting({
    required Map<int, String> normalizedTitles,
    required Map<int, String> categoryPaths,
  }) {
    _official.installTitles(normalizedTitles);
    _dbPdfTitles
      ..clear()
      ..addAll(
        BooksCache.instance.books
            .where((book) => book.fileType == 'pdf')
            .map((book) => book.title),
      );
    _categoryPaths
      ..clear()
      ..addAll(categoryPaths);
    _eraBooks = null;
    final booksByWord = <String, List<int>>{};
    _official.collectFuzzyWords(booksByWord, normalizedTitles.entries);
    _official.installFuzzyVocabulary(booksByWord);
    _loadedAcronyms = AcronymsCache.instance.officialSnapshot;
    _isLoaded = true;
  }

  @visibleForTesting
  Future<void> prepareFuzzyVocabularyIndexForTesting() =>
      _official._prepareFuzzyVocabularyIndex();

  /// בדיקות בלבד — חושף את מצב מטמון ה-outline (filePath → Future של ערכי
  /// outline) כדי לבדוק אילו קבצים נטענו.
  @visibleForTesting
  Map<String, Future<List<(String, String, int)>>>
  get pdfOutlineCacheForTesting => _pdfOutlineCache;

  /// Searches books by title and acronym from memory.
  ///
  /// Input must already be normalized similarly to [_normalizeForMatch], but we
  /// normalize again defensively.
  List<ReferenceBookHit> search(
    String query, {
    int limit = 50,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
  }) {
    if (limit <= 0) return const <ReferenceBookHit>[];
    return searchBatch(
      [query],
      limit: limit,
      allowsBook: allowsBook,
    ).hitsFor(query, limit: limit)!;
  }

  /// בדיקות בלבד: מספר הסריקות של הקטלוג ב-[search]/[searchBatch].
  @visibleForTesting
  static int debugCatalogScans = 0;

  /// [search] לכמה שאילתות בסריקה אחת; [limit] — הגבול הגדול ביותר שיתבקש.
  /// ל-[exactTitles] נבדק רק אם יש ספר גלוי שזו כותרתו (דירוג 0).
  ReferenceBookSearchBatch searchBatch(
    Iterable<String> queries, {
    required int limit,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
    Set<String> exactTitles = const <String>{},
  }) => _official.searchBatch(
    queries,
    limit: limit,
    allowsBook: allowsBook,
    exactTitles: exactTitles,
  );

  /// ספרי ה-PDF שבמערכת הקבצים — מותאמים לפי כותרת בלבד, אחרי ספרי המסד.
  void _matchFsPdfBooks(
    List<_QueryScan> active,
    Set<String>? visibleDbPdfTitles,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
    Set<String> exactTitles,
    Set<String> foundExactTitles,
  ) {
    for (final (t, baseHit) in _fsPdfBooks) {
      if ((visibleDbPdfTitles ?? _dbPdfTitles).contains(baseHit.title)) {
        continue;
      }
      if (allowsBook != null &&
          !allowsBook(baseHit.bookId, baseHit.filePath, baseHit.fileType)) {
        continue;
      }
      if (exactTitles.contains(t)) foundExactTitles.add(t);
      for (final scan in active) {
        final int matchRank;
        if (t == scan.q) {
          matchRank = 0;
        } else if (t.startsWith(scan.q)) {
          matchRank = 1;
        } else if (t.contains(scan.q)) {
          matchRank = 2;
        } else {
          continue;
        }
        scan.add(
          ReferenceBookHit(
            bookId: baseHit.bookId,
            title: baseHit.title,
            normalizedTitle: t,
            filePath: baseHit.filePath,
            fileType: baseHit.fileType,
            matchRank: matchRank,
            isWholeTitlePrefix: matchRank == 1 && t.startsWith('${scan.q} '),
            orderIndex: baseHit.orderIndex,
          ),
        );
      }
    }
  }

  /// מחפש בקטלוג הרשמי ספרים בדור [era] שכל טוקן נושא מתאים לתחילת מילה בכותרתם.
  /// הסיווג משלב שיוך גאונים ממטמון הדורות ונתיבי קטגוריות שכבר נטענו.
  List<ReferenceBookHit> searchByEraAndTopic(
    CommentaryEra era,
    List<String> topicTokens, {
    int limit = 200,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
  }) {
    if (topicTokens.isEmpty) return const <ReferenceBookHit>[];

    final hits = <ReferenceBookHit>[];
    for (final book in _eraBuckets()[era] ?? const <BookCacheEntry>[]) {
      if (allowsBook != null &&
          !allowsBook(book.id, book.filePath ?? '', book.fileType)) {
        continue;
      }
      final t = _official._normalizedTitles[book.id] ?? '';
      if (t.isEmpty) continue;
      final titleTokens = _official._titleTokens[book.id]!;
      final matches = topicTokens.every(
        (qt) => titleTokens.any((w) => w.startsWith(qt)),
      );
      if (!matches) continue;

      hits.add(
        ReferenceBookHit(
          bookId: book.id,
          title: book.title,
          normalizedTitle: t,
          filePath: book.filePath ?? '',
          fileType: book.fileType,
          matchRank: 0,
          orderIndex: book.orderIndex,
          titleTokens: titleTokens,
        ),
      );
      if (hits.length >= limit) break;
    }
    return hits;
  }

  Map<CommentaryEra, List<BookCacheEntry>> _eraBuckets() {
    final books = BooksCache.instance;
    final revision = GenerationCache.instance.revision;
    final cached = _eraBooks;
    if (cached != null &&
        cached.booksGeneration == books.generation &&
        cached.generationsRevision == revision) {
      return cached.buckets;
    }

    final erasByPath = <String, CommentaryEra>{};
    final buckets = <CommentaryEra, List<BookCacheEntry>>{};
    for (final book in books.books) {
      _addEraBook(buckets, erasByPath, book, _categoryPaths[book.id] ?? '');
    }
    _eraBooks = (
      booksGeneration: books.generation,
      generationsRevision: revision,
      buckets: buckets,
    );
    return buckets;
  }

  static void _addEraBook(
    Map<CommentaryEra, List<BookCacheEntry>> buckets,
    Map<String, CommentaryEra> erasByPath,
    BookCacheEntry book,
    String path,
  ) {
    // ספרים ששויכו לגאונים עשויים עדיין לשבת בתיקיית ראשונים.
    if (GenerationCache.instance.getOrderForBook(
          book.id,
          BookSource.official,
        ) ==
        CommentaryEra.geonim.order) {
      (buckets[CommentaryEra.geonim] ??= []).add(book);
      return;
    }
    if (path.isEmpty) return;
    final era = erasByPath.putIfAbsent(path, () => eraFromCategoryPath(path));
    (buckets[era] ??= []).add(book);
  }

  /// מסווג ספר לדור לפי segment בנתיב: גאונים/ראשונים/אחרונים/מחברי זמננו.
  /// ספרי-יסוד וקורפוס מקור
  /// (תנ"ך/תלמוד) אינם מתויגים כך ולכן מוחזרים כ-[CommentaryEra.other].
  static CommentaryEra eraFromCategoryPath(String path) {
    final parts = path.split(', ');
    if (parts.contains('גאונים')) return CommentaryEra.geonim;
    if (parts.contains('ראשונים')) return CommentaryEra.rishonim;
    if (parts.contains('אחרונים')) return CommentaryEra.acharonim;
    if (parts.contains('מחברי זמננו')) return CommentaryEra.modern;
    return CommentaryEra.other;
  }

  /// האם [acronym] הוא ראש-התיבות [q] בתוספת מילים שכולן מכותרת הספר.
  /// כך "רמב"ם תפילה" מזהה במלואו את "משנה תורה, הלכות תפילה וברכת כהנים"
  /// (ההמשך "וברכת כהנים" הוא כותרת), בעוד "טור חושן" אינו מזהה את "טור"
  /// ("משפט" אינה בכותרת — היא כותרת פנימית שצריכה חיפוש TOC).
  ///
  /// [titleTokens] חייב לבוא מ-[titleMatchTokens]: ראשי-תיבות ב-DB נכתבים
  /// לעתים בלי אות-החיבור שבכותרת ("ראב"ד ... ברכת כהנים" מול "וברכת כהנים"),
  /// והתאמה מדויקת הייתה מחמיצה אותם.
  static bool _acronymTailIsTitleWords(
    String acronym,
    String q,
    Set<String> titleTokens,
  ) {
    final qTokens = q.split(' ');
    final aTokens = acronym.split(' ');
    if (aTokens.length <= qTokens.length) return false;
    // התאמת התחילית חייבת להיות במילים שלמות — "רמבם תפילה" אינו תחילית-טוקנים
    // של "רמבם תפילות ראש השנה".
    for (var i = 0; i < qTokens.length; i++) {
      if (aTokens[i] != qTokens[i]) return false;
    }
    return aTokens.skip(qTokens.length).every(titleTokens.contains);
  }

  /// האם [q] הוא [acronym] שמילתו האחרונה נקטעה ("רשבא עירו" ל"רשבא עירובין"),
  /// והמילה המושלמת וכל ההמשך מכותרת הספר. מספר עברי אינו קטוע.
  static bool _acronymCompletesLastWord(
    String acronym,
    String q,
    Set<String> titleTokens,
  ) {
    final qTokens = q.split(' ');
    final aTokens = acronym.split(' ');
    final n = qTokens.length;
    if (n < 2 || aTokens.length < n) return false;
    final last = qTokens.last;
    if (last.length < 2 || isHebrewNumeral(last)) return false;
    for (var i = 0; i < n - 1; i++) {
      if (aTokens[i] != qTokens[i]) return false;
    }
    return aTokens[n - 1].startsWith(last) &&
        aTokens.skip(n - 1).every(titleTokens.contains);
  }

  /// דירוג ההתאמה המקורבת — מתחת לכל ההתאמות המילוליות (0–5).
  /// חשוף כי `findRefs` צריך להבחין בו: התאמה מקורבת מצטרפת כמשנית בלבד.
  static const int fuzzyMatchRank = 6;

  /// בונה את מסננת אוצר-המילים בפרוסות. `false` = בוטל (דור התחלף), ואז
  /// הקורא חייב לא לסמן את הקאש כ-loaded. בסביבות 140ms על ספרייה מלאה —
  /// רצף כזה על ה-isolate של ה-UI היה מקפיא פריימים.
  Future<bool> _prewarmFuzzyVocabulary(
    Map<int, String> normalizedTitles,
    int myGen,
  ) async {
    final entries = normalizedTitles.entries.toList(growable: false);
    final booksByWord = <String, List<int>>{};
    const batch = 500;

    for (var i = 0; i < entries.length; i += batch) {
      final end = i + batch < entries.length ? i + batch : entries.length;
      _official.collectFuzzyWords(booksByWord, entries.getRange(i, end));
      await Future<void>.delayed(Duration.zero);
      if (myGen != _generation) return false;
    }

    _official.installFuzzyVocabulary(booksByWord);
    return true;
  }

  static String _normalizeForMatch(String input) =>
      normalizeForFindRefMatch(input);

  Future<_PdfFileMetadataReadResult> _readPdfFileMetadata(
    String filePath,
  ) async {
    final override = pdfFileMetadataProviderOverride;
    if (override != null) {
      try {
        final metadata = await override(filePath);
        return metadata == null
            ? const _PdfFileMetadataReadResult.missing()
            : _PdfFileMetadataReadResult.available(metadata);
      } catch (e) {
        debugPrint(
          '[ReferenceBooksCache] Failed to read PDF file metadata for '
          '$filePath via override: $e',
        );
        return const _PdfFileMetadataReadResult.unavailable();
      }
    }

    try {
      final stat = await File(filePath).stat();
      if (stat.type == FileSystemEntityType.notFound) {
        return const _PdfFileMetadataReadResult.missing();
      }
      return _PdfFileMetadataReadResult.available((
        fileSize: stat.size,
        lastModified: stat.modified.millisecondsSinceEpoch,
      ));
    } catch (e) {
      debugPrint(
        '[ReferenceBooksCache] Failed to read PDF file metadata for '
        '$filePath: $e',
      );
      return const _PdfFileMetadataReadResult.unavailable();
    }
  }

  /// מחזיר את ה-repository הכתיב למטמון ה-outline. ברירת המחדל היא
  /// [CacheDatabaseHolder] (קובץ `cache.db` נפרד וכתיב) ולא `seforim.db`,
  /// כדי ש-`seforim.db` יוכל להיפתח read-only. בבדיקות ניתן לדרוס דרך
  /// [pdfOutlineCacheRepositoryOverride].
  Future<SeforimRepository?> _resolvePdfOutlineRepository() async {
    final override = pdfOutlineCacheRepositoryOverride;
    if (override != null) return override;

    try {
      return await CacheDatabaseHolder.instance.repository;
    } catch (e) {
      debugPrint(
        '[ReferenceBooksCache] Failed to open cache.db for PDF outline '
        'persistence: $e',
      );
      return null;
    }
  }

  int _nowMillis() => (nowProviderOverride ?? _defaultNowMillis).call();

  static int _defaultNowMillis() => DateTime.now().millisecondsSinceEpoch;

  Future<PdfOutlineCacheEntry?> _loadPersistentPdfOutline(
    String filePath,
  ) async {
    final repository = await _resolvePdfOutlineRepository();
    if (repository == null) return null;

    try {
      return await repository.getPdfOutlineCacheEntry(filePath);
    } catch (e) {
      debugPrint(
        '[ReferenceBooksCache] Failed to load PDF outline cache for '
        '$filePath: $e',
      );
      return null;
    }
  }

  Future<void> _savePersistentPdfOutline(PdfOutlineCacheEntry entry) async {
    final repository = await _resolvePdfOutlineRepository();
    if (repository == null) return;

    try {
      await repository.upsertPdfOutlineCacheEntry(entry);
    } catch (e) {
      debugPrint(
        '[ReferenceBooksCache] Failed to persist PDF outline cache for '
        '${entry.filePath}: $e',
      );
    }
  }

  void _touchPersistentPdfOutlineIfStale(PdfOutlineCacheEntry entry) {
    final age = _nowMillis() - entry.accessedAt;
    if (age < _persistentPdfOutlineTouchAge.inMilliseconds) return;
    final filePath = entry.filePath;
    unawaited(
      _touchPersistentPdfOutline(filePath).catchError((e) {
        debugPrint(
          '[ReferenceBooksCache] Failed to touch PDF outline cache '
          'for $filePath: $e',
        );
      }),
    );
  }

  Future<void> _touchPersistentPdfOutline(String filePath) async {
    final repository = await _resolvePdfOutlineRepository();
    if (repository == null) return;

    try {
      await repository.touchPdfOutlineCacheEntry(filePath, _nowMillis());
    } catch (e) {
      debugPrint(
        '[ReferenceBooksCache] Failed to touch persisted PDF outline cache '
        'for $filePath: $e',
      );
    }
  }

  Future<void> _deletePersistentPdfOutline(String filePath) async {
    final repository = await _resolvePdfOutlineRepository();
    if (repository == null) return;

    try {
      await repository.deletePdfOutlineCacheEntry(filePath);
    } catch (e) {
      debugPrint(
        '[ReferenceBooksCache] Failed to delete persisted PDF outline cache '
        'for $filePath: $e',
      );
    }
  }

  Future<void> _prunePersistentPdfOutlineCache({
    required int generation,
    Set<String>? knownFilePaths,
    Duration ttl = _persistentPdfOutlineCacheTtl,
  }) async {
    final repository = await _resolvePdfOutlineRepository();
    if (repository == null) return;

    final cutoffMillis = _nowMillis() - ttl.inMilliseconds;
    await repository.prunePdfOutlineCacheAccessedBefore(cutoffMillis);
    if (generation != _generation) return;

    if (knownFilePaths != null) {
      await repository.prunePdfOutlineCacheExceptFilePaths(knownFilePaths);
    }
  }

  @visibleForTesting
  Future<void> prunePersistentPdfOutlineCacheForTesting({
    required Set<String>? knownFilePaths,
    Duration ttl = _persistentPdfOutlineCacheTtl,
  }) {
    return _prunePersistentPdfOutlineCache(
      generation: _generation,
      knownFilePaths: knownFilePaths,
      ttl: ttl,
    );
  }

  static Future<List<(String, String, int)>> _parsePdfOutlineEntries(
    String filePath,
  ) async {
    PdfDocument? doc;
    try {
      // progressive: בלעדיו pdfium מפענח כל עמוד לפני ה-outline (שניות בסריקה).
      doc = await PdfDocument.openFile(filePath, useProgressiveLoading: true);
      final outline = await doc.loadOutline();
      final entries = <(String, String, int)>[];
      _collectOutlineEntries(outline, entries, maxDepth: 2, currentDepth: 0);
      debugPrint(
        '[ReferenceBooksCache] Parsed ${entries.length} outline entries for $filePath',
      );
      return entries;
    } catch (e) {
      debugPrint(
        '[ReferenceBooksCache] Failed to parse outline for $filePath: $e',
      );
      return const [];
    } finally {
      // סגירת המסמך משחררת את ה-pdfrx worker. בלי זה הוא נשאר פתוח עד GC
      // ומציף את ה-worker היחיד (פוגע בפעולות pdfrx אחרות כמו תצוגת הדפסה).
      await doc?.dispose();
    }
  }

  static void _collectOutlineEntries(
    List<PdfOutlineNode> nodes,
    List<(String, String, int)> out, {
    required int maxDepth,
    required int currentDepth,
  }) {
    if (currentDepth >= maxDepth) return;
    for (final node in nodes) {
      final page = node.dest?.pageNumber;
      if (page != null && node.title.isNotEmpty) {
        out.add((_normalizeForMatch(node.title), node.title, page));
      }
      _collectOutlineEntries(
        node.children,
        out,
        maxDepth: maxDepth,
        currentDepth: currentDepth + 1,
      );
    }
  }
}

/// הספרים שמעבר לקטלוג ([ReferenceBooksCache._matchFsPdfBooks]): נסרקים אחרי
/// ספרי הקטלוג, לתוך אותן שאילתות.
typedef _ExtraBooksMatcher = void Function(
  List<_QueryScan> active,
  Set<String>? visibleDbPdfTitles,
  bool Function(int bookId, String filePath, String fileType)? allowsBook,
  Set<String> exactTitles,
  Set<String> foundExactTitles,
);

typedef _AcronymForms = ({
  List<String> direct,
  List<String> relaxed,
  List<String> tractate,
});

/// מנוע ההתאמה של שמות ספרים לשאילתת איתור: כותרת (זהה/תחילית/מכילה),
/// ראשי-תיבות והתאמה מקורבת. אותו מנוע משרת את הקטלוג הרשמי ואת המסדים המשניים.
class BookTitleIndex {
  /// אינדקס של רשימת ספרים קבועה (מסד משני). [normalizedTitles] — אחרי
  /// [normalizeForFindRefMatch]; [acronymsOf] — מונחים מנורמלים.
  BookTitleIndex({
    required List<BookCacheEntry> books,
    required Map<int, String> normalizedTitles,
    List<String>? Function(int bookId)? acronymsOf,
    BookAliasRules aliasRules = BookAliasRules.empty,
  }) : _books = (() => books),
       _acronymsOf = acronymsOf ?? _noAcronyms,
       _aliasRules = (() => aliasRules),
       _acronymCandidates = _noAcronymFilter,
       _onCatalogScan = null,
       _isMishnahTractate = null,
       _extraBooks = null {
    installTitles(normalizedTitles);
    final booksByWord = <String, List<int>>{};
    collectFuzzyWords(booksByWord, normalizedTitles.entries);
    installFuzzyVocabulary(booksByWord);
  }

  BookTitleIndex._official(
    this._onCatalogScan,
    this._extraBooks,
    this._isMishnahTractate,
  ) : _books = (() => BooksCache.instance.books),
      _acronymsOf = AcronymsCache.instance.getAcronymsForBook,
      _aliasRules = (() => AcronymsCache.instance.aliasRules),
      _acronymCandidates = AcronymsCache.instance.candidatesFor;

  final Iterable<BookCacheEntry> Function() _books;
  final List<String>? Function(int bookId) _acronymsOf;
  final BookAliasRules Function() _aliasRules;

  /// `null` = אין צמצום, כל ספר נבדק מול כינוייו (ראו [AcronymsCache.candidatesFor]).
  final AcronymCandidateBooks? Function(String normalizedQuery)
  _acronymCandidates;
  final void Function()? _onCatalogScan;
  final _ExtraBooksMatcher? _extraBooks;
  final bool Function(BookCacheEntry)? _isMishnahTractate;

  static List<String>? _noAcronyms(int bookId) => null;
  static AcronymCandidateBooks? _noAcronymFilter(String normalizedQuery) =>
      null;

  final Map<int, String> _normalizedTitles = <int, String>{};

  /// טוקני הכותרת המנורמלת לכל ספר — מחושבים פעם אחת עם הכותרות, ועוברים
  /// ל-[ReferenceBookHit] כדי שהצרכנים לא יפצלו מחדש בכל הקלדה.
  final Map<int, List<String>> _titleTokens = <int, List<String>>{};

  /// הכותרות ב-[bookNameMatchForm]; ההחלטה אם יש התאמה נעשית בהן.
  final Map<int, String> _matchTitles = <int, String>{};

  /// [titleMatchTokens] של [_matchTitles], בעצלתיים — רק מעטים מגיעים למסלול שצריך אותם.
  final Map<int, Set<String>> _matchTitleTokens = <int, Set<String>>{};

  /// כינויי הספר ב-[bookNameAcronymForm], לפי אותו סדר. נבנים מחדש כשהקאש נטען מחדש.
  final _matchAcronyms = <int, (List<String>, _AcronymForms)>{};

  /// [bookAliasesOf] לספרים שיש להם כינוי נגזר, לפי זהות הרשימה המילולית.
  final _aliasLists = <int, (List<String>?, List<String>?)>{};

  /// כל כינויי הספר — המילוליים ואחריהם הנגזרים מכותרתו.
  List<String>? _aliasesOf(int bookId) {
    final literal = _acronymsOf(bookId);
    if (!_derivedAliasIndex.acronymsByBookId.containsKey(bookId)) {
      return literal;
    }
    final cached = _aliasLists[bookId];
    if (cached != null && identical(cached.$1, literal)) return cached.$2;
    final all = bookAliasesOf(
      literal,
      _normalizedTitles[bookId] ?? '',
      BookAliasRules.empty,
      derived: _derivedAliasIndex.acronymsByBookId[bookId],
    );
    _aliasLists[bookId] = (literal, all);
    return all;
  }

  /// כינויים נגזרים בלבד, ואינדקס הביגרמים שלהם — בעצלתיים, פעם אחת לכל טעינה.
  AcronymCacheData? _derivedAliases;
  AcronymCacheData get _derivedAliasIndex => _derivedAliases ??=
      _buildDerivedAliasIndex(_normalizedTitles, _acronymsOf, _aliasRules());

  /// מונה [installTitles], לזיהוי כותרות שהוחלפו בזמן בנייה ב-isolate.
  int _titlesGeneration = 0;

  /// בונה את [_derivedAliasIndex] ב-isolate: בספרייה מלאה זו עבודה של מאות
  /// מילישניות, שעל ה-isolate של ה-UI הייתה מקפיאה פריימים.
  Future<void> prewarmDerivedAliases() async {
    final rules = _aliasRules();
    if (_derivedAliases != null || rules.isEmpty) return;
    final generation = _titlesGeneration;
    final titles = Map.of(_normalizedTitles);
    final literals = {
      for (final id in titles.keys) id: ?_acronymsOf(id),
    };
    final data = await Isolate.run(
      () => _buildDerivedAliasIndex(titles, (id) => literals[id], rules),
    );
    if (generation == _titlesGeneration) _derivedAliases ??= data;
  }

  static AcronymCacheData _buildDerivedAliasIndex(
    Map<int, String> titles,
    List<String>? Function(int bookId) literalOf,
    BookAliasRules rules,
  ) {
    final aliases = derivedBookAliasesOfCatalog(titles, literalOf, rules);
    return AcronymCacheData(
      acronymsByBookId: aliases,
      bookIdsByBigram: buildBookAliasBigrams(aliases),
      rowCount: aliases.length,
    );
  }

  /// הכותרת עצמה כשמושמטות ממנה מילות קישור ([bookNameAcronymForm],
  /// [bookNameTractateAcronymForm]) — כינוי בכללים לכל ספר, גם בלי טבלת כינויים.
  /// רק לכותרות שיש בהן מילת קישור, עם אינדקס ביגרמים כמו לכינויים.
  _TitleAliasIndex? _titleAliases;
  _TitleAliasIndex get _titleAliasIndex => _titleAliases ??= () {
    final forms = <int, ({String relaxed, String tractate})>{};
    for (final MapEntry(key: id, value: mt) in _matchTitles.entries) {
      final relaxed = bookNameAcronymForm(mt);
      final tractate = bookNameTractateAcronymForm(relaxed);
      if (relaxed != bookNameSpellingForm(mt) || tractate != relaxed) {
        forms[id] = (relaxed: relaxed, tractate: tractate);
      }
    }
    final terms = {
      for (final MapEntry(key: id, value: f) in forms.entries)
        id: [f.relaxed, if (f.tractate != f.relaxed) f.tractate],
    };
    final byRelaxed = <String, List<int>>{};
    final byTractate = <String, List<int>>{};
    for (final MapEntry(key: id, value: f) in forms.entries) {
      (byRelaxed[f.relaxed] ??= []).add(id);
      (byTractate[f.tractate] ??= []).add(id);
    }
    return (
      forms: forms,
      byRelaxed: byRelaxed,
      byTractate: byTractate,
      index: AcronymCacheData(
        acronymsByBookId: terms,
        bookIdsByBigram: buildBookAliasBigrams(terms),
        rowCount: forms.length,
      ),
    );
  }();

  /// כל המילים השונות שבכותרות ובכינויים, ומזהי הספרים לכל מילה. הספרייה
  /// כולה מכילה ~6,900 מילים שונות בלבד, ולכן ההתאמה המקורבת רצה עליהן פעם
  /// אחת לכל מילת שאילתה במקום על ~190,000 המילים שבספרים.
  List<String> _fuzzyVocabulary = const [];
  final List<Iterable<int>> _fuzzyVocabularyBooks = <Iterable<int>>[];
  _FuzzyVocabularyIndex? _fuzzyVocabularyIndex;
  final Map<String, Set<int>> _exactShortWordBooks = <String, Set<int>>{};

  /// מטמון חסום של המסננת לפי מילת שאילתה: `findRefs` קורא ל-[search] עד
  /// ארבע פעמים על אותה שאילתה, וההקלדה הבאה חוזרת על כל המילים חוץ מהאחרונה.
  final Map<String, Set<int>> _fuzzyWordCandidates = <String, Set<int>>{};
  static const int _fuzzyWordCandidatesLimit = 128;

  /// [titleTokens] ו-[matchTitles] — תוצאות מחושבות מראש של [titles] (מהלולאה
  /// עם ה-yield בטעינה); בלעדיהן הן מחושבות כאן, בבלוק סינכרוני אחד.
  void installTitles(
    Map<int, String> titles, {
    Map<int, List<String>>? titleTokens,
    Map<int, String>? matchTitles,
  }) {
    _normalizedTitles
      ..clear()
      ..addAll(titles);
    _titleTokens
      ..clear()
      ..addAll(
        titleTokens ??
            {
              for (final entry in titles.entries)
                entry.key: _splitTitleTokens(entry.value),
            },
      );
    _matchTitles
      ..clear()
      ..addAll(
        matchTitles ??
            {
              for (final entry in titles.entries)
                entry.key: bookNameMatchForm(entry.value),
            },
      );
    _matchTitleTokens.clear();
    _matchAcronyms.clear();
    _aliasLists.clear();
    _derivedAliases = null;
    _titlesGeneration++;
    _titleAliases = null;
  }

  void clearTitles() {
    installTitles(const {});
    installFuzzyVocabulary(const {});
  }

  List<ReferenceBookHit> search(
    String query, {
    int limit = 50,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
  }) {
    if (limit <= 0) return const <ReferenceBookHit>[];
    return searchBatch(
      [query],
      limit: limit,
      allowsBook: allowsBook,
    ).hitsFor(query, limit: limit)!;
  }

  /// כל שאילתה נענית כמו ב-[search]; [limit] — הגבול הגדול ביותר שיתבקש.
  /// ל-[exactTitles] נבדק רק אם יש ספר גלוי שזו כותרתו (דירוג 0).
  ReferenceBookSearchBatch searchBatch(
    Iterable<String> queries, {
    required int limit,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
    Set<String> exactTitles = const <String>{},
  }) {
    final scanByRaw = <String, _QueryScan?>{};
    final scans = <String, _QueryScan>{};
    for (final raw in queries) {
      if (scanByRaw.containsKey(raw)) continue;
      final q = normalizeForFindRefMatch(raw);
      scanByRaw[raw] = q.isEmpty
          ? null
          : scans.putIfAbsent(q, () {
              final words = q.split(' ');
              final mq = bookNameMatchForm(q);
              final spelling = bookNameSpellingForm(q);
              final direct = [spelling, if (mq != spelling) mq];
              final sq = bookNameAcronymForm(q);
              final amq = bookNameAcronymForm(mq);
              final aq = sq == spelling && amq == mq
                  ? direct
                  : [sq, if (amq != sq) amq];
              final tractate = aq.any((form) => form.contains(' מסכת '))
                  ? aq.map(bookNameTractateAcronymForm).toSet().toList()
                  : aq;
              return _QueryScan(
                q,
                mq,
                (direct: direct, relaxed: aq, tractate: tractate),
                words,
                // מסננת הביגרמים חוסכת את המעבר על כינויי כל הספרים — כינוי מתאים מכיל כל
                // ביגרם של השאילתה: אין השמטת ה"א, והשמטת מילה שלמה אינה יוצרת ביגרם חדש.
                [
                  for (final form in direct) _acronymCandidates(form),
                  for (final form in aq)
                    if (!direct.contains(form)) _acronymCandidates(form),
                  for (final form in tractate)
                    if (!direct.contains(form) && !aq.contains(form))
                      _acronymCandidates(form),
                  // הכינויים הנגזרים, באינדקס משלהם; מועמדים ריקים אינם נבדקים.
                  if (_derivedAliasIndex.acronymsByBookId.isNotEmpty)
                    for (final form in {...direct, ...aq, ...tractate})
                      if (_derivedAliasIndex.candidatesFor(form) case final c
                          when c == null || c.length > 0)
                        c,
                ],
                // בלעדיה כל שאילתה הייתה מריצה מרחק-עריכה על כל ספר.
                _fuzzyCandidateBooks(words),
              );
            });
    }
    final foundExactTitles = <String>{};
    if (scans.isEmpty && exactTitles.isEmpty) {
      return ReferenceBookSearchBatch._(
        scanByRaw,
        exactTitles,
        foundExactTitles,
      );
    }
    _onCatalogScan?.call();

    // שאילתה שמכילה שאילתה קצרה ממנה ("ברכות ב" ⊃ "ברכות") נבדקת רק בספרים
    // שהקצרה לא נפסלה בהם — הקצרות קודמות, והאב הוא הארוך שבהן.
    final active = scans.values.toList(growable: false)
      ..sort((a, b) => a.q.length.compareTo(b.q.length));
    final parentOf = List<int>.filled(active.length, -1);
    for (var i = 0; i < active.length; i++) {
      for (var j = 0; j < i; j++) {
        if (active[i].canPruneBy(active[j])) {
          parentOf[i] = j;
        }
      }
    }
    final isParent = List<bool>.filled(active.length, false);
    for (final parent in parentOf) {
      if (parent >= 0) isParent[parent] = true;
    }
    for (var i = 0; i < active.length; i++) {
      final scan = active[i];
      scan.titleAliasMatches = _titleAliasMatches(
        scan.acronymQueries.relaxed,
        scan.acronymQueries.tractate,
        withContains: isParent[i],
      );
    }
    final masks = List<int>.filled(active.length, 0);

    final visibleDbPdfTitles = allowsBook == null ? null : <String>{};
    for (final book in _books()) {
      if (allowsBook != null &&
          !allowsBook(book.id, book.filePath ?? '', book.fileType)) {
        continue;
      }
      final t = _normalizedTitles[book.id] ?? '';
      if (t.isEmpty) continue;
      if (book.fileType == 'pdf') visibleDbPdfTitles?.add(book.title);
      if (exactTitles.contains(t)) foundExactTitles.add(t);
      for (var i = 0; i < active.length; i++) {
        final parent = parentOf[i];
        masks[i] = _matchBook(
          active[i],
          book,
          t,
          parent < 0 ? _mayMatchAll : masks[parent],
        );
      }
    }

    _extraBooks?.call(
      active,
      visibleDbPdfTitles,
      allowsBook,
      exactTitles,
      foundExactTitles,
    );

    for (final scan in active) {
      scan.select(limit);
    }
    return ReferenceBookSearchBatch._(scanByRaw, exactTitles, foundExactTitles);
  }

  /// הספרים שכותרתם בלי מילות קישור מכילה את צורות השאילתה [relaxed] /
  /// [tractate], עם [_titleAliasEqual] / [_titleAliasTractateEqual] כשהיא שווה
  /// להן. נבדקים רק מועמדי הביגרמים, פעם אחת לשאילתה.
  /// [withContains] — רק לשאילתה שמשמשת אב לשאילתה ארוכה ממנה בסריקה, שצריכה
  /// לדעת אם הכותרת עוד עלולה להתאים לה; אחרת רק שוויון, בחיפוש במפה.
  Map<int, int> _titleAliasMatches(
    List<String> relaxed,
    List<String> tractate, {
    required bool withContains,
  }) {
    final titles = _titleAliasIndex;
    if (titles.forms.isEmpty) return const {};
    final out = <int, int>{};
    if (!withContains) {
      for (final query in relaxed) {
        for (final id in titles.byRelaxed[query] ?? const <int>[]) {
          out[id] = _titleAliasContains | _titleAliasEqual;
        }
      }
      for (final query in tractate) {
        for (final id in titles.byTractate[query] ?? const <int>[]) {
          out[id] = (out[id] ?? _titleAliasContains) | _titleAliasTractateEqual;
        }
      }
      return out;
    }
    void check(List<String> queries, bool isTractate) {
      for (final query in queries) {
        final ids =
            titles.index.candidatesFor(query)?.bookIds ?? titles.forms.keys;
        for (final id in ids) {
          final forms = titles.forms[id]!;
          final form = isTractate ? forms.tractate : forms.relaxed;
          if (!form.contains(query)) continue;
          var bits = (out[id] ?? 0) | _titleAliasContains;
          if (form == query) {
            bits |= isTractate ? _titleAliasTractateEqual : _titleAliasEqual;
          }
          out[id] = bits;
        }
      }
    }

    check(relaxed, false);
    check(tractate, true);
    return out;
  }

  static const int _titleAliasContains = 1;
  static const int _titleAliasEqual = 2;
  static const int _titleAliasTractateEqual = 4;

  /// מה שנשאר אפשרי בספר אחרי בדיקת שאילתה — מסנן את השאילתות שמכילות אותה.
  static const int _titleMay = 1;
  static const int _acronymMay = 2;
  static const int _mayMatchAll = _titleMay | _acronymMay;

  /// מוסיף את התאמת [book] ל-[scan], ומחזיר מה עוד אפשרי בו לשאילתה ארוכה
  /// יותר שמכילה את `scan.q`. [parentMask] — אותו דבר, לשאילתה הקצרה שבתוכה.
  int _matchBook(
    _QueryScan scan,
    BookCacheEntry book,
    String t,
    int parentMask,
  ) {
    final q = scan.mq;
    final mt = _matchTitles[book.id] ?? bookNameMatchForm(t);
    int? matchRank;
    String? matchedTerm;
    var tailIsTitleWords = false;
    var lastWordTruncated = false;
    var exactAlias = false;
    ({String term, bool derived})? connectorAlias;
    ({String term, bool derived})? tractateAlias;
    _ExactAcronymMatch? titleAliasMatch;
    var mask = 0;

    if (parentMask & _titleMay != 0) {
      if (mt == q) {
        matchRank = 0;
      } else if (mt.startsWith(q)) {
        matchRank = 1;
      } else if (mt.contains(q)) {
        matchRank = 2;
      }
    }
    if (matchRank != null) {
      // ענף הכינויים לא נבדק — אין מידע שמותר לפסול בו.
      mask = _mayMatchAll;
      if (matchRank > 0 && scan.mayHaveAcronymMatch(book.id)) {
        titleAliasMatch = _exactAcronymMatch(book.id, scan.acronymQueries);
        exactAlias = titleAliasMatch == _ExactAcronymMatch.direct;
      }
    } else if (parentMask & _acronymMay != 0 &&
        scan.mayHaveAcronymMatch(book.id)) {
      // התאמת ראשי תיבות — המונחים כבר מנורמלים בעת טעינת הקאש.
      final normalizedAcronyms = _aliasesOf(book.id);
      if (normalizedAcronyms != null) {
        final matchAcronyms = _matchAcronymsFor(book.id, normalizedAcronyms);
        final literalCount = _acronymsOf(book.id)?.length ?? 0;
        // עצל: רק התאמת-תחילית של ראשי-תיבות צריכה את טוקני הכותרת.
        Set<String>? titleTokens;
        final queries = scan.acronymQueries;
        for (var i = 0; i < normalizedAcronyms.length; i++) {
          final a = normalizedAcronyms[i];
          final direct = matchAcronyms.direct[i];
          final relaxed = matchAcronyms.relaxed[i];
          final tractate = matchAcronyms.tractate[i];
          if (queries.direct.contains(direct)) {
            // כינוי נגזר שווה לשאילתה — גיבוי כמו השמטת מילת קישור: כינוי
            // מילולי או כותרת מדויקת של ספר אחר קודמים לו.
            if (i >= literalCount) {
              connectorAlias ??= (term: a, derived: true);
              mask = _acronymMay;
              continue;
            }
            matchRank = 3;
            matchedTerm = a;
            connectorAlias = null;
            tractateAlias = null;
            break;
          }
          if (relaxed != direct ||
              !identical(queries.direct, queries.relaxed)) {
            // בן יכול להתאים בדיוק אחרי השמטת מילה גם כשהאב הוא רק תחילית.
            if (queries.relaxed.any(relaxed.contains)) mask = _acronymMay;
            if (queries.relaxed.contains(relaxed)) {
              connectorAlias ??= (term: a, derived: i >= literalCount);
            }
          }
          if (connectorAlias == null &&
              (tractate != relaxed ||
                  !identical(queries.relaxed, queries.tractate))) {
            if (queries.tractate.any(tractate.contains)) mask = _acronymMay;
            if (queries.tractate.contains(tractate)) {
              tractateAlias ??= (term: a, derived: i >= literalCount);
            }
          }
          final aq = queries.direct.firstWhereOrNull(direct.startsWith);
          if (aq != null) {
            titleTokens ??= _matchTitleTokens[book.id] ??= titleMatchTokensOf(
              _splitTitleTokens(mt),
            );
            // הכותרת בצורת ההשוואה, ולכן גם הזנב — ה"א שבכינוי אינה מבדילה כאן.
            final acronymForm = bookNameMatchForm(direct);
            final queryForm = bookNameMatchForm(aq);
            final wholeWordsTail = ReferenceBooksCache._acronymTailIsTitleWords(
              acronymForm,
              queryForm,
              titleTokens,
            );
            final truncated =
                !wholeWordsTail &&
                ReferenceBooksCache._acronymCompletesLastWord(
                  acronymForm,
                  queryForm,
                  titleTokens,
                );
            final tailIsTitle = wholeWordsTail || truncated;
            // דירוג טוב יותר גובר על קודמיו — אחרת מונח "contains" (5) שנסרק
            // קודם היה מקבע 5 ומונע מהתאמת-התחילית הזו לדרג 4.
            if (matchRank == null ||
                matchRank > 4 ||
                (tailIsTitle && !tailIsTitleWords) ||
                (wholeWordsTail && lastWordTruncated)) {
              matchRank = 4;
              matchedTerm = a;
              tailIsTitleWords = tailIsTitle;
              lastWordTruncated = truncated;
            }
          } else if (queries.direct.any(direct.contains)) {
            // הכלה בכינוי נגזר מספיקה לצמצום החיפוש, אבל לא להחזרת הספר.
            mask = _acronymMay;
            if (matchRank == null && i < literalCount) {
              matchRank = 5;
              matchedTerm = a;
            }
          }
        }
      }
      if (matchRank != null) mask = _acronymMay;
    }

    // הכותרת בלי מילות קישור היא כינוי בכללים ("רשבא בבא קמא" ל"רשבא על בבא
    // קמא"), באותה שכבת גיבוי של כינוי בלי מילת קישור.
    var titleConnectorAlias = false;
    var titleTractateAlias = false;
    final titleAlias =
        scan.titleAliasMatches.isEmpty ||
            matchRank == 0 ||
            parentMask & _acronymMay == 0
        ? null
        : scan.titleAliasMatches[book.id];
    if (titleAlias != null) {
      titleConnectorAlias = titleAlias & _titleAliasEqual != 0;
      titleTractateAlias =
          !titleConnectorAlias && titleAlias & _titleAliasTractateEqual != 0;
      mask |= _acronymMay;
    }

    // הכתיב החלופי מזהה את טוקני שם הספר, בלי לדרוס התאמת כינוי מילולית.
    int? spellingVariantTitleIndex;
    if ((matchRank == null || matchRank >= 4) &&
        scan.fuzzyCandidates.contains(book.id)) {
      final start = _spellingVariantStart(
        scan.matchWords,
        _titleTokens[book.id] ?? _splitTitleTokens(t),
      );
      if (start != null) {
        matchRank ??= 2;
        mask = _mayMatchAll;
        spellingVariantTitleIndex = start;
      }
    }

    // מפלט אחרון: התאמה מקורבת (issue #1310), מדורגת מתחת לכל ההתאמות
    // המילוליות — כך סדר התוצאות הקיים אינו זז.
    if (matchRank == null && scan.fuzzyCandidates.contains(book.id)) {
      final matched = _fuzzyMatchedTerm(scan.words, t, book.id);
      if (matched != null) {
        matchRank = ReferenceBooksCache.fuzzyMatchRank;
        // כותרת שהותאמה אינה "מונח" — matchedTerm שמור לראשי-תיבות.
        if (matched != t) matchedTerm = matched;
      }
    }

    ReferenceBookHit hit(
      int rank,
      String? term, {
      bool hasAlias = false,
      bool matchesDerivedAlias = false,
    }) => ReferenceBookHit(
      bookId: book.id,
      title: book.title,
      normalizedTitle: t,
      filePath: book.filePath ?? '',
      fileType: book.fileType,
      matchRank: rank,
      matchedTerm: term,
      orderIndex: book.orderIndex,
      acronymTailIsTitleWords: rank == 4 && tailIsTitleWords,
      acronymLastWordTruncated: rank == 4 && lastWordTruncated,
      isExactAlias: hasAlias,
      matchesDerivedAlias: matchesDerivedAlias,
      isWholeTitlePrefix: rank == 1 && mt.startsWith('$q '),
      spellingVariantTitleIndex: rank == 3 ? null : spellingVariantTitleIndex,
      titleTokens: _titleTokens[book.id],
    );
    final rank = matchRank;
    // התאמה מקורבת לא מורידה את הכותרת המדויקת בלי מילת הקישור (#5710).
    ReferenceBookHit titleAsAlias() =>
        rank == null || rank == ReferenceBooksCache.fuzzyMatchRank
        ? hit(3, null)
        : hit(rank, matchedTerm, hasAlias: true);
    if (matchRank != null) {
      scan.add(hit(matchRank, matchedTerm, hasAlias: exactAlias));
    }
    if (titleAliasMatch == _ExactAcronymMatch.relaxed) {
      scan.addConnectorAlias(hit(matchRank!, matchedTerm, hasAlias: true));
    } else if (connectorAlias case final alias?) {
      scan.addConnectorAlias(
        hit(3, alias.term, matchesDerivedAlias: alias.derived),
      );
    } else if (titleConnectorAlias) {
      scan.addConnectorAlias(titleAsAlias());
    } else if (titleAliasMatch == _ExactAcronymMatch.tractate) {
      scan.addTractateAlias(hit(matchRank!, matchedTerm, hasAlias: true));
    } else if (tractateAlias case final alias?) {
      scan.addTractateAlias(
        hit(3, alias.term, matchesDerivedAlias: alias.derived),
      );
    } else if (titleTractateAlias) {
      scan.addTractateAlias(titleAsAlias());
    } else if (scan.tractateName case final name? when mt.startsWith('משנה ')) {
      final title = mt.substring('משנה '.length);
      // בקטלוג ישן ייתכן שטרם קיים הכינוי המלא למסכת משנה.
      if ((title == name || isBookTitleSpellingVariant(title, name)) &&
          _isMishnahTractate?.call(book) == true) {
        scan.addTractateAlias(hit(3, scan.q));
      }
    }
    return mask;
  }

  _ExactAcronymMatch? _exactAcronymMatch(int bookId, _AcronymForms queries) {
    final acronyms = _aliasesOf(bookId);
    if (acronyms == null) return null;
    final forms = _matchAcronymsFor(bookId, acronyms);
    final literalCount = _acronymsOf(bookId)?.length ?? 0;
    for (var i = 0; i < forms.direct.length; i++) {
      if (queries.direct.contains(forms.direct[i])) {
        // כינוי נגזר — באותה שכבת גיבוי של השמטת מילת קישור.
        return i < literalCount
            ? _ExactAcronymMatch.direct
            : _ExactAcronymMatch.relaxed;
      }
    }
    if (forms.relaxed.any(queries.relaxed.contains)) {
      return _ExactAcronymMatch.relaxed;
    }
    if (identical(forms.tractate, forms.relaxed) &&
        identical(queries.tractate, queries.relaxed)) {
      return null;
    }
    return forms.tractate.any(queries.tractate.contains)
        ? _ExactAcronymMatch.tractate
        : null;
  }

  _AcronymForms _matchAcronymsFor(int bookId, List<String> acronyms) {
    final cached = _matchAcronyms[bookId];
    if (cached != null && identical(cached.$1, acronyms)) return cached.$2;
    final relaxed = acronyms.map(bookNameAcronymForm).toList(growable: false);
    final forms = (
      direct: acronyms.map(bookNameSpellingForm).toList(growable: false),
      relaxed: relaxed,
      tractate: relaxed.any((form) => form.contains(' מסכת '))
          ? relaxed.map(bookNameTractateAcronymForm).toList(growable: false)
          : relaxed,
    );
    _matchAcronyms[bookId] = (acronyms, forms);
    return forms;
  }

  /// אורך המילה המינימלי להתאמה מקורבת.
  static const int _minFuzzyWordLength = 3;

  /// אוסף ל-[booksByWord] את מילות הכותרת והכינויים של [entries]. כל ספר
  /// נסרק במלואו בבת אחת, ולכן מזההו תמיד בקצה הרשימה — כפילות נמנעת
  /// בהשוואה לאחרון, בלי Set לכל מילה.
  void collectFuzzyWords(
    Map<String, List<int>> booksByWord,
    Iterable<MapEntry<int, String>> entries,
  ) {
    void addWords(int bookId, String text) {
      for (final word in text.split(' ')) {
        if (word.isEmpty) continue;
        final books = booksByWord.putIfAbsent(word, () => <int>[]);
        if (books.isEmpty || books.last != bookId) books.add(bookId);
      }
    }

    for (final entry in entries) {
      addWords(entry.key, entry.value);
      final acronyms = _aliasesOf(entry.key);
      if (acronyms == null) continue;
      for (final term in acronyms) {
        addWords(entry.key, term);
      }
    }
  }

  void installFuzzyVocabulary(Map<String, List<int>> booksByWord) {
    _fuzzyWordCandidates.clear();
    _fuzzyVocabularyIndex = null;
    _exactShortWordBooks.clear();
    _fuzzyVocabulary = booksByWord.keys.toList(growable: false);
    _fuzzyVocabularyBooks.clear();
    for (final entry in booksByWord.entries) {
      final ids = Uint32List.fromList(entry.value);
      if (entry.key.length < _minFuzzyWordLength) {
        final books = ids.toSet();
        _exactShortWordBooks[entry.key] = books;
        _fuzzyVocabularyBooks.add(books);
      } else {
        _fuzzyVocabularyBooks.add(ids);
      }
    }
  }

  Future<void> _prepareFuzzyVocabularyIndex() async {
    final words = _fuzzyVocabulary;
    if (words.isEmpty) return;

    // שאילתה שממתינה לחימום יכולה להמשיך לפני שליחת המילים ל-isolate.
    await Future<void>.delayed(Duration.zero);
    if (!identical(words, _fuzzyVocabulary)) return;
    final index = await compute(_FuzzyVocabularyIndex.new, words);
    if (identical(words, _fuzzyVocabulary)) _fuzzyVocabularyIndex = index;
  }

  /// מזהי הספרים שבהם לכל אחת מ-[queryWords] יש מילה מתאימה — קבוצת-העל של
  /// ההתאמה המקורבת. [_fuzzyMatchedTerm] נשאר הפוסק, כי הוא דורש שכל המילים
  /// יימצאו ב**אותו** טקסט; כאן הן עשויות לבוא מכינויים שונים.
  Set<int> _fuzzyCandidateBooks(List<String> queryWords) {
    if (!queryWords.any((w) => w.length >= _minFuzzyWordLength)) {
      return const <int>{};
    }

    Set<int>? candidates;
    bool intersect(Set<int> forWord) {
      if (forWord.isEmpty) return false;
      final current = candidates;
      if (current == null) {
        candidates = forWord;
        return true;
      }
      // שתי הקבוצות עשויות להיות במטמון. חיתוך סורק רק את הקטנה מהן.
      final common = current.length <= forWord.length
          ? current.intersection(forWord)
          : forWord.intersection(current);
      candidates = common;
      return common.isNotEmpty;
    }

    // מילה קצרה דורשת התאמה מדויקת. בודקים אותה לפני סריקת אוצר המילים.
    for (final word in queryWords) {
      if (word.isEmpty || word.length >= _minFuzzyWordLength) continue;
      final exact = _exactShortWordBooks[word];
      if (exact == null || !intersect(exact)) return const <int>{};
    }
    for (final word in queryWords) {
      if (word.length < _minFuzzyWordLength) continue;
      if (!intersect(_fuzzyCandidatesForWord(word))) return const <int>{};
    }
    return candidates ?? const <int>{};
  }

  /// מזהי הספרים שיש בהם מילה המתאימה ל-[word], מהמטמון או מאינדקס האוצר.
  Set<int> _fuzzyCandidatesForWord(String word) {
    final cached = _fuzzyWordCandidates[word];
    if (cached != null) return cached;

    final books = <int>{};
    final index = _fuzzyVocabularyIndex;
    if (index == null) {
      for (var i = 0; i < _fuzzyVocabulary.length; i++) {
        if (bookSearchWordPairMatches(word, _fuzzyVocabulary[i])) {
          books.addAll(_fuzzyVocabularyBooks[i]);
        }
      }
    } else {
      for (final i in index.candidatesFor(word)) {
        if (bookSearchWordPairMatches(word, _fuzzyVocabulary[i])) {
          books.addAll(_fuzzyVocabularyBooks[i]);
        }
      }
    }

    if (_fuzzyWordCandidates.length >= _fuzzyWordCandidatesLimit) {
      _fuzzyWordCandidates.remove(_fuzzyWordCandidates.keys.first);
    }
    _fuzzyWordCandidates[word] = books;
    return books;
  }

  /// מחזיר את הכותרת או המונח שכל [queryWords] נמצאו בו, או `null`.
  ///
  /// כל מילות השאילתה חייבות להיכנס ב**אותו** טקסט — אחרת "חדושי הלכות" היה
  /// מותאם לספר שרק "הלכות" מופיע בו. הכותרת נבדקת ראשונה, ואם נכשלה נבדק
  /// כל כינוי, כי "רמבם תפלה" חי בכינוי ולא בכותרת.
  ///
  /// טוקן קצר ("ב" של פרק ב) נדרש כמילה שלמה ולא בקירוב: בלעדיו
  /// "רמב"ם תפילה ב" היה נראה כזיהוי מלא של הספר, וטוקן המיקום לא היה מגיע
  /// לחיפוש הכותרות הפנימיות.
  String? _fuzzyMatchedTerm(List<String> queryWords, String title, int bookId) {
    bool allWordsIn(String text) {
      List<String>? textWords;
      for (final word in queryWords) {
        if (word.length < _minFuzzyWordLength) {
          textWords ??= text.split(' ');
          if (!textWords.contains(word)) return false;
        } else if (!bookSearchWordMatchesFuzzy(word, text)) {
          return false;
        }
      }
      return true;
    }

    if (allWordsIn(title)) return title;
    final acronyms = _acronymsOf(bookId);
    if (acronyms == null) return null;
    for (final term in acronyms) {
      if (allWordsIn(term)) return term;
    }
    return null;
  }
}

class _PdfFileMetadataReadResult {
  final ({int fileSize, int lastModified})? metadata;
  final bool isMissing;

  const _PdfFileMetadataReadResult.available(
    ({int fileSize, int lastModified}) this.metadata,
  ) : isMissing = false;

  const _PdfFileMetadataReadResult.missing()
    : metadata = null,
      isMissing = true;

  const _PdfFileMetadataReadResult.unavailable()
    : metadata = null,
      isMissing = false;
}

class ReferenceBookHit {
  final int bookId;
  final String title;

  /// הכותרת לאחר [normalizeForFindRefMatch], מחושבת מראש במטמון
  /// כדי לחסוך נורמליזציה חוזרת בצרכן.
  final String normalizedTitle;
  final String filePath;
  final String fileType;
  final int matchRank;
  final String? matchedTerm;

  /// הכינוי המלא נגזר מכותרת הספר, וכל מילותיו שייכות לשם.
  final bool matchesDerivedAlias;
  final double orderIndex;

  /// עבור [matchRank] == 4 (השאילתה היא תחילית-טוקנים של [matchedTerm]): האם
  /// שאר מילות ראש-התיבות כולן מילים מכותרת הספר. אם כן — השאילתה מזהה את
  /// הספר במלואו ("רמב"ם תפילה" ⊂ "רמב"ם תפילה וברכת כהנים"); אם לא — ההמשך
  /// הוא כותרת פנימית ("טור חושן" ⊂ "טור חושן משפט", ו"משפט" אינה בכותרת "טור").
  /// כך גם כשרק המילה האחרונה של הכינוי נקטעה — ראו [acronymLastWordTruncated].
  final bool acronymTailIsTitleWords;

  /// [acronymTailIsTitleWords] נובע מהשלמת מילה אחרונה קטועה ("רשב"א עירו").
  final bool acronymLastWordTruncated;

  /// השאילתה היא גם כינוי מדויק של ספר שהותאם לפי כותרתו ("זהר" ל"ספר הזהר").
  final bool isExactAlias;

  /// תחילת כותרת המסתיימת בגבול מילה, בלי לשנות את משמעות [matchRank].
  final bool isWholeTitlePrefix;

  /// מקום מילות השאילתה בכותרת כשהותאמו בכתיב מלא/חסר, גם לצד כינוי מילולי.
  final int? spellingVariantTitleIndex;

  /// מילות כותרת שלמות קודמות לכינוי, וכינוי מדויק קודם למילה חלקית.
  /// [matchRank] נשמר לצורך פירוש טוקני המיקום.
  double get rankOrder => matchRank == 1 && isWholeTitlePrefix
      ? 0.25
      : matchRank != 0 && matchesExactAlias
      ? 0.5
      : spellingVariantTitleIndex != null && matchRank == 2
      ? 5.5
      : matchRank.toDouble();

  /// כינוי מדויק, גם כשהספר הותאם תחילה לפי כותרתו.
  bool get matchesExactAlias => matchRank == 3 || isExactAlias;

  /// השאילתה היא שמו המדויק של הספר — כותרת מלאה או כינוי.
  bool get namesBookExactly => matchRank == 0 || matchesExactAlias;

  ReferenceBookHit({
    required this.bookId,
    required this.title,
    required this.normalizedTitle,
    required this.filePath,
    required this.fileType,
    required this.matchRank,
    required this.orderIndex,
    this.matchedTerm,
    this.matchesDerivedAlias = false,
    this.acronymTailIsTitleWords = false,
    this.acronymLastWordTruncated = false,
    this.isExactAlias = false,
    this.isWholeTitlePrefix = false,
    this.spellingVariantTitleIndex,
    List<String>? titleTokens,
  }) : _givenTitleTokens = titleTokens;

  final List<String>? _givenTitleTokens;

  /// טוקני [normalizedTitle]; בדרך כלל מחושבים מראש במטמון.
  late final List<String> titleTokens =
      _givenTitleTokens ?? _splitTitleTokens(normalizedTitle);

  /// [titleMatchTokensOf] של [titleTokens] — מילות הכותרת גם בלי אות-חיבור.
  late final Set<String> titleMatchTokens = titleMatchTokensOf(titleTokens);
}

class _FuzzyVocabularyIndex {
  _FuzzyVocabularyIndex(this._words) {
    for (var i = 0; i < _words.length; i++) {
      final word = _words[i];
      (_byLength[word.length] ??= []).add(i);
      for (final pair in _consonantPairs(word)) {
        final indexes = _byConsonantPair[pair] ??= [];
        if (indexes.isEmpty || indexes.last != i) indexes.add(i);
      }
    }
  }

  final List<String> _words;
  final _byLength = <int, List<int>>{};
  final _byConsonantPair = <int, List<int>>{};

  static const _maxEdits = 4;

  static Iterable<int> _consonantPairs(String word) sync* {
    var previous = -1;
    for (var i = 0; i < word.length; i++) {
      final current = word.codeUnitAt(i);
      if (current == 0x05D5 || current == 0x05D9) continue;
      if (previous >= 0) yield (previous << 16) | current;
      previous = current;
    }
  }

  // לפי מדרגות המרחק של bookSearchWordPairMatches, הקובעת לפי המילה הארוכה.
  static bool _withinEditBand(int queryLength, int wordLength) {
    final longest = queryLength > wordLength ? queryLength : wordLength;
    final difference = (queryLength - wordLength).abs();
    return difference <= _maxEdits && difference <= (longest - 1) ~/ 4;
  }

  Iterable<int> candidatesFor(String query) sync* {
    List<int>? rarest;
    // הכלה וכתיב מלא/חסר משמרים כל זוג אחרי הסרת ו/י בשני הצדדים.
    for (final pair in _consonantPairs(query)) {
      final indexes = _byConsonantPair[pair] ?? const <int>[];
      if (rarest == null || indexes.length < rarest.length) rarest = indexes;
      if (indexes.isEmpty) break;
    }
    if (rarest == null) {
      // בלי זוג אין חסם להכלה.
      for (var i = 0; i < _words.length; i++) {
        yield i;
      }
      return;
    }

    for (
      var length = query.length - _maxEdits;
      length <= query.length + _maxEdits;
      length++
    ) {
      if (_withinEditBand(query.length, length)) {
        yield* _byLength[length] ?? const <int>[];
      }
    }
    for (final i in rarest) {
      if (!_withinEditBand(query.length, _words[i].length)) yield i;
    }
  }
}

/// מקום [queryWords] כרצף במילות [titleTokens], כשאחת לפחות בכתיב מלא/חסר
/// ([isBookTitleSpellingVariant]) והשאר זהות; `null` אם אין.
int? _spellingVariantStart(List<String> queryWords, List<String> titleTokens) {
  final n = queryWords.length;
  for (var s = 0; s + n <= titleTokens.length; s++) {
    var variants = 0;
    var i = 0;
    for (; i < n; i++) {
      final titleWord = bookNameMatchToken(titleTokens[s + i]);
      if (titleWord == queryWords[i]) continue;
      if (!isBookTitleSpellingVariant(queryWords[i], titleWord)) break;
      variants++;
    }
    if (i == n && variants > 0) return s;
  }
  return null;
}

List<String> _splitTitleTokens(String normalizedTitle) => normalizedTitle
    .split(' ')
    .where((t) => t.isNotEmpty)
    .toList(growable: false);

/// תוצאות [ReferenceBooksCache.searchBatch]: כל שאילתה נענית כמו ב-[search].
class ReferenceBookSearchBatch {
  ReferenceBookSearchBatch._(
    this._scanByRaw,
    this._exactTitles,
    this._foundExactTitles,
  );

  final Map<String, _QueryScan?> _scanByRaw;
  final Set<String> _exactTitles;
  final Set<String> _foundExactTitles;

  /// האם יש ספר גלוי שכותרתו המנורמלת היא [token] — כמו דירוג 0 ב-[search].
  /// `null` אם [token] לא נכלל ב-`exactTitles`.
  bool? hasExactTitle(String token) =>
      _exactTitles.contains(token) ? _foundExactTitles.contains(token) : null;

  /// התוצאות של [query] עד [limit], או `null` אם לא נכללה בסריקה.
  List<ReferenceBookHit>? hitsFor(String query, {required int limit}) {
    if (!_scanByRaw.containsKey(query)) return null;
    return _scanByRaw[query]?.hits(limit) ?? const <ReferenceBookHit>[];
  }
}

/// כותרות שיש בהן מילת קישור, בצורותיהן בלעדיה ([BookTitleIndex._titleAliasIndex]).
typedef _TitleAliasIndex = ({
  Map<int, ({String relaxed, String tractate})> forms,
  Map<String, List<int>> byRelaxed,
  Map<String, List<int>> byTractate,
  AcronymCacheData index,
});

/// שאילתה אחת בתוך סריקה משותפת: אוספת התאמות ובוחרת רק את הטובות ביותר.
enum _ExactAcronymMatch { direct, relaxed, tractate }

class _QueryScan {
  _QueryScan(
    this.q,
    this.mq,
    this.acronymQueries,
    this.words,
    this.acronymCandidates,
    this.fuzzyCandidates,
  );

  final String q;

  /// [q] ב-[bookNameMatchForm] — מול כותרות.
  final String mq;

  /// צורות ההשוואה הישירות והצורות ללא מילת קישור.
  final _AcronymForms acronymQueries;
  final List<String> words;
  late final String? tractateName = mq.startsWith('מסכת ')
      ? mq.substring('מסכת '.length)
      : null;
  late final List<String> matchWords = words
      .map(bookNameMatchToken)
      .toList(growable: false);

  /// לכל צורה ב-[acronymQueries]; `null` = אין צמצום.
  final List<AcronymCandidateBooks?> acronymCandidates;
  final Set<int> fuzzyCandidates;

  bool canPruneBy(_QueryScan parent) =>
      mq.contains(parent.mq) &&
      acronymQueries.direct.every(
        (form) => parent.acronymQueries.direct.any(form.contains),
      ) &&
      acronymQueries.relaxed.every(
        (form) => parent.acronymQueries.relaxed.any(form.contains),
      ) &&
      acronymQueries.tractate.every(
        (form) => parent.acronymQueries.tractate.any(form.contains),
      );

  /// ראו [BookTitleIndex._titleAliasMatches]; נקבע לפני סריקת הספרים.
  Map<int, int> titleAliasMatches = const {};

  bool mayHaveAcronymMatch(int bookId) {
    for (final c in acronymCandidates) {
      if (c == null || c.contains(bookId)) return true;
    }
    return false;
  }

  List<ReferenceBookHit> _starts = <ReferenceBookHit>[];
  List<ReferenceBookHit> _contains = <ReferenceBookHit>[];
  final _connectorAliases = <ReferenceBookHit>[];
  final _tractateAliases = <ReferenceBookHit>[];
  int _startsCount = 0;
  int _containsCount = 0;
  int _selected = 0;

  void add(ReferenceBookHit hit) =>
      (hit.rankOrder <= 1 ? _starts : _contains).add(hit);

  void addConnectorAlias(ReferenceBookHit hit) => _connectorAliases.add(hit);

  void addTractateAlias(ReferenceBookHit hit) => _tractateAliases.add(hit);

  void select(int limit) {
    // מילת קישור חסרה יכולה להצביע גם על כינוי שגוי של כרך אחר.
    final aliases = _connectorAliases.isEmpty
        ? _tractateAliases
        : _connectorAliases;
    if (aliases.isNotEmpty && !_starts.any((hit) => hit.namesBookExactly)) {
      final ids = aliases.map((hit) => hit.bookId).toSet();
      _starts.removeWhere((hit) => ids.contains(hit.bookId));
      _contains.removeWhere((hit) => ids.contains(hit.bookId));
      _starts.addAll(aliases);
    }
    _connectorAliases.clear();
    _tractateAliases.clear();
    _startsCount = _starts.length;
    _containsCount = _contains.length;
    _selected = limit;
    _starts = _topK(_starts, limit);
    _contains = _topK(_contains, limit);
  }

  List<ReferenceBookHit> hits(int limit) {
    assert(limit <= _selected, 'limit גדול מזה שנבחר בסריקה');
    if (limit <= 0) return const <ReferenceBookHit>[];
    if (_startsCount + _containsCount <= limit) {
      return <ReferenceBookHit>[..._starts, ..._contains];
    }

    // מכסת תת-מחרוזות מונעת מתחיליות לדחוק אותן כליל, אך אינה דוחקת
    // כותרות וכינויים מדויקים.
    const containsReserve = 10;
    if (_startsCount >= limit && _containsCount > 0) {
      var reserve = containsReserve < _containsCount
          ? containsReserve
          : _containsCount;
      if (reserve >= limit) reserve = limit - 1;
      final exactCount = _starts
          .take(limit)
          .takeWhile((hit) => hit.namesBookExactly)
          .length;
      if (reserve > limit - exactCount) reserve = limit - exactCount;
      return [..._starts.take(limit - reserve), ..._contains.take(reserve)];
    }
    return [..._starts, ..._contains].take(limit).toList();
  }

  /// [k] ההתאמות הטובות ביותר, ממוינות — בלי למיין את כולן (אות בודדת תופסת
  /// אלפי ספרים). כשאין חיתוך — אותו מיון בדיוק כמו תמיד, גם בסדר השוויונות.
  static List<ReferenceBookHit> _topK(List<ReferenceBookHit> hits, int k) {
    if (k <= 0 || hits.isEmpty) return const <ReferenceBookHit>[];
    if (hits.length <= k) return hits..sort(_compareHits);
    // בחיתוך שובר-השוויון הוא סדר ההוספה, כדי שהבחירה תהיה דטרמיניסטית.
    int compare(int a, int b) {
      final r = _compareHits(hits[a], hits[b]);
      return r != 0 ? r : a.compareTo(b);
    }

    // ערימת-מקסימום של k הנבחרים: בשורש — הגרוע שבהם.
    final heap = List<int>.generate(k, (i) => i);
    void siftDown(int i) {
      while (true) {
        final left = 2 * i + 1;
        if (left >= k) return;
        final right = left + 1;
        var worst = left;
        if (right < k && compare(heap[right], heap[left]) > 0) worst = right;
        if (compare(heap[worst], heap[i]) <= 0) return;
        final tmp = heap[i];
        heap[i] = heap[worst];
        heap[worst] = tmp;
        i = worst;
      }
    }

    for (var i = k ~/ 2 - 1; i >= 0; i--) {
      siftDown(i);
    }
    for (var i = k; i < hits.length; i++) {
      if (compare(i, heap[0]) < 0) {
        heap[0] = i;
        siftDown(0);
      }
    }
    heap.sort(compare);
    return [for (final i in heap) hits[i]];
  }

  static int _compareHits(ReferenceBookHit a, ReferenceBookHit b) {
    final r = a.rankOrder.compareTo(b.rankOrder);
    if (r != 0) return r;
    // Prefer lower orderIndex, then shorter title.
    final o = a.orderIndex.compareTo(b.orderIndex);
    if (o != 0) return o;
    return a.title.length.compareTo(b.title.length);
  }
}
