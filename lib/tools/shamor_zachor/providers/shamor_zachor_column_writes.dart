part of 'shamor_zachor_progress_provider.dart';

/// כתיבת עמודות ההתקדמות: שינוי עמודות, תאריכי השלמה, אירועי השלמה ועדכון של עמודה שלמה.
extension _ColumnWrites on ShamorZachorProgressProvider {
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
          final date = DateTime.now().toIso8601String();
          await _progressService.saveCompletionDateById(bookId, date);
          _completionDatesById[bookId] = date;
        }
      }

      _notify();
    } catch (e, stackTrace) {
      if (_progressService.hasVersionedProgress(bookId) ||
          bookDetails.tracksMishnayot) {
        _recordMishnahError(bookId, e, stackTrace);
        return;
      }
      ShamorZachorProgressProvider._logger.severe(errorMessage, e, stackTrace);
      _error = ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        customMessage: errorMessage,
      );
      _notify();
    }
  });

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
}
