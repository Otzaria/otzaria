import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../models/progress_model.dart';
import '../models/book_model.dart';
import '../models/error_model.dart';
import '../models/mishnah_progress_record.dart';
import '../services/progress_service.dart';

/// Events emitted when significant progress milestones are reached
enum CompletionEventType {
  bookCompleted,
  reviewCycleCompleted,
}

class CompletionEvent {
  final CompletionEventType type;
  final int? bookId;
  final int? reviewCycleNumber;

  const CompletionEvent(
    this.type, {
    this.bookId,
    this.reviewCycleNumber,
  });

  @override
  String toString() {
    return 'CompletionEvent(type: $type, bookId: $bookId, review: $reviewCycleNumber)';
  }
}

/// Provider for managing user progress in Shamor Zachor.
/// All progress is keyed by book ID.
class ShamorZachorProgressProvider with ChangeNotifier {
  static final Logger _logger = Logger('ShamorZachorProgressProvider');

  final ProgressService _progressService;

  ProgressMapById _progressById = {};
  CompletionDatesByIdMap _completionDatesById = {};
  ColumnCompletionDatesMap _columnDatesById = {};

  /// הגדרות העמודות המותאמות לכל ספר (bookId → רשימת עמודות)
  Map<int, List<ProgressColumn>> _columnsByBookId = {};

  Future<void>? _progressUpdates;

  final Map<int, BookProgressSummary> _progressSummaryCache = {};
  bool _isLoading = false;
  ShamorZachorError? _error;
  bool _hasLoaded = false;
  bool _disposed = false;
  final Map<int, ShamorZachorError> _mishnahWriteErrors = {};
  final _mishnahProgressViews =
      Expando<
        ({MishnahProgressRecord record, Map<String, PageProgress> progress})
      >();
  final Map<int, BookDetails> _trackingBooks = {};
  final Map<int, BookDetails> _summaryBooks = {};

  /// מספר העמודות המרבי שניתן להגדיר לספר
  static const int maxColumns = 8;

  /// העמודות המוגדרות לספר; אם אין הגדרה מותאמת - עמודות ברירת המחדל
  List<ProgressColumn> getColumnsForBook(int bookId) =>
      _progressService.mishnahRecord(bookId)?.columns ??
      _columnsByBookId[bookId] ??
      kDefaultProgressColumns;

  List<String> _columnIdsForBook(int bookId) =>
      getColumnsForBook(bookId).map((c) => c.id).toList();

  /// משנה את שם העמודה (ה-id והמעקב נשמרים)
  Future<void> renameColumn(
    int bookId,
    String columnId,
    String newLabel,
  ) async {
    final trimmed = newLabel.trim();
    if (trimmed.isEmpty) return;
    await _updateColumns(bookId, (columns) {
      final index = columns.indexWhere((column) => column.id == columnId);
      if (index == -1) return false;
      columns[index] = columns[index].copyWith(label: trimmed);
      return true;
    });
  }

  /// מוסיף עמודת מעקב חדשה לספר.
  Future<void> addColumn(int bookId, String label) async {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return;
    await _updateColumns(bookId, (columns) {
      if (columns.length >= maxColumns) return false;
      final id = 'col_${DateTime.now().microsecondsSinceEpoch}';
      columns.add(ProgressColumn(id: id, label: trimmed));
      return true;
    });
  }

  /// מסיר עמודה וסימוניה ומשאיר לפחות עמודה אחת.
  Future<void> removeColumn(int bookId, String columnId) => _updateColumns(
    bookId,
    (columns) {
      if (columns.length <= 1) return false;
      final index = columns.indexWhere((column) => column.id == columnId);
      if (index == -1) return false;
      columns.removeAt(index);
      return true;
    },
    removedColumn: columnId,
  );

  Future<void> _updateColumns(
    int bookId,
    bool Function(List<ProgressColumn>) update, {
    String? removedColumn,
  }) => _queueProgressUpdate(() async {
    if (_progressService.hasVersionedProgress(bookId)) {
      try {
        final book = _trackingBooks[bookId];
        final record = _progressService.mishnahRecord(bookId);
        if (book == null ||
            record == null ||
            !record.matches(book) ||
            _progressService.hasPendingMishnahWrite(bookId)) {
          throw StateError('A current Mishnah view is required');
        }
        final legacyColumns = record.columns == null
            ? _progressService.readLegacyColumns(bookId)
            : null;
        final columns = List<ProgressColumn>.of(
          record.columns ?? legacyColumns!,
        );
        if (!update(columns)) return;
        final progress = record.progress;
        final dates = record.columnCompletionDates;
        if (removedColumn != null) {
          for (final item in progress.values) {
            item.removeColumn(removedColumn);
          }
          dates.remove(removedColumn);
        }
        final candidate = record.replace(
          bookId: bookId,
          progress: progress,
          columnCompletionDates: dates,
          completionDate: record.completionDate,
          lastTouchedKey: record.lastTouchedKey,
          columns: columns,
        );
        await _progressService.commitMishnahRecord(
          book,
          candidate,
          expectedLegacyColumns: legacyColumns,
          isCurrent: () =>
              !_disposed && identical(_trackingBooks[bookId], book),
        );
        _adoptMishnahRecord(bookId, candidate);
        _notify();
      } catch (error, stack) {
        _recordMishnahError(bookId, error, stack);
      }
      return;
    }

    if (_progressService.hasStoredVersionedProgress(bookId)) {
      _recordMishnahError(
        bookId,
        StateError('Chapter view was replaced by versioned progress'),
        StackTrace.current,
      );
      return;
    }
    final columns = List<ProgressColumn>.of(getColumnsForBook(bookId));
    if (!update(columns)) return;
    if (removedColumn != null) {
      final bookProgress = _progressById[bookId];
      if (bookProgress != null) {
        for (final item in bookProgress.values) {
          item.removeColumn(removedColumn);
        }
        bookProgress.removeWhere((_, progress) => progress.isEmpty);
        if (bookProgress.isEmpty) _progressById.remove(bookId);
        await _progressService.saveProgressDataById(_progressById);
      }
      if (_columnDatesById[bookId]?.remove(removedColumn) != null) {
        await _progressService.saveColumnCompletionDates(_columnDatesById);
      }
    }
    await _persistColumns(bookId, columns);
  });

  Future<void> _persistColumns(int bookId, List<ProgressColumn> columns) async {
    try {
      await _progressService.saveLegacyColumnsForBook(bookId, columns);
    } catch (error, stack) {
      if (!_progressService.hasStoredVersionedProgress(bookId)) rethrow;
      _recordMishnahError(bookId, error, stack);
      return;
    }
    _columnsByBookId[bookId] = columns;
    _invalidateSummaryCache(bookId);
    _notify();
  }

  // Stream for completion events
  final _completionEventController =
      StreamController<CompletionEvent>.broadcast();
  Stream<CompletionEvent> get completionEvents =>
      _completionEventController.stream;

  /// Check if data is currently loading
  bool get isLoading => _isLoading;

  /// Get current error, if any
  ShamorZachorError? get error => _error;
  ShamorZachorError? mishnahWriteError(int bookId) =>
      _mishnahWriteErrors[bookId];
  bool hasPendingMishnahWrite(int bookId) =>
      _progressService.hasPendingMishnahWrite(bookId);

  /// Check if progress data has been loaded
  bool get hasData => _progressById.isNotEmpty;

  void _invalidateSummaryCache(int bookId) {
    _progressSummaryCache.remove(bookId);
    _summaryBooks.remove(bookId);
  }

  void _clearSummaryCache() {
    _progressSummaryCache.clear();
    _summaryBooks.clear();
  }

  ShamorZachorProgressProvider({
    ProgressService? progressService,
  }) : _progressService = progressService ?? ProgressService();

  /// Ensures data is loaded - call this when the widget is first displayed.
  /// Idempotent: only loads once.
  Future<void> ensureLoaded() async {
    if (_disposed || _isLoading || _hasLoaded || _error != null) {
      return;
    }
    await _loadInitialProgress();
  }

  /// Retry loading after a previous failure.
  Future<void> retry() async {
    if (_isLoading) {
      return;
    }

    _error = null;
    await _loadInitialProgress();
  }

  /// Load initial progress data
  Future<void> _loadInitialProgress() async {
    if (_isLoading) return;

    _isLoading = true;
    _error = null;
    _notify();

    try {
      _progressById = await _progressService.loadProgressDataById();
      _completionDatesById = await _progressService.loadCompletionDatesById();
      _columnsByBookId = await _progressService.loadColumnsByBookId();
      _columnDatesById = await _progressService.loadColumnCompletionDates();
      for (final bookId in _progressById.keys.toList()) {
        final record = _progressService.mishnahRecord(bookId);
        if (record != null) _adoptMishnahRecord(bookId, record);
      }
      _hasLoaded = true;

      _logger.info(
        'Successfully loaded progress: ${_progressById.length} books',
      );
    } catch (e, stackTrace) {
      if (e is ShamorZachorError) {
        _error = e;
      } else {
        _error = ShamorZachorError.fromException(
          e,
          stackTrace: stackTrace,
          customMessage: 'Failed to load progress data',
        );
      }
      _logger.severe(
        'Error loading progress: ${_error!.message}',
        e,
        stackTrace,
      );
    }

    _clearSummaryCache();
    _isLoading = false;
    _notify();
  }

  /// Get progress data for a specific book by ID
  Map<String, PageProgress> getProgressForBookById(int bookId) {
    return _progressById[bookId] ?? {};
  }

  /// Get progress for a specific item by book ID
  PageProgress getProgressForItemById(
    int bookId,
    int absoluteIndex, {
    BookDetails? bookDetails,
  }) {
    if (_progressService.hasVersionedProgress(bookId)) {
      if (bookDetails == null ||
          !bookDetails.tracksMishnayot ||
          absoluteIndex < 0 ||
          absoluteIndex >= bookDetails.totalLearnableItems) {
        return PageProgress();
      }
      return _progressService
              .mishnahRecord(bookId)
              ?.progressForUnit(
                bookDetails,
                bookDetails.progressKey(absoluteIndex),
              ) ??
          PageProgress();
    }
    return _progressById[bookId]?[absoluteIndex.toString()] ?? PageProgress();
  }

  /// הפריט שסומן אחרון בספר, או null אם אין מיקום שמור.
  int? lastTouchedIndexById(int bookId, {BookDetails? bookDetails}) {
    if (!_progressService.hasVersionedProgress(bookId)) {
      return _progressService.loadLastTouchedIndex(bookId);
    }
    final record = _progressService.mishnahRecord(bookId);
    if (record == null ||
        bookDetails == null ||
        !bookDetails.tracksMishnayot ||
        record.lastTouchedKey == null ||
        !record.containsCurrentUnit(bookDetails, record.lastTouchedKey!)) {
      return null;
    }
    final index = bookDetails.learnableItems.indexWhere(
      (item) => item.sectionId == record.lastTouchedKey,
    );
    return index < 0 ? null : index;
  }

  BookDetails bookDetailsForTracking(BookDetails book) {
    final bookId = book.id;
    if (bookId == null) return book;
    final record = _progressService.mishnahRecord(bookId);
    final effective = record?.matches(book) == true
        ? book.forMishnahTracking
        : book;
    _trackingBooks[bookId] = effective;
    return effective;
  }

  bool trackingUnavailable(BookDetails book) {
    final id = book.id;
    if (id == null || !_progressService.hasVersionedProgress(id)) return false;
    return _progressService.mishnahRecord(id)?.matches(book) != true;
  }

  Map<String, PageProgress> _currentBookProgress(
    int bookId,
    BookDetails details,
  ) {
    final record = _progressService.mishnahRecord(bookId);
    if (record != null) {
      final cached = _mishnahProgressViews[details];
      if (cached != null && identical(cached.record, record)) {
        return cached.progress;
      }
      final progress = record.currentProgress(details);
      _mishnahProgressViews[details] = (record: record, progress: progress);
      return progress;
    }
    if (_progressService.hasVersionedProgress(bookId)) return {};
    final source = _progressById[bookId] ?? const <String, PageProgress>{};
    return {
      for (final item in details.learnableItems)
        item.absoluteIndex.toString(): ?source[item.absoluteIndex.toString()],
    };
  }

  void _adoptMishnahRecord(
    int bookId,
    MishnahProgressRecord record, {
    bool emitEvents = false,
  }) {
    if (_disposed) return;
    final beforeDate = _completionDatesById[bookId];
    final beforeColumns = _columnDatesById[bookId] ?? const {};
    _progressById[bookId] = record.progress;
    if (record.completionDate case final date?) {
      _completionDatesById[bookId] = date;
    } else {
      _completionDatesById.remove(bookId);
    }
    _columnDatesById[bookId] = record.columnCompletionDates;
    _mishnahWriteErrors.remove(bookId);
    _invalidateSummaryCache(bookId);
    if (!emitEvents) return;
    if (beforeDate == null && record.completionDate != null) {
      _completionEventController.add(
        CompletionEvent(
          CompletionEventType.bookCompleted,
          bookId: bookId,
        ),
      );
    }
    final columns = _columnIdsForBook(bookId);
    for (var index = 0; index < columns.length; index++) {
      final column = columns[index];
      if (!beforeColumns.containsKey(column) &&
          record.columnCompletionDates.containsKey(column)) {
        _completionEventController.add(
          CompletionEvent(
            CompletionEventType.reviewCycleCompleted,
            bookId: bookId,
            reviewCycleNumber: index + 1,
          ),
        );
      }
    }
  }

  void _recordMishnahError(int bookId, Object error, StackTrace stack) {
    if (_disposed) return;
    _logger.warning('Mishnah progress was not published', error, stack);
    _mishnahWriteErrors[bookId] = ShamorZachorError.fromException(
      error,
      stackTrace: stack,
      type: ShamorZachorErrorType.storageUnavailable,
      customMessage: 'Failed to save Mishnah progress',
    );
    _notify();
  }

  Future<bool> enableMishnahTracking(
    BookDetails chapters, {
    required bool Function() isCurrent,
  }) async {
    var saved = false;
    await _queueProgressUpdate(() async {
      final id = chapters.id;
      if (id == null) return;
      try {
        await ensureLoaded();
        if (_disposed || !_hasLoaded || !isCurrent()) {
          throw StateError('The current book changed');
        }
        if (await _progressService.retryMishnahWrite(
          chapters,
          isCurrent: () => !_disposed && isCurrent(),
        )) {
          _adoptMishnahRecord(id, _progressService.mishnahRecord(id)!);
        } else {
          final existing = _progressService.mishnahRecord(id);
          if (existing != null) {
            if (!existing.matches(chapters)) {
              throw StateError('Saved progress belongs to another catalog');
            }
          } else {
            if (_progressService.hasVersionedProgress(id)) {
              throw const FormatException('Unsupported saved progress');
            }
            final columns = _progressService.readLegacyColumns(id);
            final record = MishnahProgressRecord.fromChapters(
              chapters: chapters,
              progress: _progressById[id] ?? {},
              completionDate: _completionDatesById[id],
              columnCompletionDates: _columnDatesById[id] ?? {},
              lastTouchedIndex: _progressService.loadLastTouchedIndex(id),
              columns: columns,
            );
            await _progressService.commitMishnahRecord(
              chapters,
              record,
              expectedLegacyColumns: columns,
              isCurrent: () => !_disposed && isCurrent(),
            );
          }
          _adoptMishnahRecord(id, _progressService.mishnahRecord(id)!);
        }
        bookDetailsForTracking(chapters);
        saved = true;
        _notify();
      } catch (error, stack) {
        _recordMishnahError(id, error, stack);
      }
    });
    return saved;
  }

  Future<void> retryMishnahProgress(
    BookDetails book, {
    required bool Function() isCurrent,
  }) => _queueProgressUpdate(() async {
    final id = book.id;
    if (id == null) return;
    try {
      final retried = await _progressService.retryMishnahWrite(
        book,
        isCurrent: () => !_disposed && isCurrent(),
      );
      if (!retried) {
        throw StateError('Reload saved progress before retrying');
      }
      if (!_disposed && isCurrent()) {
        final record = _progressService.mishnahRecord(id);
        if (record != null) _adoptMishnahRecord(id, record, emitEvents: true);
        _mishnahWriteErrors.remove(id);
        _notify();
      }
    } catch (error, stack) {
      _recordMishnahError(id, error, stack);
    }
  });

  Future<void> reloadMishnahProgress(
    int bookId,
  ) => _queueProgressUpdate(() async {
    try {
      await _progressService.reloadMishnahRecord(bookId);
      final record = _progressService.mishnahRecord(bookId);
      if (record != null) {
        _adoptMishnahRecord(bookId, record);
      } else {
        _progressById[bookId] = _progressService.reloadedLegacyProgress(bookId);
        final dates = await _progressService.loadCompletionDatesById();
        final columnDates = await _progressService.loadColumnCompletionDates();
        if (dates[bookId] case final date?) {
          _completionDatesById[bookId] = date;
        } else {
          _completionDatesById.remove(bookId);
        }
        _columnDatesById[bookId] = columnDates[bookId] ?? {};
      }
      _mishnahWriteErrors.remove(bookId);
      _clearSummaryCache();
      _notify();
    } catch (error, stack) {
      _recordMishnahError(bookId, error, stack);
    }
  });

  Future<void> _updateMishnahProgress(
    int bookId,
    BookDetails book,
    Iterable<int> indices,
    String column,
    bool value, {
    int? lastTouchedIndex,
    bool Function()? isCurrent,
  }) async {
    final record = _progressService.mishnahRecord(bookId);
    if (_disposed ||
        !book.tracksMishnayot ||
        record == null ||
        !record.matches(book) ||
        !_columnIdsForBook(bookId).contains(column) ||
        !(isCurrent?.call() ?? true) ||
        _progressService.hasPendingMishnahWrite(bookId)) {
      throw StateError('Mishnah progress needs retry or a current catalog');
    }
    final progress = record.progress;
    for (final index in indices) {
      if (index < 0 || index >= book.totalLearnableItems) {
        throw RangeError.index(index, book.learnableItems);
      }
      final key = book.progressKey(index);
      if (!record.canMarkCurrentUnit(book, key)) {
        throw StateError('Mishnah identity changed');
      }
      (progress[key] ??= PageProgress()).setProperty(column, value);
    }
    final visible = {
      for (final entry in progress.entries)
        if (record.canMarkCurrentUnit(book, entry.key)) entry.key: entry.value,
    };
    bool complete(String id) =>
        book.totalLearnableItems > 0 &&
        book.learnableItems.every(
          (item) => visible[item.sectionId]?.getProperty(id) ?? false,
        );
    final columns = _columnIdsForBook(bookId);
    final dates = record.columnCompletionDates;
    final now = DateTime.now().toIso8601String();
    if (complete(column)) {
      dates.putIfAbsent(column, () => now);
    } else {
      dates.remove(column);
    }
    final candidate = record.replace(
      bookId: bookId,
      progress: progress,
      columnCompletionDates: dates,
      completionDate:
          record.completionDate ??
          (columns.isNotEmpty && columns.every(complete) ? now : null),
      lastTouchedKey: lastTouchedIndex == null
          ? record.lastTouchedKey
          : book.progressKey(lastTouchedIndex),
      currentBook: book,
    );
    await _progressService.commitMishnahRecord(
      book,
      candidate,
      isCurrent: () => !_disposed && (isCurrent?.call() ?? true),
    );
    _adoptMishnahRecord(bookId, candidate, emitEvents: true);
    _notify();
  }

  Future<void> _clearMishnahProgress(int bookId) async {
    final book = _trackingBooks[bookId];
    final record = _progressService.mishnahRecord(bookId);
    if (book == null ||
        record == null ||
        !record.matches(book) ||
        _progressService.hasPendingMishnahWrite(bookId)) {
      throw StateError('A current Mishnah view is required');
    }
    final candidate = record.replace(
      bookId: bookId,
      progress: {},
      columnCompletionDates: {},
      completionDate: null,
      lastTouchedKey: null,
    );
    await _progressService.commitMishnahRecord(
      book,
      candidate,
      isCurrent: () => !_disposed && identical(_trackingBooks[bookId], book),
    );
    _adoptMishnahRecord(bookId, candidate);
    _notify();
  }

  Future<void> _queueProgressUpdate(Future<void> Function() update) {
    final previous = _progressUpdates;
    final result = previous == null ? update() : previous.then((_) => update());
    late final Future<void> tail;
    void finish() {
      if (identical(_progressUpdates, tail)) _progressUpdates = null;
    }

    tail = result.then(
      (_) => finish(),
      onError: (Object _, StackTrace _) => finish(),
    );
    _progressUpdates = tail;
    return result;
  }

  /// Get completion date for a book by ID (synchronous)
  String? getCompletionDateSyncById(int bookId) {
    return _completionDatesById[bookId];
  }

  /// מתי הושלמה העמודה כולה, או null אם אינה שלמה או שהתאריך לא נשמר
  /// (עמודה שהושלמה לפני שהתאריכים נשמרו).
  DateTime? getColumnCompletionDate(int bookId, String columnId) {
    final raw = _columnDatesById[bookId]?[columnId];
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// רושם תאריך כשעמודה עוברת ממצב חלקי לשלם, ומסיר אותו כשהיא חדלה להיות שלמה.
  Future<void> _syncColumnCompletionDate(
    int bookId,
    String columnId,
    BookDetails bookDetails, {
    required bool wasComplete,
  }) async {
    final isComplete = _isColumnCompleteById(bookId, columnId, bookDetails);
    if (isComplete && !wasComplete) {
      (_columnDatesById[bookId] ??= {})[columnId] = DateTime.now()
          .toIso8601String();
    } else if (!isComplete &&
        _columnDatesById[bookId]?.remove(columnId) != null) {
      if (_columnDatesById[bookId]!.isEmpty) _columnDatesById.remove(bookId);
    } else {
      return;
    }
    await _progressService.saveColumnCompletionDates(_columnDatesById);
  }

  /// Update progress for a single item by book ID
  Future<void> updateProgressById(
    int bookId,
    int absoluteIndex,
    String columnName,
    bool value,
    BookDetails bookDetails, {
    bool isBulkUpdate = false,
    bool Function()? isCurrent,
  }) => _queueProgressUpdate(() async {
    try {
      await ensureLoaded();
      if (_progressService.hasVersionedProgress(bookId) ||
          bookDetails.tracksMishnayot) {
        await _updateMishnahProgress(
          bookId,
          bookDetails,
          [absoluteIndex],
          columnName,
          value,
          lastTouchedIndex: isBulkUpdate ? null : absoluteIndex,
          isCurrent: isCurrent,
        );
        return;
      }
      final itemIndexKey = absoluteIndex.toString();

      // Make sure data is loaded before mutating - prevents accidental wipes
      if (_progressById.isEmpty && !_isLoading) {
        _progressById = await _progressService.loadProgressDataById();
      }

      final wasComplete = _isColumnCompleteById(
        bookId,
        columnName,
        bookDetails,
      );
      _progressById.putIfAbsent(bookId, () => {});
      _progressById[bookId]!.putIfAbsent(itemIndexKey, () => PageProgress());

      final pageProgress = _progressById[bookId]![itemIndexKey]!;
      pageProgress.setProperty(columnName, value);

      if (pageProgress.isEmpty) {
        _progressById[bookId]!.remove(itemIndexKey);
        if (_progressById[bookId]!.isEmpty) {
          _progressById.remove(bookId);
        }
      }

      await _progressService.saveProgressDataById(_progressById);
      if (!isBulkUpdate) {
        await _progressService.saveLastTouchedIndex(bookId, absoluteIndex);
      }
      await _syncColumnCompletionDate(
        bookId,
        columnName,
        bookDetails,
        wasComplete: wasComplete,
      );

      _invalidateSummaryCache(bookId);

      if (value && !isBulkUpdate) {
        await _handleCompletionEventsById(bookId, columnName, bookDetails);
      }

      if (!isBulkUpdate) {
        _notify();
      }
    } catch (e, stackTrace) {
      if (_progressService.hasVersionedProgress(bookId) ||
          bookDetails.tracksMishnayot) {
        _recordMishnahError(bookId, e, stackTrace);
        return;
      }
      _logger.severe('Error in updateProgressById: $e', e, stackTrace);
      _error = ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        customMessage: 'Failed to update progress by ID',
      );
      _notify();
    }
  });

  /// Handle completion events when progress is updated (by ID)
  ///
  /// העמודות עצמאיות: סימון של כל עמודה עשוי להשלים מחזור (העמודה כולה)
  /// או את הספר כולו (כל העמודות).
  Future<void> _handleCompletionEventsById(
    int bookId,
    String columnName,
    BookDetails bookDetails,
  ) async {
    _invalidateSummaryCache(bookId);

    // השלמת הספר כולו (כל העמודות בכל הפריטים)
    final wasAlreadyCompleted = getCompletionDateSyncById(bookId) != null;
    final isNowComplete = isBookCompletedById(bookId, bookDetails);

    if (isNowComplete && !wasAlreadyCompleted) {
      final date = DateTime.now().toIso8601String();
      await _progressService.saveCompletionDateById(bookId, date);
      _completionDatesById[bookId] = date;
      _invalidateSummaryCache(bookId);

      _completionEventController.add(
        CompletionEvent(
          CompletionEventType.bookCompleted,
          bookId: bookId,
        ),
      );
    }

    // השלמת מחזור (עמודה שלמה) - מספר המחזור הוא מיקום העמודה ברשימה
    final columns = _columnIdsForBook(bookId);
    final columnIndex = columns.indexOf(columnName);
    if (columnIndex != -1 &&
        _isColumnCompleteById(bookId, columnName, bookDetails)) {
      _invalidateSummaryCache(bookId);
      _completionEventController.add(
        CompletionEvent(
          CompletionEventType.reviewCycleCompleted,
          bookId: bookId,
          reviewCycleNumber: columnIndex + 1,
        ),
      );
    }
  }

  /// Toggle select all for a column by book ID
  Future<void> toggleSelectAllForColumnById(
    int bookId,
    BookDetails bookDetails,
    String columnName,
    bool selectAll, {
    bool Function()? isCurrent,
  }) async {
    if (!_columnIdsForBook(bookId).contains(columnName)) {
      _logger.warning('Invalid column name: $columnName');
      return;
    }

    await _applyBulkColumnUpdate(
      bookId,
      bookDetails,
      bookDetails.learnableItems.map((item) => item.absoluteIndex),
      columnName,
      selectAll,
      errorMessage: 'Failed to bulk update column',
      isCurrent: isCurrent,
    );
  }

  /// Toggle a continuous range of items (by absolute index, inclusive) in a column
  Future<void> toggleRangeForColumnById(
    int bookId,
    BookDetails bookDetails,
    String columnName,
    int fromIndex,
    int toIndex,
    bool value, {
    bool Function()? isCurrent,
  }) async {
    if (!_columnIdsForBook(bookId).contains(columnName)) {
      _logger.warning('Invalid column name: $columnName');
      return;
    }

    final start = fromIndex <= toIndex ? fromIndex : toIndex;
    final end = fromIndex <= toIndex ? toIndex : fromIndex;
    final indices = bookDetails.learnableItems
        .map((item) => item.absoluteIndex)
        .where((index) => index >= start && index <= end);
    if (indices.isEmpty) return;

    await _applyBulkColumnUpdate(
      bookId,
      bookDetails,
      indices,
      columnName,
      value,
      errorMessage: 'Failed to update range progress',
      lastTouchedIndex: indices.last,
      isCurrent: isCurrent,
    );
  }

  /// Write the same value to a column across many items, in one save+notify
  Future<void> _applyBulkColumnUpdate(
    int bookId,
    BookDetails bookDetails,
    Iterable<int> absoluteIndices,
    String columnName,
    bool value, {
    required String errorMessage,
    int? lastTouchedIndex,
    bool Function()? isCurrent,
  }) => _queueProgressUpdate(() async {
    try {
      await ensureLoaded();
      if (_progressService.hasVersionedProgress(bookId) ||
          bookDetails.tracksMishnayot) {
        await _updateMishnahProgress(
          bookId,
          bookDetails,
          absoluteIndices,
          columnName,
          value,
          lastTouchedIndex: lastTouchedIndex,
          isCurrent: isCurrent,
        );
        return;
      }
      final wasComplete = _isColumnCompleteById(
        bookId,
        columnName,
        bookDetails,
      );
      _progressById[bookId] ??= {};
      final bookProgress = _progressById[bookId]!;

      for (final index in absoluteIndices) {
        final key = index.toString();
        bookProgress[key] ??= PageProgress();
        bookProgress[key]!.setProperty(columnName, value);
      }

      await _progressService.saveProgressDataById(_progressById);
      if (lastTouchedIndex != null) {
        await _progressService.saveLastTouchedIndex(bookId, lastTouchedIndex);
      }
      await _syncColumnCompletionDate(
        bookId,
        columnName,
        bookDetails,
        wasComplete: wasComplete,
      );
      _invalidateSummaryCache(bookId);

      if (value) {
        final wasAlreadyCompleted = getCompletionDateSyncById(bookId) != null;
        final isNowComplete = isBookCompletedById(bookId, bookDetails);

        if (isNowComplete && !wasAlreadyCompleted) {
          await _progressService.saveCompletionDateById(
            bookId,
            DateTime.now().toIso8601String(),
          );
          _completionDatesById = await _progressService
              .loadCompletionDatesById();
        }
      }

      _notify();
    } catch (e, stackTrace) {
      if (_progressService.hasVersionedProgress(bookId) ||
          bookDetails.tracksMishnayot) {
        _recordMishnahError(bookId, e, stackTrace);
        return;
      }
      _logger.severe(errorMessage, e, stackTrace);
      _error = ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        customMessage: errorMessage,
      );
      _notify();
    }
  });

  /// Toggle section column by book ID
  Future<void> toggleSectionColumnById(
    int bookId,
    BookDetails bookDetails,
    String sectionId,
    String columnName,
    bool selectAll, {
    bool Function()? isCurrent,
  }) async {
    final leafIndices = bookDetails.sectionLeafIndexMap[sectionId];
    if (leafIndices == null || leafIndices.isEmpty) return;

    await _applyBulkColumnUpdate(
      bookId,
      bookDetails,
      leafIndices,
      columnName,
      selectAll,
      errorMessage: 'Failed to update section progress',
      isCurrent: isCurrent,
    );
  }

  /// Clear all progress for a specific book by ID
  Future<void> clearBookProgressById(int bookId) =>
      _queueProgressUpdate(() async {
        try {
          await ensureLoaded();
          if (_progressService.hasVersionedProgress(bookId)) {
            await _clearMishnahProgress(bookId);
            return;
          }
          _progressById.remove(bookId);
          _completionDatesById.remove(bookId);
          _columnDatesById.remove(bookId);

          await _progressService.saveProgressDataById(_progressById);
          await _progressService.saveLastTouchedIndex(bookId, null);
          await _progressService.saveCompletionDatesById(_completionDatesById);
          await _progressService.saveColumnCompletionDates(_columnDatesById);

          _invalidateSummaryCache(bookId);

          _notify();
        } catch (e, stackTrace) {
          if (_progressService.hasVersionedProgress(bookId)) {
            _recordMishnahError(bookId, e, stackTrace);
            return;
          }
          _error = ShamorZachorError.fromException(
            e,
            stackTrace: stackTrace,
            customMessage: 'Failed to clear book progress by ID',
          );
          _logger.severe(
            'Error clearing progress by ID: ${_error!.message}',
            e,
            stackTrace,
          );
          _notify();
        }
      });

  /// Get column selection states by book ID (all/none/partial)
  Map<String, bool?> getColumnSelectionStatesById(
    int bookId,
    BookDetails? bookDetails,
  ) {
    final columnIds = _columnIdsForBook(bookId);
    final columnStates = <String, bool?>{for (final id in columnIds) id: null};

    if (bookDetails == null) return columnStates;
    bookDetails = bookDetailsForTracking(bookDetails);

    final bookProgress = _currentBookProgress(bookId, bookDetails);
    final totalItems = bookDetails.totalLearnableItems;

    if (totalItems == 0) {
      columnStates.updateAll((key, value) => false);
      return columnStates;
    }

    for (final currentColumnName in columnIds) {
      int itemsChecked = 0;
      for (final item in bookDetails.learnableItems) {
        final itemProgress =
            bookProgress[bookDetails.progressKey(item.absoluteIndex)];
        if (itemProgress?.getProperty(currentColumnName) ?? false) {
          itemsChecked++;
        }
      }

      if (itemsChecked == 0) {
        columnStates[currentColumnName] = false;
      } else if (itemsChecked == totalItems) {
        columnStates[currentColumnName] = true;
      } else {
        columnStates[currentColumnName] = null;
      }
    }

    return columnStates;
  }

  /// Get section column state by book ID (all/none/partial)
  bool? getSectionColumnStateById(
    int bookId,
    BookDetails bookDetails,
    String sectionId,
    String columnName,
  ) {
    bookDetails = bookDetailsForTracking(bookDetails);
    final leafIndices = bookDetails.sectionLeafIndexMap[sectionId];
    if (leafIndices == null || leafIndices.isEmpty) return false;

    final bookProgress = _currentBookProgress(bookId, bookDetails);

    int checkedCount = 0;
    for (final index in leafIndices) {
      final progress = bookProgress[bookDetails.progressKey(index)];
      if (progress?.getProperty(columnName) ?? false) {
        checkedCount++;
      }
    }

    if (checkedCount == 0) return false;
    if (checkedCount == leafIndices.length) return true;
    return null;
  }

  /// אחוז ההשלמה של עמודה נתונה בספר (0.0 עד 1.0)
  double getColumnProgressPercentageById(
    int bookId,
    BookDetails bookDetails,
    String columnId,
  ) {
    bookDetails = bookDetailsForTracking(bookDetails);
    final bookProgress = _currentBookProgress(bookId, bookDetails);
    final totalTargetItems = bookDetails.totalLearnableItems;
    if (totalTargetItems == 0) return 0.0;

    final count = ProgressService.getColumnCompletedCount(
      bookProgress,
      columnId,
    );
    return count / totalTargetItems;
  }

  /// תאימות אחורה: אחוז ההשלמה של העמודה הראשונה בספר
  double getLearnProgressPercentageById(int bookId, BookDetails bookDetails) {
    final columns = _columnIdsForBook(bookId);
    if (columns.isEmpty) return 0.0;
    return getColumnProgressPercentageById(bookId, bookDetails, columns.first);
  }

  /// Check if book is completed by ID - כל העמודות מסומנות בכל הפריטים
  bool isBookCompletedById(int bookId, BookDetails bookDetails) {
    bookDetails = bookDetailsForTracking(bookDetails);
    final bookProgress = _currentBookProgress(bookId, bookDetails);

    final totalTargetItems = bookDetails.totalLearnableItems;
    if (totalTargetItems == 0) return false;

    for (final columnId in _columnIdsForBook(bookId)) {
      if (ProgressService.getColumnCompletedCount(bookProgress, columnId) <
          totalTargetItems) {
        return false;
      }
    }
    return true;
  }

  /// בודק אם עמודה נתונה הושלמה (מסומנת בכל הפריטים)
  bool _isColumnCompleteById(
    int bookId,
    String columnId,
    BookDetails bookDetails,
  ) {
    bookDetails = bookDetailsForTracking(bookDetails);
    final bookProgress = _currentBookProgress(bookId, bookDetails);
    final totalItems = bookDetails.totalLearnableItems;
    if (totalItems == 0 || bookProgress.isEmpty) {
      return false;
    }
    return ProgressService.getColumnCompletedCount(bookProgress, columnId) >=
        totalItems;
  }

  /// Check if book is considered in progress by ID - יש סימון כלשהו אך לא הושלם
  bool isBookConsideredInProgressById(int bookId, BookDetails bookDetails) {
    bookDetails = bookDetailsForTracking(bookDetails);
    final bookProgress = _currentBookProgress(bookId, bookDetails);
    if (bookProgress.isEmpty) {
      return false;
    }
    if (isBookCompletedById(bookId, bookDetails)) return false;
    return bookProgress.values.any((progress) => !progress.isEmpty);
  }

  /// Get book progress summary by ID (synchronous)
  BookProgressSummary getBookProgressSummarySyncById(
    int bookId,
    String categoryName,
    String bookName,
    BookDetails bookDetails,
  ) {
    bookDetails = bookDetailsForTracking(bookDetails);
    final cached = _progressSummaryCache[bookId];
    if (cached != null && identical(_summaryBooks[bookId], bookDetails)) {
      return cached;
    }

    final bookProgress = _currentBookProgress(bookId, bookDetails);
    final completionDate = getCompletionDateSyncById(bookId);
    final summary = _progressService.buildBookProgressSummary(
      categoryName,
      bookName,
      bookDetails,
      bookProgress,
      completionDate: completionDate,
      columns: _columnIdsForBook(bookId),
    );
    _progressSummaryCache[bookId] = summary;
    _summaryBooks[bookId] = bookDetails;
    return summary;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _logger.fine('Disposing ShamorZachorProgressProvider');
    _completionEventController.close();
    _progressService.dispose();
    super.dispose();
  }
}
