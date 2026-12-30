import 'dart:async';

import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, debugPrint, visibleForTesting;
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/data_providers/book_text_reader.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/book_read.dart';
import 'package:otzaria/migration/database/journal_mode.dart';
import 'package:otzaria/migration/models/model_adapters.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart'
    show SeforimBackend;
import 'package:otzaria/migration/models/toc_entry.dart' as db_models;
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' show SqliteException;

/// A data provider that manages SQLite database operations for the library.
///
/// This class handles all database related operations including:
/// - Reading book content from the database
/// - Managing the library structure (categories and books)
/// - Providing table of contents functionality
/// - Falling back to file system when data is not in database
class SqliteDataProvider {
  late SeforimRepository _repository;
  // לא late: ה-getter dbPath עשוי להיקרא לפני initialize.
  String _dbPath = '';
  bool _isInitialized = false;
  Future<void>? _initializationFuture;
  final _repositoryChanges = ValueNotifier<SeforimRepository?>(null);

  /// המאגר הפעיל; משתנה גם כשהחיבור נסגר לצורך החלפת הספרייה.
  ValueListenable<SeforimRepository?> get repositoryChanges =>
      _repositoryChanges;
  int? _unsupportedDbSchemaVersion;

  /// Singleton instance
  static SqliteDataProvider? _instance;

  SqliteDataProvider._();

  static SqliteDataProvider get instance {
    _instance ??= SqliteDataProvider._();
    return _instance!;
  }

  /// Factory לבדיקות בלבד: יוצר provider עם repository מוזרק ומסומן כמאותחל.
  @visibleForTesting
  factory SqliteDataProvider.withRepository(SeforimRepository repository) {
    final provider = SqliteDataProvider._();
    provider._repository = repository;
    provider._isInitialized = true;
    provider._repositoryChanges.value = repository;
    return provider;
  }

  /// Initializes the database connection
  Future<void> initialize() async {
    if (_isInitialized) {
      return;
    }

    // קוראים ממתינים לחיבור ה-RO, בלי לפתוח אותו במהלך כתיבה חיצונית.
    if (_activeWriteSessions > 0) {
      await _waitForExternalWrite();
      // אם החיבור נפתח מחדש — סיימנו. אם עדיין יש session פעיל (חפיפה או
      // השתהות מעבר לתקרה) — מוותרים זמנית. אחרת נופלים לאתחול הרגיל למטה.
      if (_isInitialized || _activeWriteSessions > 0) {
        return;
      }
    }

    // If initialization already started, await the same future
    if (_initializationFuture != null) {
      return _initializationFuture!;
    }

    _initializationFuture = _initializeInternal();

    try {
      await _initializationFuture;
    } finally {
      _initializationFuture = null;
    }
  }

  Future<void> _initializeInternal() async {
    // Use centralized database path
    _dbPath = DatabaseConstants.getDatabasePath();
    _unsupportedDbSchemaVersion = null;

    // Check if database file exists
    final dbFile = File(_dbPath);
    if (!await dbFile.exists()) {
      // Database will be created when first book is migrated
      return;
    }

    // seforim.db נפתח read-only. עדכון הספרייה מחליף את הקובץ (או מחיל patch)
    // דרך [closeForExternalWrite]/[reopenAfterExternalWrite]. לפני הפתיחה
    // ה-read-only יש לוודא שהקובץ אינו במצב WAL — אחרת SQLite לא יוכל לפתוח
    // אותו ללא יצירת קובצי -wal/-shm (שדורשים הרשאת כתיבה).
    if (!keepWalJournal) await normalizeJournalModeForReadOnly(_dbPath);

    late final MyDatabase database;
    database = MyDatabase.withPath(
      _dbPath,
      readOnly: true,
      official: true,
      // פתיחה ראשונה היא חלק מ-_initializationFuture, שסגירה כבר ממתינה לו.
      // אחרי פרסום המאגר ה-worker אחראי לניקוז הקריאות לפני כתיבה חיצונית.
      runBackgroundCapabilitiesProbe: (probe) =>
          identical(repository?.database, database)
          ? DbReadWorker.runMetadataOnFreshIsolate(probe)
          : Isolate.run(probe, debugName: 'DbCapabilitiesProbe'),
      bookReadDelegate: (operation, arguments, {required includeRelations}) =>
          _readBooks(
            database,
            operation,
            arguments,
            includeRelations: includeRelations,
          ),
    );
    try {
      // מסד בסכמה חדשה משגרסה זו קוראת נחסם כולו, ולא נכשל ספר אחר ספר.
      final schema = await database.readDbSchemaVersion();
      if (schema != null &&
          schema > DatabaseConstants.readableDbSchemaVersion) {
        _unsupportedDbSchemaVersion = schema;
        return;
      }
      _repository = SeforimRepository(database);
      await _repository.ensureInitialized();
      _isInitialized = true;
      _canReopenAfterClose = true;
      DbReadWorker.allowReopen();
      if (_externalWriteGate == null) {
        _repositoryChanges.value = _repository;
      }
    } on SqliteException catch (e) {
      // SQLITE_CANTOPEN (code 14) on Android: clear a stale keyDbEffectivePath
      // so the library path is re-resolved on the next check.
      if (Platform.isAndroid && e.resultCode == 14) {
        debugPrint(
          '[SqliteDataProvider] SQLITE_CANTOPEN on Android — '
          'clearing keyDbEffectivePath to trigger library-selection flow.',
        );
        await Settings.setValue(SettingsRepository.keyDbEffectivePath, '');
        // Do NOT rethrow: returning without _isInitialized = true causes the
        // app to treat the DB as missing and show the empty-library screen.
        return;
      }
      debugPrint('Error initializing SQLite database: $e');
      rethrow;
    } catch (e) {
      debugPrint('Error initializing SQLite database: $e');
      rethrow;
    } finally {
      if (!_isInitialized) database.retire();
    }
  }

  @visibleForTesting
  bool get debugIsInitializing => _initializationFuture != null;

  Future<Object?> _readBooks(
    MyDatabase database,
    BookReadOperation operation,
    List<Object?> arguments, {
    required bool includeRelations,
  }) async {
    void requireActiveDatabase() {
      if (!identical(repository?.database, database)) {
        throw const DbReadWorkerSuspended();
      }
    }

    requireActiveDatabase();
    final result = await DbReadWorker.readBooks(
      database.path,
      operation,
      arguments,
      includeRelations: includeRelations,
    );
    requireActiveDatabase();
    return result;
  }

  /// Checks if the database is initialized and ready
  bool get isInitialized => _isInitialized;

  /// חיבור שהיה פעיל וניתן לפתוח מחדש, כל עוד לא נסגר ליציאה מהתהליך.
  bool get canReopenAfterClose => _canReopenAfterClose;
  bool _canReopenAfterClose = false;

  /// Closes the database connection to free resources
  /// [forAppExit] לא ממתין ל-worker עסוק: התהליך מסתיים ממילא.
  Future<void> dispose({bool forAppExit = false}) async {
    if (forAppExit) _canReopenAfterClose = false;
    if (forAppExit) return _dispose(waitForWorker: false, forAppExit: true);
    // קוראי צורת הדף מחזיקים את הקובץ: נסגרים בהשהיה, ותצוגות פתוחות נבנות מחדש.
    await TalmudDafRepository.withLibraryReadHold(() async {
      await TalmudDafAvailability.waitForReads();
      try {
        await _initializationFuture;
      } finally {
        await _dispose(waitForWorker: true);
      }
    });
  }

  Future<void> _dispose({
    required bool waitForWorker,
    bool forAppExit = false,
  }) async {
    // אחרי החלפת ספרייה החסימה נבדקת מחדש רק בפתיחה הבאה.
    _unsupportedDbSchemaVersion = null;
    if (_isInitialized) {
      final search = SeforimBackend.instance;
      if (forAppExit) {
        // מצב המשתמש נשמר אחרי הסגירה הזו, ואסור שמנוע עסוק יעכב אותו
        search.closeForAppExit();
      } else {
        // the search engine reads this connection; the next search opens it again
        await search.close();
      }
      _repository.database.retire(reason: const DbReadWorkerSuspended());
      _isInitialized = false;
      _repositoryChanges.value = null;
    }
    // ה-worker פותח לפי הנתיב של החיבור הזה, ולכן לא יחזיק את הקובץ אחריו.
    try {
      await DbReadWorker.closeConnectionIfRunning(wait: waitForWorker);
    } on DbReadWorkerBusy catch (_, stackTrace) {
      Error.throwWithStackTrace(
        LibraryDbNotReleased(LibraryMessages.libraryDbBusy),
        stackTrace,
      );
    }
  }

  /// מספר ה-write-sessions הפעילים. כשהוא > 0 חיבור ה-RO סגור ו-[initialize]
  /// לא יפתח אותו מחדש (כדי לא להתנגש עם חיבור ה-RW). יורד רק לאחר שה-session
  /// פתח מחדש את ה-RO.
  int _activeWriteSessions = 0;

  /// סשן כתיבה חיצוני מונע זמנית פתיחה של חיבור הקריאה.
  bool get isClosedForExternalWrite => _activeWriteSessions > 0;

  /// gate לכתיבה חיצונית (isolate סנכרון/generator) — נוצר ב-
  /// [closeForExternalWrite] ומושלם ב-[reopenAfterExternalWrite]. קוראים
  /// מקבילים ממתינים עליו ב-[initialize] במקום לקבל null, כדי שספרים/מפרשים
  /// לא ייטענו ריקים כשקריאת רקע מתנגשת עם חלון הסנכרון בעלייה.
  Completer<void>? _externalWriteGate;

  /// אורך פעימת המתנה בודדת ל-gate ב-[initialize]. ההמתנה מתעוררת מיד כש-
  /// reopen משלים את ה-gate; התקרה כאן רק מבטיחה שקורא לא ייתקע לנצח אם
  /// reopen מתעכב/מתפספס. ניתן לעקיפה בטסטים דרך [debugSetExternalWriteWait].
  Duration _externalWriteWaitPollInterval = const Duration(seconds: 2);

  /// מספר פעימות מרבי להמתנה ל-gate. מכפלת [_externalWriteWaitPollInterval]
  /// נותנת את תקרת ההמתנה הכוללת (כיום ~30ש') — מספיק ארוך לסנכרון לגיטימי
  /// בעלייה, ועדיין חוסם קיפאון לצמיתות בדליפת session.
  int _maxExternalWriteWaitPolls = 15;

  /// מוצב ב-[LibraryAccessGate] לכל משך החלפת הספרייה. ייבוא או הורדה מחדש
  /// סוגרים את המסד לדקות, ולכן קוראים ממתינים בלי תקרת הדליפה.
  bool libraryReplacing = false;

  /// מוצב בזמן ש-patch מוחל במצב WAL והקוראים פתוחים: נרמול ל-DELETE בפתיחת
  /// קורא היה מבטל את ה-WAL לפני שהכותב התחיל.
  bool keepWalJournal = false;

  /// עקיפת פרמטרי ההמתנה ל-gate בטסטים בלבד, כדי לבדוק את חסימת הקיפאון
  /// בלי להמתין את התקרה המלאה (~30ש').
  @visibleForTesting
  void debugSetExternalWriteWait({Duration? pollInterval, int? maxPolls}) {
    if (pollInterval != null) _externalWriteWaitPollInterval = pollInterval;
    if (maxPolls != null) _maxExternalWriteWaitPolls = maxPolls;
  }

  Future<bool> _waitForExternalWrite() async {
    for (var polls = 0; ; polls++) {
      final gate = _externalWriteGate;
      if (gate == null) return true;
      if (polls >= _maxExternalWriteWaitPolls && !libraryReplacing) {
        debugPrint(
          '[SqliteDataProvider] קורא חרג מתקרת ההמתנה לכתיבה חיצונית '
          '($_activeWriteSessions סשנים פעילים).',
        );
        return false;
      }
      try {
        await gate.future.timeout(_externalWriteWaitPollInterval);
      } on TimeoutException {
        continue;
      }
    }
  }

  /// סוגר את חיבור ה-RO לפני שאיזולייט חיצוני (diff-sync / background sync)
  /// פותח את seforim.db לכתיבה, כדי שלא תתפוס נעילת קובץ מתנגשת.
  ///
  /// מסמן כתיבה חיצונית פעילה כדי ש-[initialize] של קוראים מקבילים לא יפתח
  /// חיבור RO מתנגש בזמן שהאיזולייט כותב.
  /// יש לקרוא ל-[reopenAfterExternalWrite] לאחר שהאיזולייט סיים.
  /// זורק [StateError] אם שחרור ה-handle של ה-worker לא אומת.
  /// [releaseOnFailure]=false משאיר את השער סגור גם כשהשחרור נכשל; הקורא
  /// חייב אז לקרוא ל-[reopenAfterExternalWrite] בעצמו.
  Future<void> closeForExternalWrite({bool releaseOnFailure = true}) async {
    // נוצר *לפני* הגדלת המונה, כך שקורא מקביל שיראה _activeWriteSessions > 0
    // תמיד יראה גם gate להמתין עליו.
    _externalWriteGate ??= Completer<void>();
    _activeWriteSessions++;
    try {
      await TalmudDafRepository.holdForLibraryWrite();
      await TalmudDafAvailability.waitForReads();
      TalmudDafAvailability.invalidate();
      await SeforimBackend.instance.holdForExternalWrite();
      try {
        await _initializationFuture;
      } finally {
        // גם אתחול שכבר התחיל חייב לשחרר את החיבור לפני האישור.
        await _dispose(waitForWorker: false);
      }
      final findRefReleased = await FindRefDbIsolate.suspendForExternalWrite();
      final readWorkerReleased = await DbReadWorker.suspendForExternalWrite();
      if (!findRefReleased || !readWorkerReleased) {
        throw findRefReleased
            ? DbReadWorkerNotReleased(LibraryMessages.libraryDbBusy)
            : LibraryDbNotReleased(LibraryMessages.libraryDbBusy);
      }
    } catch (_) {
      if (releaseOnFailure) {
        await reopenAfterExternalWrite(reopenDatabase: false);
      }
      rethrow;
    }
  }

  /// פותח מחדש את seforim.db read-only לאחר שאיזולייט חיצוני סיים לכתוב.
  ///
  /// [reopenDatabase] כבוי כאשר מסך הייבוא כבר קבע את נתיב/תקינות הספרייה;
  /// החיבור ייפתח עצל בקריאה הבאה, אחרי שההחלפה הושלמה במלואה.
  Future<void> reopenAfterExternalWrite({bool reopenDatabase = true}) async {
    if (_activeWriteSessions > 0) {
      _activeWriteSessions--;
    }
    // אם עדיין יש כתיבה חיצונית פעילה (close-ים חופפים), אסור לפתוח מחדש
    // עכשיו — חיבור ה-RW האחר עדיין כותב. נפתח רק כשהאחרון מסיים.
    if (_activeWriteSessions > 0) {
      return;
    }
    TalmudDafRepository.resumeAfterLibraryWrite();
    TalmudDafAvailability.invalidate();
    try {
      if (reopenDatabase) {
        // המונה כבר 0, ולכן initialize() לא ייכנס לבלוק ההמתנה ל-gate (אין
        // deadlock), ומנגנון _initializationFuture מונע פתיחה כפולה מול קורא מקביל.
        await initialize();
      }
    } finally {
      // ב-finally: worker שנשאר מושהה אחרי כשל פתיחה יחזיר שגיאה לכל TOC
      // וקטלוג עד סוף ה-session.
      await FindRefDbIsolate.resumeAfterExternalWrite();
      await DbReadWorker.resumeAfterExternalWrite();
      SeforimBackend.instance.releaseExternalWriteHold(
        reopened: reopenDatabase && _isInitialized,
      );
      _repositoryChanges.value = repository;
      // משחררים את הקוראים הממתינים. ה-finally מבטיח שחרור גם אם הפתיחה-מחדש
      // נכשלה (אחרת היו נתקעים לנצח).
      final gate = _externalWriteGate;
      _externalWriteGate = null;
      if (gate != null && !gate.isCompleted) {
        gate.complete();
      }
    }
  }

  /// מחזיר הגבלות מהמאגר הפעיל, גם כשקריאה נקטעת בהחלפת המסד.
  Future<BookProtectionTables?> getBookProtectionTables() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!await _waitForExternalWrite()) return null;
      if (!_isInitialized) await initialize();
      if (_externalWriteGate != null) continue;

      final current = repository;
      try {
        final tables = await current?.getBookProtectionTables();
        if (_externalWriteGate == null && identical(current, repository)) {
          return tables;
        }
      } on DbReadWorkerSuspended {
        if (_externalWriteGate == null && identical(current, repository)) {
          rethrow;
        }
      }
    }
    return null;
  }

  /// Retrieves quick preview of a book (40 lines around position) for instant display
  Future<String?> getBookQuickPreview(
    String title,
    int currentLine, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) async {
    if (!_isInitialized) {
      await initialize();
    }
    if (!_isInitialized) return null;

    try {
      final resolvedBook = await _resolveBookRecord(
        title,
        categoryId: categoryId,
        fileType: fileType,
        preferSource: preferSource,
      );
      if (resolvedBook == null || resolvedBook.book.totalLines <= 0) {
        return null;
      }
      final book = resolvedBook.book;

      // Load 10 lines before and 10 after (20 total)
      final startLine = (currentLine - 10).clamp(0, book.totalLines - 1);
      final endLine = (currentLine + 10).clamp(0, book.totalLines - 1);

      return (await _lineTexts(resolvedBook, startLine, endLine)).join('\n');
    } catch (e, st) {
      debugPrint(
        '[SqliteDataProvider] getBookQuickPreview failed for '
        '"$title": $e\n$st',
      );
      return null;
    }
  }

  /// [throwReadErrors] מבדיל בין כשל קריאה לספר חסר או ריק.
  Future<({int startLine, int endLine, int totalLines, String text})?>
  getBookTextRangeFromDb(
    String title, {
    required int startLine,
    required int endLine,
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
    bool throwReadErrors = false,
    bool requireLines = false,
  }) async {
    if (!_isInitialized) {
      await initialize();
    }
    if (!_isInitialized) {
      if (throwReadErrors && isClosedForExternalWrite) {
        throw const DbReadWorkerSuspended();
      }
      return null;
    }

    try {
      final resolvedBook = await _resolveBookRecord(
        title,
        categoryId: categoryId,
        fileType: fileType,
        preferSource: preferSource,
      );
      if (resolvedBook == null || resolvedBook.book.totalLines <= 0) {
        return null;
      }
      final book = resolvedBook.book;

      final normalizedStart = startLine.clamp(0, book.totalLines - 1);
      final normalizedEnd = endLine.clamp(normalizedStart, book.totalLines - 1);
      final lines = await _lineTexts(
        resolvedBook,
        normalizedStart,
        normalizedEnd,
      );
      if (requireLines && lines.isEmpty) return null;
      return (
        startLine: normalizedStart,
        endLine: normalizedEnd,
        totalLines: book.totalLines,
        text: lines.join('\n'),
      );
    } on DbReadWorkerBusy {
      rethrow;
    } catch (e, st) {
      if (throwReadErrors) rethrow;
      debugPrint(
        '[SqliteDataProvider] getBookTextRangeFromDb failed for '
        '"$title": $e\n$st',
      );
      return null;
    }
  }

  /// טקסט הספר מהמסד; [emptyWhenNoLines] מבדיל ספר קיים שהתרוקן מכשל קריאה.
  Future<String?> getBookTextFromDb(
    String title, [
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
    bool emptyWhenNoLines = false,
  ]) async {
    if (!_isInitialized) {
      await initialize();
    }
    if (!_isInitialized) return null;

    try {
      final resolvedBook = await _resolveBookRecord(
        title,
        categoryId: categoryId,
        fileType: fileType,
        preferSource: preferSource,
      );
      if (resolvedBook == null) return null;
      final text = await BookTextReader.text(
        resolvedBook.repository,
        resolvedBook.book,
      );
      // מסד חסר אינו ספר שהתרוקן, גם כשקיים ספר בשם זהה במקור אחר.
      if (emptyWhenNoLines &&
          resolvedBook.source != preferSource &&
          (text == null || text.isEmpty)) {
        return null;
      }
      return text ?? (emptyWhenNoLines ? '' : null);
    } on DbReadWorkerBusy {
      rethrow;
    } catch (e, st) {
      debugPrint(
        '[SqliteDataProvider] getBookTextFromDb failed for '
        '"$title": $e\n$st',
      );
      return null;
    }
  }

  /// כמו [getBookTextFromDb], אבל כבייטים גולמיים (UTF-8 כפי שמאוחסן),
  /// מאוחים ב-`\n` — מסלול האינדוקס מעביר אותם למנוע כמות-שהם
  /// (addTextBookBytes) בלי פענוח ל-String וקידוד חוזר על גשר ה-FFI.
  /// [officialBookId] — ה-id ב-seforim.db כשהשורות נקראו משם, אחרת null.
  /// [userBookId] — כמוהו ב-user_books.db, רק לספר שתוכנו בשורות ולא בקובץ;
  /// [attachedBookId] — במסד מצורף. כולם null כששורה מכילה `\n`: מספרי
  /// השורות במנוע לא יתאימו לרשומות.
  Future<
    ({
      Uint8List bytes,
      int? officialBookId,
      int? userBookId,
      int? attachedBookId,
    })?
  >
  getBookTextBytesFromDb(
    String title, [
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  ]) async {
    if (!_isInitialized) {
      await initialize();
    }
    if (!_isInitialized) return null;

    try {
      final resolvedBook = await _resolveBookRecord(
        title,
        categoryId: categoryId,
        fileType: fileType,
        preferSource: preferSource,
      );
      if (resolvedBook == null) return null;

      final read = await BookTextReader.bytes(
        resolvedBook.repository,
        resolvedBook.book,
      );
      if (read == null || read.bytes.isEmpty) return null;
      final book = resolvedBook.book;
      final source = resolvedBook.source;
      final rowsAreLines = !read.rowHasNewline;
      return (
        bytes: read.bytes,
        officialBookId: source.isOfficial && rowsAreLines ? book.id : null,
        // שורות ספר מקובץ נבנות בסריקה, והתצוגה קוראת את הקובץ עצמו.
        userBookId: source.isUser && rowsAreLines && !book.isFileBacked
            ? book.id
            : null,
        attachedBookId: source.isAttached && rowsAreLines ? book.id : null,
      );
    } on DbReadWorkerBusy {
      rethrow;
    } catch (e, st) {
      debugPrint(
        '[SqliteDataProvider] getBookTextBytesFromDb failed for '
        '"$title": $e\n$st',
      );
      return null;
    }
  }

  /// Retrieves the table of contents of a book from the database
  Future<List<TocEntry>?> getBookTocFromDb(
    String title, [
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  ]) async {
    if (!_isInitialized) {
      await initialize();
    }
    if (!_isInitialized) return null;

    try {
      final resolvedBook = await _resolveBookRecord(
        title,
        categoryId: categoryId,
        fileType: fileType,
        preferSource: preferSource,
      );
      if (resolvedBook == null) return null;
      return await readBookTocTree(resolvedBook);
    } catch (e, st) {
      debugPrint(
        '[SqliteDataProvider] getBookTocFromDb failed for '
        '"$title": $e\n$st',
      );
      return null;
    }
  }

  /// Gets the repository instance (for advanced operations)
  SeforimRepository? get repository => _isInitialized ? _repository : null;

  /// סכמת המסד כשהוא חדש מ-[DatabaseConstants.readableDbSchemaVersion] ולכן
  /// לא נפתח; null כשהמסד נפתח או שלא נבדק.
  int? get unsupportedDbSchemaVersion => _unsupportedDbSchemaVersion;

  /// ממתין להכרעת הסכמה כשהמסד טרם נפתח. כשל פתיחה אחר משאיר
  /// את מסלול הקבצים החלופי זמין.
  FutureOr<bool> checkUnsupportedDbSchema() {
    if (_isInitialized || _unsupportedDbSchemaVersion != null) {
      return _unsupportedDbSchemaVersion != null;
    }
    if (_initializationFuture == null &&
        (!Settings.isInitialized ||
            ((Settings.getValue<String>(SettingsRepository.keyLibraryPath) ??
                        '')
                    .isEmpty &&
                (Settings.getValue<String>(
                          SettingsRepository.keyDbEffectivePath,
                        ) ??
                        '')
                    .isEmpty))) {
      return false;
    }
    return initialize().then(
      (_) => _unsupportedDbSchemaVersion != null,
      onError: (Object error) {
        debugPrint('⚠️ אתחול מסד הספרייה נכשל: $error');
        return false;
      },
    );
  }

  /// Gets the database path
  String get dbPath => _dbPath;

  /// Checks if database file exists
  Future<bool> databaseExists() async {
    final dbFile = File(_dbPath);
    return await dbFile.exists();
  }

  /// השורות [start]..[end] כטקסט אחד; seforim.db מפוענח ב-[DbReadWorker].
  Future<List<String>> _lineTexts(
    ResolvedDbBookRecord resolved,
    int start,
    int end,
  ) async {
    if (!resolved.source.isOfficial) {
      final lines = await resolved.repository.getLines(
        resolved.book.id,
        start,
        end,
      );
      return [for (final line in lines) line.content];
    }
    final lines = await DbReadWorker.lines(
      _dbPath,
      resolved.book.id,
      start,
      end,
    );
    return [for (final line in lines) line.content];
  }

  Future<ResolvedDbBookRecord?> _resolveBookRecord(
    String title, {
    int? categoryId,
    String? fileType,
    BookSource preferSource = BookSource.official,
  }) async {
    return await BookDatabaseResolver.resolveBook(
      title: title,
      categoryId: categoryId,
      fileType: fileType,
      preferSource: preferSource,
    );
  }
}

/// עץ כותרות לפי מזהה ומסד שכבר אומתו.
Future<List<TocEntry>> readBookTocTree(
  ResolvedDbBookRecord resolvedBook,
) async {
  final migrationTocEntries = await readBookTocEntries(
    resolvedBook.repository,
    resolvedBook.book.id,
  );

  final Map<int, TocEntry> idToEntry = {};
  final List<TocEntry> rootEntries = [];

  for (final migrationToc in migrationTocEntries) {
    TocEntry? parent;
    if (migrationToc.parentId != null) {
      parent = idToEntry[migrationToc.parentId];
    }

    final otzariaToc = migrationTocToOtzariaToc(migrationToc, parent);
    idToEntry[migrationToc.id] = otzariaToc;

    if (parent != null) {
      parent.children.add(otzariaToc);
    } else {
      rootEntries.add(otzariaToc);
    }
  }

  return rootEntries;
}

/// ערכי ה-TOC של [bookId]. TOC יכול למנות אלפי שורות, ולכן אינו נקרא ב-UI
/// isolate: מסדים מצורפים ב-worker שלהם, וספרי משתמש ב-isolate חד-פעמי.
Future<List<db_models.TocEntry>> readBookTocEntries(
  SeforimRepository repository,
  int bookId,
) async {
  final database = repository.database;
  if (database.isOfficial) {
    return (await FindRefDbIsolate.instance()).getBookTocEntries(bookId);
  }
  if (database.isUntrusted) {
    final target = database.readOnlyTarget;
    final fingerprint = AttachedLibraryRegistry.instance.libraries
        .where((library) => library.path == target.path)
        .firstOrNull
        ?.fingerprint;
    return AttachedFindRefWorker.instance.run(
      target.path,
      immutable: target.immutable,
      version: fingerprint == null
          ? ''
          : '${fingerprint.size}:${fingerprint.modifiedMs}',
      job: _bookTocJob(bookId),
    );
  }
  final userBooks = UserBooksDatabaseHolder.instance;
  if (!identical(userBooks.repositoryIfInitialized, repository)) {
    return database.tocDao.selectByBookIdInIsolate(bookId);
  }
  // הסגירה של user_books.db ממתינה לקריאה, כדי שהחיבור הזמני לא יחזיק את הקובץ.
  var entries = const <db_models.TocEntry>[];
  await userBooks.trackRead(() async {
    entries = await database.tocDao.selectByBookIdInIsolate(bookId);
  });
  return entries;
}

AttachedDbJob<List<db_models.TocEntry>> _bookTocJob(int bookId) =>
    (repository) => repository.getBookTocs(bookId);
