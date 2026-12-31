part of 'shamor_zachor_progress_provider.dart';

/// כתיבת התקדמות המשנה בגרסה השמורה: אימוץ הרשומה, שגיאות כתיבה, עדכון וניקוי.
extension _MishnahProgressWrites on ShamorZachorProgressProvider {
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
    ShamorZachorProgressProvider._logger.warning(
      'Mishnah progress was not published',
      error,
      stack,
    );
    _mishnahWriteErrors[bookId] = ShamorZachorError.fromException(
      error,
      stackTrace: stack,
      type: ShamorZachorErrorType.storageUnavailable,
      customMessage: 'Failed to save Mishnah progress',
    );
    _notify();
  }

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
}
