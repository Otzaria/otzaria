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

part 'book_title_index.dart';
part 'reference_book_search.dart';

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
  /// ל-[exactTitles] נאספים רק מזהי ספרים גלויים שזו כותרתם (דירוג 0).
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
    Map<String, List<int>> exactTitleBookIds,
  ) {
    for (final (t, baseHit) in _fsPdfBooks) {
      if ((visibleDbPdfTitles ?? _dbPdfTitles).contains(baseHit.title)) {
        continue;
      }
      if (allowsBook != null &&
          !allowsBook(baseHit.bookId, baseHit.filePath, baseHit.fileType)) {
        continue;
      }
      exactTitleBookIds[t]?.add(baseHit.bookId);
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
