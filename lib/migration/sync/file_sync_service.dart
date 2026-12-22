import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:logging/logging.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:path/path.dart' as path;
import 'package:otzaria/core/messages/settings_messages.dart';

import '../database/repository/off_ui_deletion.dart';
import '../database/repository/seforim_repository.dart';
import '../database/database_compaction.dart';
import '../database/sqlite3_utils.dart';
import '../../settings/services/custom_folders/custom_folder.dart';
import '../generator/generator.dart';
import '../services/external_book_import.dart';
import '../models/book.dart';
import '../../utils/file/file_hidden_utils.dart';
import '../../utils/file/document_conversion_exceptions.dart';
import '../../utils/file/document_converter.dart';
import '../../utils/file/document_format.dart';
import '../../user_content_import/repository/user_content_repository.dart';
import '../../user_content_import/services/user_link_ref_resolver.dart';
import '../../user_content_import/services/user_sidecar_sync.dart';

/// Result of a file sync operation
class FileSyncResult {
  final int addedBooks;
  final int updatedBooks;
  final int addedCategories;
  final int skippedFiles;
  final List<String> errors;
  final Duration duration;

  /// מזהי ספרים (ב-user_books.db) שקובצם השתנה ועודכנו — דורשים אינדוקס
  /// מחדש בחיפוש.
  final List<int> updatedBookIds;

  const FileSyncResult({
    this.addedBooks = 0,
    this.updatedBooks = 0,
    this.addedCategories = 0,
    this.skippedFiles = 0,
    this.errors = const [],
    this.duration = Duration.zero,
    this.updatedBookIds = const [],
  });

  @override
  String toString() {
    return 'FileSyncResult(added: $addedBooks, updated: $updatedBooks, '
        'categories: $addedCategories, '
        'skipped: $skippedFiles, errors: ${errors.length}, '
        'duration: ${duration.inSeconds}s)';
  }
}

/// Service for syncing custom-folder files to user_books.db.
///
/// This service scans for new files in the user's custom folders and adds them
/// to user_books.db automatically. It runs in the background after app startup.
class FileSyncService {
  static final _log = Logger('FileSyncService');
  static FileSyncService? _instance;

  /// Repository של `seforim.db` — נפתח read-only, לקריאות dedup בלבד.
  final SeforimRepository _repository;

  /// Repository של `user_books.db` — יעד הכתיבה של התיקיות המותאמות.
  final SeforimRepository _userBooksRepository;

  /// ה-repository האפקטיבי לזרימת תיקיות מותאמות אישית (תמיד user_books.db).
  SeforimRepository get _customFoldersRepo => _userBooksRepository;

  final bool _isWorker;
  bool _isSyncing = false;

  /// Progress callback for UI updates
  void Function(double progress, String message)? onProgress;

  FileSyncService._(
    this._repository,
    this._userBooksRepository, {
    this._isWorker = false,
  });

  /// Get singleton instance.
  ///
  /// [repository] — `seforim.db` repository (read-only, לקריאות dedup).
  /// [userBooksRepository] — `user_books.db` repository, יעד הכתיבה. חובה:
  /// זרימות התיקיות המותאמות כותבות אך ורק אליו, לעולם לא ל-seforim.db.
  static Future<FileSyncService?> getInstance(
    SeforimRepository? repository, {
    required SeforimRepository userBooksRepository,
  }) async {
    if (repository == null) return null;
    if (!identical(_instance?._repository, repository) ||
        !identical(_instance?._userBooksRepository, userBooksRepository)) {
      _instance = FileSyncService._(repository, userBooksRepository);
    }
    return _instance;
  }

  /// Creates a fresh instance for use inside a background worker isolate.
  /// Must NOT be used from the main isolate — use [getInstance] instead.
  factory FileSyncService.createForWorker(
    SeforimRepository repository, {
    required SeforimRepository userBooksRepository,
  }) {
    return FileSyncService._(repository, userBooksRepository, isWorker: true);
  }

  /// מאפס את הסינגלטון. שימושי בעיקר בטסטים שיוצרים DB חדש בכל setUp
  /// ולא רוצים שה-singleton ישמור התייחסות ל-DB ישן/סגור.
  @visibleForTesting
  static void resetSingletonForTesting() {
    _instance = null;
  }

  /// אוסף את ספרי [categoryId] וצאצאיה, ואת הקטגוריות עצמן מהעמוקה אל השורש.
  Future<void> _collectCategoryTree(
    int categoryId,
    List<int> bookIds,
    List<int> categoryIds,
  ) async {
    final repo = _customFoldersRepo;
    bookIds.addAll(
      (await repo.getBooksByCategoryLean(categoryId)).map((book) => book.id),
    );
    for (final subCat in await repo.getCategoryChildren(categoryId)) {
      await _collectCategoryTree(subCat.id, bookIds, categoryIds);
    }
    categoryIds.add(categoryId);
  }

  /// מוחק מ-`user_books.db` מחוץ ל-UI isolate (ראה [deleteOffUi]) ומחזיר את
  /// הספרים שנמחקו.
  Future<List<int>> _deleteOffUi({
    List<int> bookIds = const [],
    List<int> categoryIds = const [],
    Iterable<int> emptyCategoryRoots = const [],
  }) async {
    final result = await deleteOffUi(
      _customFoldersRepo,
      bookIds: bookIds,
      categoryIds: categoryIds,
      emptyCategoryRoots: emptyCategoryRoots,
      useCurrentIsolate: _isWorker,
    );
    for (final (id, error) in result.failedBooks) {
      _log.warning('Failed to remove book $id, continuing: $error');
    }
    for (final title in result.deletedEmptyCategories) {
      _log.info('Deleted empty category: $title');
    }
    return result.deletedBooks;
  }

  /// Delete a folder from the database.
  /// Used when removing a folder from the app completely.
  /// פועל על ה-DB של תיקיות מותאמות אישית.
  ///
  /// הזיהוי הוא לפי [folderPath] (שם ה-source הייחודי), ולא לפי שם
  /// הקטגוריה — כך הסרת תיקייה לא תפגע בספרי תיקייה אחרת בעלת אותו
  /// basename שממוזגת לאותה קטגוריה. קטגוריות שהתרוקנו נמחקות, אך קטגוריה
  /// שעדיין מכילה ספרים של תיקייה אחרת נשמרת.
  ///
  /// [otherConfiguredFolderPaths] — נתיבי שאר התיקיות המוגדרות: ספר legacy
  /// ('external') המשויך לפי נתיב לא יימחק אם תיקייה מוגדרת עמוקה יותר
  /// מכילה אותו (תיקיית-בן מקוננת שנשארת רשומה).
  Future<void> deleteFolderFromDatabase(
    String folderPath, {
    List<String> otherConfiguredFolderPaths = const [],
  }) async {
    _log.info('Deleting folder books from DB by source: $folderPath');
    final removed = await _removeFolderBooksBySource(
      folderPath,
      otherConfiguredFolderPaths: otherConfiguredFolderPaths,
    );
    _log.info('Folder deleted from DB ($removed books removed)');
    if (removed > 0) {
      await _compactCustomFoldersDb();
    }
  }

  String _normalizeFolderPath(String folderPath) =>
      CustomFolderSource.normalizePath(folderPath);

  String _buildCustomFolderSourceName(String folderPath) =>
      CustomFolderSource.nameForFolder(folderPath);

  bool _isPathInsideFolder(String bookPath, String folderPath) {
    final normalizedBookPath = _normalizeFolderPath(bookPath);
    final normalizedFolderPath = _normalizeFolderPath(folderPath);

    if (normalizedBookPath == normalizedFolderPath) {
      return true;
    }

    final folderWithSeparator = normalizedFolderPath.endsWith(path.separator)
        ? normalizedFolderPath
        : '$normalizedFolderPath${path.separator}';
    return normalizedBookPath.startsWith(folderWithSeparator);
  }

  /// האם אחת מ-[otherFolderPaths] מכילה את [bookPath] ועמוקה יותר
  /// מ-[folderPath] — כלומר הספר שייך לתיקייה מוגדרת מקוננת ולא לזו הנוכחית.
  bool _belongsToDeeperFolder(
    String bookPath,
    String folderPath,
    List<String> otherFolderPaths,
  ) {
    final folderDepth = _normalizeFolderPath(folderPath).length;
    return otherFolderPaths.any(
      (other) =>
          _normalizeFolderPath(other).length > folderDepth &&
          _isPathInsideFolder(bookPath, other),
    );
  }

  /// מוחק מה-DB של תיקיות מותאמות אישית את התיקיות שכבר לא מוגדרות
  /// בהגדרות. פועל על user_books.db (דרך `_customFoldersRepo`).
  Future<void> pruneRemovedCustomFoldersFromDatabase(
    List<CustomFolder> customFolders,
  ) async {
    final repo = _customFoldersRepo;
    final rootCategories = await repo.getRootCategories();
    final personalCategory = rootCategories
        .where((category) => category.title == 'ספרים אישיים')
        .firstOrNull;
    if (personalCategory == null) {
      return;
    }

    final personalSubCategories = await repo.getCategoryChildren(
      personalCategory.id,
    );

    final sourceNames = {
      for (final folder in customFolders)
        _buildCustomFolderSourceName(folder.path),
    };
    bool ownsBook(String? sourceName, String? bookPath) =>
        sourceNames.contains(sourceName) ||
        (bookPath != null &&
            bookPath.isNotEmpty &&
            customFolders.any(
              (folder) => _isPathInsideFolder(bookPath, folder.path),
            ));

    final staleFolderCategories = [
      for (final category in personalSubCategories)
        if (customFolders.isEmpty ||
            !await repo.hasCustomFolderOwnership(category.id, ownsBook))
          category,
    ];
    if (staleFolderCategories.isEmpty) return;

    final bookIds = <int>[];
    final categoryIds = <int>[];
    for (final staleCategory in staleFolderCategories) {
      _log.info(
        'Removing stale custom folder from DB: ${staleCategory.title} (${staleCategory.id})',
      );
      await _collectCategoryTree(staleCategory.id, bookIds, categoryIds);
    }
    await _deleteOffUi(
      bookIds: bookIds,
      categoryIds: categoryIds,
      emptyCategoryRoots: [personalCategory.id],
    );
  }

  /// מוחק מ-`user_books.db` ספרים שקובצם הפיזי כבר לא קיים בתיקייה.
  ///
  /// [validBookKeys] הם המפתחות (`categoryId|title|fileType`) של הקבצים
  /// שנמצאו בסריקת [folder]; ספר השייך לתיקייה שמפתחו אינו ביניהם — קובצו
  /// נמחק, ולכן הוא מוסר. שיוך ספר לתיקייה נקבע לפי שם ה-`source` (הנתיב
  /// המלא), כך ש-basename כפול לא יפגע בתיקייה השנייה.
  Future<int> _pruneDeletedBooksInFolder(
    CustomFolder folder,
    Set<String> validBookKeys, {
    List<String> otherConfiguredFolderPaths = const [],
    _PersonalBooksSnapshot? snapshot,
  }) => _removeFolderBooksBySource(
    folder.path,
    keepKeys: validBookKeys,
    otherConfiguredFolderPaths: otherConfiguredFolderPaths,
    snapshot: snapshot,
  );

  /// בונה פעם אחת את תמונת-המצב של עץ הספרים האישיים (קטגוריות → ספרים → שמות
  /// source), כדי שה-prune של כל תיקייה יסנן אותה במקום לסרוק את כל העץ מחדש.
  /// [allBooks] — רשימת הספרים הרזה שכבר נטענה בסנכרון; אם null (מסלול מחיקת
  /// תיקייה בודדת) היא נטענת כאן בקריאה רזה אחת.
  Future<_PersonalBooksSnapshot> _buildPersonalBooksSnapshot([
    List<Book>? allBooks,
  ]) async {
    final repo = _customFoldersRepo;
    final rootCategories = await repo.getRootCategories();
    final personalCategory = rootCategories
        .where((category) => category.title == 'ספרים אישיים')
        .firstOrNull;
    if (personalCategory == null) {
      return const _PersonalBooksSnapshot(
        personalCategoryId: null,
        booksBySource: {},
      );
    }

    final categoryIds = <int>{
      personalCategory.id,
      ...await repo.getDescendantCategoryIds(personalCategory.id),
    };

    final books = allBooks ?? await repo.getAllBooksLean();
    final booksByCategory = <int, List<Book>>{};
    final sourceNamesById = <int, String?>{};
    for (final book in books) {
      if (!categoryIds.contains(book.categoryId)) continue;
      booksByCategory.putIfAbsent(book.categoryId, () => []).add(book);
      if (!sourceNamesById.containsKey(book.sourceId)) {
        sourceNamesById[book.sourceId] = (await repo.getSourceById(
          book.sourceId,
        ))?.name;
      }
    }

    final booksBySource = <String, List<_PersonalFolderBook>>{};
    var order = 0;
    for (final categoryBooks in booksByCategory.values) {
      for (final book in categoryBooks) {
        final sourceName = sourceNamesById[book.sourceId];
        if (sourceName == null) continue;
        final legacy =
            sourceName == CustomFolderSource.legacyExternalSourceName;
        if (!legacy && !sourceName.startsWith(CustomFolderSource.prefix)) {
          continue;
        }
        (booksBySource[sourceName] ??= []).add((
          order: order++,
          book: book,
          legacy: legacy,
        ));
      }
    }

    return _PersonalBooksSnapshot(
      personalCategoryId: personalCategory.id,
      booksBySource: booksBySource,
    );
  }

  /// מסיר מ-`user_books.db` את ספרי התיקייה [folderPath], לפי שם ה-`source`
  /// הייחודי (הנתיב המלא) — לא לפי שם הקטגוריה. כך שתי תיקיות שונות בעלות
  /// אותו basename (למשל `C:\alpha\shared` ו-`D:\beta\shared`), שממוזגות
  /// לאותה קטגוריה `shared`, לא יפגעו זו בספרים של זו.
  ///
  /// אם [keepKeys] מסופק (זרימת prune) — ספרים שמפתחם
  /// (`categoryId|title|fileType`) נמצא בו נשמרים, והשאר מוסרים. אם null
  /// (זרימת מחיקת תיקייה) — כל ספרי התיקייה מוסרים.
  ///
  /// קטגוריות שהתרוקנו נמחקות; קטגוריה שעדיין מכילה ספרים (של תיקייה אחרת)
  /// נשמרת. מחזיר את מספר הספרים שהוסרו.
  Future<int> _removeFolderBooksBySource(
    String folderPath, {
    Set<String>? keepKeys,
    List<String> otherConfiguredFolderPaths = const [],
    _PersonalBooksSnapshot? snapshot,
  }) async {
    final repo = _customFoldersRepo;
    // תמונת-המצב של עץ הספרים האישיים נבנית פעם אחת לכל סנכרון ומועברת לכאן;
    // בקריאה בודדת (מחיקת תיקייה) היא נבנית כאן.
    final snap = snapshot ?? await _buildPersonalBooksSnapshot();
    if (snap.personalCategoryId == null) return 0;

    final folderSourceName = _buildCustomFolderSourceName(folderPath);

    bool matchesLegacyPath(Book book) {
      final bookPath = book.filePath;
      return bookPath != null &&
          bookPath.isNotEmpty &&
          _isPathInsideFolder(bookPath, folderPath) &&
          !_belongsToDeeperFolder(
            bookPath,
            folderPath,
            otherConfiguredFolderPaths,
          );
    }

    final categoryByBookId = <int, int>{};
    for (final candidate in snap.booksForSource(folderSourceName)) {
      final book = candidate.book;
      if (candidate.legacy && !matchesLegacyPath(book)) continue;
      if (keepKeys != null) {
        // עותק עצמאי (filePath=null) שורד מחיקת הקובץ ונמחק רק דרך הספרייה;
        // ה-prune מוחק רק ספר file-backed שקובצו נעלם.
        if (!book.isFileBacked) continue;
        final key =
            '${book.categoryId}|${book.title}|'
            '${(book.fileType ?? '').toLowerCase()}';
        if (keepKeys.contains(key)) continue;
      }

      // ה-snapshot קודם לסריקה, שעשויה לשנות source/אחסון של הרשומה. מאמתים
      // מחדש רק מועמד למחיקה, כדי לא למחוק לפי שיוך מיושן.
      final currentBook = await repo.getBook(book.id);
      if (currentBook == null) continue;
      final currentSourceName = (await repo.getSourceById(
        currentBook.sourceId,
      ))?.name;
      final stillBelongsToFolder =
          currentSourceName == folderSourceName ||
          (currentSourceName == CustomFolderSource.legacyExternalSourceName &&
              matchesLegacyPath(currentBook));
      if (!stillBelongsToFolder) continue;
      if (keepKeys != null) {
        if (!currentBook.isFileBacked) continue;
        final currentKey =
            '${currentBook.categoryId}|${currentBook.title}|'
            '${(currentBook.fileType ?? '').toLowerCase()}';
        if (keepKeys.contains(currentKey)) continue;
      }

      _log.info(
        'Removing book from DB: "${currentBook.title}" (id=${currentBook.id})',
      );
      categoryByBookId[currentBook.id] = book.categoryId;
    }

    // קטגוריה שספרה נכשל במחיקה אינה ריקה, ולכן לא תימחק.
    final removed = await _deleteOffUi(
      bookIds: categoryByBookId.keys.toList(),
      emptyCategoryRoots: categoryByBookId.values,
    );
    return removed.length;
  }

  Future<void> refreshSourcesAndPruneRemovedCustomFolders(
    List<CustomFolder> customFolders,
  ) async {
    await pruneRemovedCustomFoldersFromDatabase(customFolders);
    await _compactCustomFoldersDb();
  }

  /// מכווץ את `user_books.db` אחרי מחיקות. ה-prune משחרר דפים ל-freelist
  /// אך משאיר את הקובץ בגודל השיא — רק VACUUM מקטין אותו בפועל.
  ///
  /// חלק מהקוראים רצים על ה-main isolate (רענון ספרייה), ולכן ה-VACUUM
  /// הסינכרוני מורחק ל-isolate נפרד.
  Future<void> _compactCustomFoldersDb() =>
      compactDatabaseIfFragmented(_customFoldersRepo.database);

  /// Internal method to scan a single path and import files
  Future<FileSyncResult> _scanAndImportPath({
    required String rootPath,
    required List<String> categoryPrefix,
    required bool insertContent,
    required _ScanFailures scanFailures,
    String? customSourceName,
    required DatabaseGenerator generator,
    Set<String>? validBookKeys,
    _FolderScanCaches? caches,
  }) async {
    int addedBooks = 0;
    int updatedBooks = 0;
    int addedCategories = 0;
    int skippedFiles = 0;
    final errors = <String>[];
    final updatedBookIds = <int>[];

    final folderFailures = scanFailures.paths
        .where((filePath) => _isPathInsideFolder(filePath, rootPath))
        .toList();
    final unlistedFailures = folderFailures.map(_normalizeFolderPath).toSet();
    final newFiles = await _findNewFiles(rootPath, unlistedFailures);
    for (final filePath in folderFailures) {
      if (unlistedFailures.contains(_normalizeFolderPath(filePath))) {
        scanFailures.set(filePath, null);
      }
    }

    if (newFiles.isEmpty) {
      _log.info('No files found in $rootPath');
      return const FileSyncResult();
    }

    _log.info('Found ${newFiles.length} files to process in $rootPath');

    // תמונת-מצב אחת של ה-DB — במקום כמה שאילתות פר-קובץ, קובץ ללא שינוי
    // עולה stat בלבד. הקאש משותף לכל התיקיות בפעולת סנכרון אחת.
    caches ??= _FolderScanCaches(await _customFoldersRepo.getAllBooksLean());

    for (final filePath in newFiles) {
      if (!_isSyncing) break;

      try {
        final result = await _processFileWithPrefix(
          filePath: filePath,
          basePath: rootPath,
          categoryPrefix: categoryPrefix,
          insertContent: insertContent,
          customSourceName: customSourceName,
          generator: generator,
          validBookKeys: validBookKeys,
          caches: caches,
          scanFailures: scanFailures,
        );

        if (result.wasAdded) {
          addedBooks++;
          addedCategories += result.categoriesCreated;
        } else if (result.wasUpdated) {
          updatedBooks++;
          if (result.updatedBookId != null) {
            updatedBookIds.add(result.updatedBookId!);
          }
        } else {
          skippedFiles++;
        }
      } catch (e, stackTrace) {
        final errorMsg = 'Error processing file $filePath: $e';
        _log.warning(errorMsg, e, stackTrace);
        errors.add(
          SettingsMessages.customFolderFileScanFailed(
            path.basename(filePath),
          ),
        );
        debugPrint('❌ $errorMsg');
        debugPrint('Stack trace: $stackTrace');
      }
    }

    return FileSyncResult(
      addedBooks: addedBooks,
      updatedBooks: updatedBooks,
      addedCategories: addedCategories,
      skippedFiles: skippedFiles,
      errors: errors,
      updatedBookIds: updatedBookIds,
    );
  }

  /// Process a file with a specific category prefix
  Future<_FileProcessResult> _processFileWithPrefix({
    required String filePath,
    required String basePath,
    required List<String> categoryPrefix,
    required bool insertContent,
    String? customSourceName,
    required DatabaseGenerator generator,
    Set<String>? validBookKeys,
    required _FolderScanCaches caches,
    required _ScanFailures scanFailures,
  }) async {
    final title = path.basenameWithoutExtension(filePath);
    final format = documentFormatFromExtension(filePath);
    if (format == null) {
      // [_findNewFiles] כבר סינן מול ה-registry, ולכן זהו באג ולא קלט חוקי.
      _log.warning('Unsupported file reached the sync pipeline: $filePath');
      return const _FileProcessResult(wasAdded: false, wasUpdated: false);
    }

    // פורמטים שמומרים בזמן קריאה נשארים חיצוניים כדי שהמטמון יבודד גרסאות.
    final effectiveInsertContent = format.canStoreLinesInDb && insertContent;

    // Build category path
    final relativeCategories = _parsePathToCategories(filePath, basePath);
    final categoryPath = [...categoryPrefix, ...relativeCategories];

    if (categoryPath.isEmpty && categoryPrefix.isEmpty) {
      _log.warning('Could not build category path for: $filePath');
      return const _FileProcessResult(wasAdded: false, wasUpdated: false);
    }

    // Find or create category chain (memoized per directory for this scan)
    final chainKey = categoryPath.join('\u0000');
    var categoryResult = caches.categoryChains[chainKey];
    final isFirstChainResolution = categoryResult == null;
    categoryResult ??= caches.categoryChains[chainKey] =
        await findOrCreateBookCategoryChain(_customFoldersRepo, categoryPath);
    final categoryId = categoryResult.categoryId;
    // הקטגוריות נוצרו רק בפתרון הראשון של השרשרת; קבצים נוספים באותה
    // תיקייה לא סופרים אותן שוב.
    final categoriesCreated = isFirstChainResolution
        ? categoryResult.categoriesCreated
        : 0;

    final fileType = format.extension;

    // ספרי תיקיות מותאמות חיים ב-user_books.db; תמונת-המצב נטענה משם —
    // ל-seforim.db v3 אין עמודת fileType (וגם הוא read-only).
    final existingBook = caches.booksByKey['$categoryId|$title|$fileType'];

    // קובץ קיים שנסרק אינו מחיקה, גם אם קריאתו או עדכונו נכשלים זמנית.
    if (existingBook != null) {
      validBookKeys?.add('$categoryId|$title|$fileType');
    }

    final file = File(filePath);
    final stat = await file.stat();
    if (existingBook != null) {
      final fileChanged =
          existingBook.fileSize != stat.size ||
          existingBook.lastModified != stat.modified.millisecondsSinceEpoch;
      final storageChanged =
          existingBook.isFileBacked != !effectiveInsertContent;
      final sourceChanged =
          await caches.sourceNameById(
            existingBook.sourceId,
            _customFoldersRepo,
          ) !=
          customSourceName;
      if (!fileChanged && !storageChanged && !sourceChanged) {
        return const _FileProcessResult(wasAdded: false, wasUpdated: false);
      }
    }

    if (effectiveInsertContent) {
      await generator.createAndProcessBook(
        filePath,
        categoryId,
        insertContent: true,
        sourceName: customSourceName,
      );
    } else {
      final version = _scanConverterVersion(format);
      final fileState = _scanFailureSignature(stat, version);
      if (scanFailures[filePath] == fileState) {
        return const _FileProcessResult(wasAdded: false, wasUpdated: false);
      }
      final PreparedExternalBook prepared;
      try {
        prepared = await prepareExternalBookInIsolate(filePath, stat, format);
      } on DocumentConversionException {
        if (scanFailures.rememberNew &&
            _scanFailureSignature(await file.stat(), version) == fileState) {
          scanFailures.set(filePath, fileState);
        }
        rethrow;
      }
      final sourceId = await caches.sourceIdFor(
        customSourceName ?? 'Personal',
        _customFoldersRepo,
      );
      if (existingBook != null) {
        await prepared.update(
          _customFoldersRepo,
          existingBook.id,
          sourceId: sourceId == existingBook.sourceId ? null : sourceId,
        );
      } else {
        await prepared.insert(
          _customFoldersRepo,
          categoryId: categoryId,
          sourceId: sourceId,
          topics: generator.extractTopics(filePath),
        );
      }
      // ה-worker משתמש בדיווח גם כפעימת חיים נגד זיהוי תקיעה שגוי.
      _reportProgress(
        0.4,
        '${existingBook == null ? 'מעבד' : 'עודכן'} ספר: $title',
      );
    }

    // תיקייה ממוזגת הבאה בסריקה חייבת לראות את הספר שנכתב כרגע.
    final refreshed = await _customFoldersRepo
        .checkBookExistsInCategoryWithFileType(title, categoryId, fileType);
    if (refreshed != null) {
      caches.booksByKey['$categoryId|$title|$fileType'] = refreshed;
    }

    // ספר חדש נחשב תקין ל-prune רק לאחר שהעיבוד הצליח.
    validBookKeys?.add('$categoryId|$title|$fileType');
    scanFailures.set(filePath, null);

    return _FileProcessResult(
      wasAdded: existingBook == null,
      wasUpdated: existingBook != null,
      categoriesCreated: categoriesCreated,
      updatedBookId: existingBook?.id,
    );
  }

  /// Pure sync logic — receives all inputs, touches no Settings.
  /// Suitable for running inside a background worker isolate.
  /// [onlyFolderPath] — כשמסופק, נסרקת רק התיקייה בעלת נתיב זה (למשל אחרי
  /// ייבוא לתיקיית הספרים האישיים). ה-prune של תיקיות שהוסרו עדיין רץ מול
  /// הרשימה המלאה, כך שספרי תיקיות אחרות לא נפגעים.
  /// מה-worker יש להעביר [attachedLibraries]: שם אין הגדרות לקרוא מהן אותה.
  /// [skipSidecars] — כשהרשימה לא זמינה, הקבצים הנלווים נשארים כמות שהם.
  /// [rememberNewScanFailures] — רק סריקה שמעבירה כשלים לקורא זוכרת כשל חדש.
  Future<FileSyncResult> syncCustomFoldersWithInputs({
    required List<CustomFolder> customFolders,
    void Function(double progress, String message)? onProgress,
    String? onlyFolderPath,
    List<AttachedLinkLibrary>? attachedLibraries,
    bool skipSidecars = false,
    bool rememberNewScanFailures = true,
  }) async {
    if (_isSyncing) {
      _log.warning('Sync already in progress, skipping');
      return const FileSyncResult(errors: ['Sync already in progress']);
    }

    _isSyncing = true;
    this.onProgress = onProgress;
    final stopwatch = Stopwatch()..start();

    int addedBooks = 0;
    int updatedBooks = 0;
    int addedCategories = 0;
    int skippedFiles = 0;
    final errors = <String>[];
    final updatedBookIds = <int>[];

    try {
      // Generator לתיקיות מותאמות אישית — כותב ל-user_books.db.
      final customFoldersGenerator = DatabaseGenerator(
        _customFoldersRepo,
        onProgress: onProgress,
      );

      _reportProgress(0.4, 'סורק תיקיות מותאמות אישית...');
      final scanFailures = _ScanFailures(
        await _customFoldersRepo.database.database,
        rememberNew: rememberNewScanFailures,
      );

      if (customFolders.isNotEmpty) {
        _log.info('Found ${customFolders.length} custom folders to sync');

        // קריאה רזה אחת של כל ספרי user_books.db (ללא טעינת יחסים) מזינה
        // גם את קאש הסריקה וגם את תמונת עץ ה-prune.
        final leanBooks = await _customFoldersRepo.getAllBooksLean();
        // תמונת-מצב לכל התיקיות — נבנית פעם אחת, מתעדכנת נקודתית אחרי כל
        // כתיבה, ונבנית מחדש רק אם prune מחק ספרים.
        _FolderScanCaches? sharedCaches = _FolderScanCaches(leanBooks);
        final pruneSnapshot = await _buildPersonalBooksSnapshot(leanBooks);

        for (final folder in customFolders) {
          if (onlyFolderPath != null &&
              _normalizeFolderPath(folder.path) !=
                  _normalizeFolderPath(onlyFolderPath)) {
            continue;
          }
          final folderDir = Directory(folder.path);
          if (!await folderDir.exists()) {
            _log.warning('Custom folder does not exist: ${folder.path}');
            errors.add('תיקייה לא קיימת: ${folder.name}');
            continue;
          }

          _log.info(
            'Scanning custom folder: ${folder.path} (addToDatabase: ${folder.addToDatabase})',
          );

          // אחרי prune שמחק ספרים הקאש אופס — נטען מחדש בקריאה רזה.
          sharedCaches ??= _FolderScanCaches(
            await _customFoldersRepo.getAllBooksLean(),
          );

          final categoryPrefix = ['ספרים אישיים', folder.name];
          final folderValidKeys = <String>{};
          final result = await _scanAndImportPath(
            rootPath: folder.path,
            categoryPrefix: categoryPrefix,
            insertContent: folder.addToDatabase,
            scanFailures: scanFailures,
            customSourceName: _buildCustomFolderSourceName(folder.path),
            generator: customFoldersGenerator,
            validBookKeys: folderValidKeys,
            caches: sharedCaches,
          );

          addedBooks += result.addedBooks;
          updatedBooks += result.updatedBooks;
          addedCategories += result.addedCategories;
          skippedFiles += result.skippedFiles;
          errors.addAll(result.errors);
          updatedBookIds.addAll(result.updatedBookIds);

          // קובצי הכותרות והגרסאות של התיקייה — אחרי שספריה כבר ב-DB.
          if (!skipSidecars) {
            errors.addAll(
              await UserSidecarSync.applyForFolder(
                userDb: _customFoldersRepo.database,
                folderPath: folder.path,
                officialRepository: _repository,
                attachedLibraries: attachedLibraries,
                storedBookCategoryPath: (filePath) => [
                  ...categoryPrefix,
                  ..._parsePathToCategories(filePath, folder.path),
                ],
                storedBookLocationOverlaps: (filePath, title) =>
                    _storedBookLocationOverlaps(
                      filePath,
                      title,
                      folder.path,
                      customFolders,
                    ),
              ),
            );
          }

          // הסרת ספרים שקובצם נמחק רק אם הסריקה הושלמה (לא בוטלה) — אחרת
          // folderValidKeys חלקי ונמחקים ספרים שקבציהם עדיין קיימים.
          if (_isSyncing) {
            final removed = await _pruneDeletedBooksInFolder(
              folder,
              folderValidKeys,
              otherConfiguredFolderPaths: [
                for (final other in customFolders)
                  if (!identical(other, folder)) other.path,
              ],
              snapshot: pruneSnapshot,
            );
            if (removed > 0) sharedCaches = null;
          }
        }
      }

      // category_closure מתעדכן אינקרמנטלית בכל insertCategory, אז אין צורך
      // ב-rebuild גלובלי כאן גם כשהוספו קטגוריות חדשות.

      // בסריקה ממוקדת רשימת התיקיות לא השתנתה — אין תיקיות שהוסרו לנקות.
      if (onlyFolderPath == null) {
        for (final filePath in scanFailures.paths.toList()) {
          if (!customFolders.any(
            (folder) => _isPathInsideFolder(filePath, folder.path),
          )) {
            scanFailures.set(filePath, null);
          }
        }
        await pruneRemovedCustomFoldersFromDatabase(customFolders);
      }

      // כיבוי "הוסף למסד הנתונים" ומחיקת ספרים משחררים דפים ב-user_books.db
      // אך לא מקטינים את הקובץ. הכיווץ מדלג על עצמו כשאין מספיק פנוי.
      await _compactCustomFoldersDb();

      _reportProgress(1.0, 'הסנכרון הושלם');
      try {
        scanFailures.save();
      } on sqlite3.SqliteException catch (error, stackTrace) {
        _log.warning('Could not save scan failure cache', error, stackTrace);
      }
    } catch (e, stackTrace) {
      _log.severe('Error during sync', e, stackTrace);
      errors.add(SettingsMessages.customFolderSyncFailed);
    } finally {
      _isSyncing = false;
      stopwatch.stop();
    }

    final result = FileSyncResult(
      addedBooks: addedBooks,
      updatedBooks: updatedBooks,
      addedCategories: addedCategories,
      skippedFiles: skippedFiles,
      errors: errors,
      duration: stopwatch.elapsed,
      updatedBookIds: updatedBookIds,
    );

    _log.info('Sync completed: $result');
    return result;
  }

  Future<bool> _storedBookLocationOverlaps(
    String filePath,
    String title,
    String currentFolderPath,
    List<CustomFolder> folders,
  ) async {
    final currentRoot = _normalizeFolderPath(currentFolderPath);
    final repo = UserContentRepository(_customFoldersRepo.database);
    for (final other in folders) {
      if (_normalizeFolderPath(other.path) == currentRoot ||
          !_isPathInsideFolder(filePath, other.path)) {
        continue;
      }
      if (other.addToDatabase) return true;

      // כיבוי שמירה במסד לא ממיר עותק עצמאי שקובץ המקור שלו כבר נמחק.
      final stored = await repo.storedBooksInFolder(
        title,
        categoryPath: [
          'ספרים אישיים',
          other.name,
          ..._parsePathToCategories(filePath, other.path),
        ],
        sourceName: _buildCustomFolderSourceName(other.path),
      );
      if (stored.isNotEmpty) return true;
    }
    return false;
  }

  /// Find new or updated files to sync to the database
  /// Returns all supported files - the processing logic will determine if they should be added or updated
  Future<List<String>> _findNewFiles(
    String basePath,
    Set<String> unlistedFailures,
  ) async {
    final newFiles = <String>[];
    final dir = Directory(basePath);
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) {
        if (unlistedFailures.isNotEmpty) {
          unlistedFailures.remove(_normalizeFolderPath(entity.path));
        }
        if (isHiddenOrSystem(entity.path)) continue;
        if (await isSupportedBookFileByContent(entity.path)) {
          newFiles.add(entity.path);
          _log.fine('Found file to process: ${path.basename(entity.path)}');
        }
      }
    }

    return newFiles;
  }

  /// Parse file path to extract category hierarchy
  List<String> _parsePathToCategories(String filePath, String basePath) {
    // Normalize paths
    final normalizedFile = path.normalize(filePath);
    final normalizedBase = path.normalize(basePath);

    // Get relative path
    String relativePath;
    if (normalizedFile.startsWith(normalizedBase)) {
      relativePath = normalizedFile.substring(normalizedBase.length);
      if (relativePath.startsWith(path.separator)) {
        relativePath = relativePath.substring(1);
      }
    } else {
      return [];
    }

    // Split into parts and remove the filename
    final parts = path.split(relativePath);
    if (parts.isEmpty) return [];

    // Remove the filename (last part)
    return parts.sublist(0, parts.length - 1);
  }

  /// Report progress to callback
  void _reportProgress(double progress, String message) {
    onProgress?.call(progress, message);
    _log.fine('Progress: ${(progress * 100).toStringAsFixed(1)}% - $message');
  }
}

/// Result of processing a single file
class _FileProcessResult {
  final bool wasAdded;
  final bool wasUpdated;
  final int categoriesCreated;

  /// מזהה הספר הקיים שעודכן (כאשר [wasUpdated] פעיל).
  final int? updatedBookId;

  const _FileProcessResult({
    required this.wasAdded,
    required this.wasUpdated,
    this.categoriesCreated = 0,
    this.updatedBookId,
  });
}

/// קאשים לסריקת תיקייה אחת: תמונת-מצב של הספרים מה-DB, שמות source ופתרונות
/// שרשרת קטגוריות — במקום כמה שאילתות DB לכל קובץ.
class _FolderScanCaches {
  _FolderScanCaches(List<Book> books)
    : booksByKey = {
        for (final book in books)
          '${book.categoryId}|${book.title}|'
                  '${(book.fileType ?? '').toLowerCase()}':
              book,
      };

  /// מפתח: `categoryId|title|fileType` — זהה לבדיקת הקיום המקורית.
  final Map<String, Book> booksByKey;

  final Map<int, String?> _sourceNamesById = {};
  final Map<String, int> _sourceIdsByName = {};

  Future<int> sourceIdFor(String name, SeforimRepository repo) async =>
      _sourceIdsByName[name] ??= await repo.insertSource(name, -1);

  final Map<String, ({int categoryId, int categoriesCreated})> categoryChains =
      {};

  Future<String?> sourceNameById(int sourceId, SeforimRepository repo) async {
    if (_sourceNamesById.containsKey(sourceId)) {
      return _sourceNamesById[sourceId];
    }
    return _sourceNamesById[sourceId] = (await repo.getSourceById(
      sourceId,
    ))?.name;
  }
}

typedef _ScanFailureSignature = ({
  int size,
  int modified,
  int changed,
  String version,
});

String _scanConverterVersion(DocumentFormat format) => [
  const String.fromEnvironment('OTZARIA_BUILD_COMMIT'),
  converterVersionFor(format),
  // מנוע ההמרה ל-WBK תלוי בתוכן הקובץ.
  if (format == DocumentFormat.wbk) ...[
    converterVersionFor(DocumentFormat.doc),
    converterVersionFor(DocumentFormat.docx),
  ],
].join(':');

_ScanFailureSignature _scanFailureSignature(FileStat stat, String version) => (
  size: stat.size,
  modified: stat.modified.millisecondsSinceEpoch,
  changed: stat.changed.millisecondsSinceEpoch,
  version: version,
);

/// כשלים שכבר דווחו, עם עדכון אטומי בסוף הסריקה.
class _ScanFailures {
  _ScanFailures(this._db, {required this.rememberNew});

  final sqlite3.Database _db;
  final bool rememberNew;
  late final Map<String, _ScanFailureSignature> _failures = {
    for (final row in _db.select(
      'SELECT path, fileSize, lastModified, fileChanged, converterVersion '
      'FROM user_scan_failure',
    ))
      row['path'] as String: (
        size: row['fileSize'] as int,
        modified: row['lastModified'] as int,
        changed: row['fileChanged'] as int,
        version: row['converterVersion'] as String,
      ),
  };
  final _pending = <String, _ScanFailureSignature?>{};

  Iterable<String> get paths => _failures.keys;
  _ScanFailureSignature? operator [](String path) => _failures[path];

  void set(String path, _ScanFailureSignature? state) {
    if (_failures[path] == state) return;
    if (state == null) {
      _failures.remove(path);
    } else {
      _failures[path] = state;
    }
    _pending[path] = state;
  }

  void save() {
    if (_pending.isEmpty) return;
    withTransaction(_db, () {
      for (final MapEntry(key: path, value: state) in _pending.entries) {
        if (state == null) {
          _db.execute('DELETE FROM user_scan_failure WHERE path = ?', [path]);
        } else {
          _db.execute(
            'INSERT OR REPLACE INTO user_scan_failure '
            '(path, fileSize, lastModified, fileChanged, converterVersion) '
            'VALUES (?, ?, ?, ?, ?)',
            [path, state.size, state.modified, state.changed, state.version],
          );
        }
      }
    });
  }
}

typedef _PersonalFolderBook = ({int order, Book book, bool legacy});

/// תמונת-מצב של עץ הספרים האישיים לסנכרון אחד — נבנית פעם אחת ומשותפת לכל
/// ה-prune-ים של התיקיות, במקום סריקת עץ נפרדת לכל תיקייה.
class _PersonalBooksSnapshot {
  final int? personalCategoryId;
  final Map<String, List<_PersonalFolderBook>> _booksBySource;

  const _PersonalBooksSnapshot({
    required this.personalCategoryId,
    required this._booksBySource,
  });

  Iterable<_PersonalFolderBook> booksForSource(String sourceName) sync* {
    final direct = _booksBySource[sourceName] ?? const <_PersonalFolderBook>[];
    final legacy = _booksBySource[CustomFolderSource.legacyExternalSourceName];
    if (legacy == null) {
      yield* direct;
      return;
    }

    // שתי הרשימות נבנו בסדר הקטגוריות והספרים המקורי.
    var nextDirect = 0;
    for (final candidate in legacy) {
      while (nextDirect < direct.length &&
          direct[nextDirect].order < candidate.order) {
        yield direct[nextDirect++];
      }
      yield candidate;
    }
    while (nextDirect < direct.length) {
      yield direct[nextDirect++];
    }
  }
}
