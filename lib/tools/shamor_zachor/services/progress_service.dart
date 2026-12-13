import 'dart:async';
import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:logging/logging.dart';
import 'package:collection/collection.dart';

import '../models/progress_model.dart';
import '../models/book_model.dart';
import '../models/error_model.dart';
import '../models/mishnah_progress_record.dart';

/// Service for managing user progress data with optimized storage.
/// All progress is keyed by book ID.
class ProgressService {
  static final Logger _logger = Logger('ProgressService');

  static Future<void>? _progressWrites;
  static const _equality = DeepCollectionEquality();

  final Map<int, MishnahProgressRecord> _mishnahRecords = {};
  final Map<int, _PendingMishnahWrite> _pendingMishnahWrites = {};
  final Map<int, dynamic> _recordBases = {};
  final Set<int> _versionedBooks = {};
  bool _progressLoaded = false;
  bool _disposed = false;

  MishnahProgressRecord? mishnahRecord(int bookId) => _mishnahRecords[bookId];
  MishnahProgressRecord? pendingMishnahRecord(int bookId) =>
      _pendingMishnahWrites[bookId]?.record;
  bool hasVersionedProgress(int bookId) => _versionedBooks.contains(bookId);
  bool hasPendingMishnahWrite(int bookId) =>
      _pendingMishnahWrites.containsKey(bookId);

  Map<String, PageProgress> reloadedLegacyProgress(int bookId) {
    final raw = _recordBases[bookId];
    if (raw is! Map || raw.containsKey('format')) return {};
    return {
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is Map)
          entry.key as String: PageProgress.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          ),
    };
  }

  static Future<T> _queueProgressWrite<T>(Future<T> Function() write) {
    final previous = _progressWrites;
    final result = previous == null
        ? Future<T>.sync(write)
        : previous.then((_) => write());
    late final Future<void> tail;
    void finish() {
      if (identical(_progressWrites, tail)) _progressWrites = null;
    }

    tail = result.then<void>(
      (_) => finish(),
      onError: (Object _, StackTrace _) => finish(),
    );
    _progressWrites = tail;
    return result;
  }

  static dynamic _copyJson(dynamic value) =>
      value == null ? null : jsonDecode(jsonEncode(value));

  static Map<String, dynamic> _readProgressJson() {
    final raw = Settings.getValue<String>(_progressByIdKey);
    if (raw == null || raw.isEmpty) return {};
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid progress map');
    }
    return value;
  }

  bool hasStoredVersionedProgress(int bookId) {
    if (!Settings.isInitialized) return false;
    final stored = _readProgressJson()[bookId.toString()];
    return stored is Map && stored.containsKey('format');
  }

  /// הרשומה מתפרסמת רק אחרי flush ובדיקת הבעלות על הקטלוג ועל הערך השמור.
  Future<void> commitMishnahRecord(
    BookDetails book,
    MishnahProgressRecord record, {
    required bool Function() isCurrent,
    List<ProgressColumn>? expectedLegacyColumns,
  }) => _queueProgressWrite(() async {
    final bookId = book.id;
    if (_disposed ||
        !_progressLoaded ||
        bookId == null ||
        !record.matches(book) ||
        !isCurrent()) {
      throw StateError('Mishnah catalog changed before saving');
    }
    final candidate = record.toJson();
    final existing = _pendingMishnahWrites[bookId];
    if (existing != null &&
        (!_equality.equals(existing.record.toJson(), candidate) ||
            !existing.matches(book))) {
      throw StateError('A different Mishnah update is pending');
    }
    final before = existing == null ? _recordBases[bookId] : existing.before;
    final current = _readProgressJson();
    final rawBook = current[bookId.toString()];
    final stillCandidate = _equality.equals(rawBook, candidate);
    final stillBefore = _equality.equals(rawBook, before);
    if (!stillCandidate &&
        (!stillBefore || (existing?.requiresStoredCandidate ?? false))) {
      throw StateError('Saved progress changed outside this view');
    }
    final legacyColumns =
        existing?.expectedLegacyColumns ?? expectedLegacyColumns;
    if (!stillCandidate &&
        legacyColumns != null &&
        !_equality.equals(legacyColumns, readLegacyColumns(bookId))) {
      throw StateError('Saved chapter columns changed outside this view');
    }
    final pending =
        existing ??
        _PendingMishnahWrite(
          record: record,
          before: _copyJson(before),
          source: book.mishnahSource!,
          references: Map.of(book.mishnahUnitReferences),
          expectedLegacyColumns: legacyColumns,
        );
    _pendingMishnahWrites[bookId] = pending;
    if (stillCandidate) pending.requiresStoredCandidate = true;
    if (!stillCandidate) {
      current[bookId.toString()] = candidate;
      try {
        await Settings.setValue<String>(_progressByIdKey, jsonEncode(current));
        pending.requiresStoredCandidate = true;
      } catch (_) {
        try {
          pending.requiresStoredCandidate = _equality.equals(
            _readProgressJson()[bookId.toString()],
            candidate,
          );
        } catch (_) {
          pending.requiresStoredCandidate = true;
        }
        rethrow;
      }
    }
    await Settings.flush();
    if (_disposed ||
        !isCurrent() ||
        !pending.matches(book) ||
        !_equality.equals(
          _readProgressJson()[bookId.toString()],
          candidate,
        )) {
      throw StateError('Mishnah progress changed before publication');
    }
    _mishnahRecords[bookId] = record;
    _versionedBooks.add(bookId);
    _recordBases[bookId] = _copyJson(candidate);
    _pendingMishnahWrites.remove(bookId);
  });

  Future<bool> retryMishnahWrite(
    BookDetails book, {
    required bool Function() isCurrent,
  }) async {
    final pending = _pendingMishnahWrites[book.id];
    if (pending == null) return false;
    if (!pending.matches(book)) {
      throw StateError('Pending progress belongs to another catalog');
    }
    await commitMishnahRecord(book, pending.record, isCurrent: isCurrent);
    return true;
  }

  /// טעינה מפורשת נוטשת רק את הבקשה בזיכרון; אינה כותבת מעל שחזור או מחיקה.
  Future<void> reloadMishnahRecord(int bookId) => _queueProgressWrite(() async {
    final before = _readProgressJson()[bookId.toString()];
    await Settings.flush();
    if (_disposed ||
        !_equality.equals(
          before,
          _readProgressJson()[bookId.toString()],
        )) {
      throw StateError('Saved progress changed while loading');
    }
    _pendingMishnahWrites.remove(bookId);
    _mishnahRecords.remove(bookId);
    _versionedBooks.remove(bookId);
    _recordBases[bookId] = _copyJson(before);
    if (before is Map && before.containsKey('format')) {
      _versionedBooks.add(bookId);
      if (before['format'] == MishnahProgressRecord.format) {
        _mishnahRecords[bookId] = MishnahProgressRecord.fromJson(
          bookId,
          Map<String, dynamic>.from(before),
        );
      }
    }
  });

  static const String _keyPrefix = 'sz:';
  static const String _progressByIdKey = '${_keyPrefix}progress_by_id';
  static const String _completionDatesByIdKey =
      '${_keyPrefix}completion_dates_by_id';
  static const String _columnCompletionDatesKey =
      '${_keyPrefix}column_completion_dates';
  static const String _lastAccessedKey = '${_keyPrefix}last_accessed';
  static const String _bookColumnsKey = '${_keyPrefix}book_columns';
  static String _lastTouchedKey(int bookId) =>
      '${_keyPrefix}last_touched:$bookId';

  /// הפריט שסומן אחרון בספר, לפתיחה במקומו.
  int? loadLastTouchedIndex(int bookId) => Settings.isInitialized
      ? Settings.getValue<int>(_lastTouchedKey(bookId))
      : null;

  /// שגיאה כאן אינה חוסמת את שמירת הסימון עצמו.
  Future<void> saveLastTouchedIndex(int bookId, int? index) async {
    try {
      await Settings.setValue<int?>(_lastTouchedKey(bookId), index);
    } catch (e, stackTrace) {
      _logger.warning(
        'Failed to save last touched item for $bookId',
        e,
        stackTrace,
      );
    }
  }

  /// טוען את הגדרות העמודות המותאמות לכל ספר (bookId → רשימת עמודות).
  /// ספר שאינו מופיע יקבל את עמודות ברירת המחדל בשכבת ה-Provider.
  Future<Map<int, List<ProgressColumn>>> loadColumnsByBookId() async =>
      _readColumnsByBookId();

  List<ProgressColumn> readLegacyColumns(int bookId) =>
      _readColumnsByBookId()[bookId] ?? kDefaultProgressColumns;

  Map<int, List<ProgressColumn>> _readColumnsByBookId() {
    try {
      final jsonString = Settings.getValue<String>(_bookColumnsKey);
      if (jsonString == null || jsonString.isEmpty) return {};

      final Map<String, dynamic> decoded = json.decode(jsonString);
      final result = <int, List<ProgressColumn>>{};
      decoded.forEach((bookIdKey, value) {
        if (value is List) {
          result[int.parse(bookIdKey)] = value
              .whereType<Map>()
              .map((e) => ProgressColumn.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      });
      return result;
    } catch (e, stackTrace) {
      _logger.warning('Failed to load book columns', e, stackTrace);
      return {};
    }
  }

  Future<void> saveLegacyColumnsForBook(
    int bookId,
    List<ProgressColumn> columns,
  ) => _queueProgressWrite(() async {
    final current = await loadColumnsByBookId();
    if (hasStoredVersionedProgress(bookId)) {
      throw StateError('Chapter view was replaced by versioned progress');
    }
    await saveColumnsByBookId({...current, bookId: columns});
  });

  /// שומר את הגדרות העמודות המותאמות לכל ספר.
  Future<void> saveColumnsByBookId(
    Map<int, List<ProgressColumn>> columnsByBookId,
  ) async {
    try {
      final jsonData = columnsByBookId.map(
        (bookId, columns) => MapEntry(
          bookId.toString(),
          columns.map((c) => c.toJson()).toList(),
        ),
      );
      await Settings.setValue<String>(_bookColumnsKey, json.encode(jsonData));
    } catch (e, stackTrace) {
      throw ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        type: ShamorZachorErrorType.storageUnavailable,
        customMessage: 'Failed to save book columns',
      );
    }
  }

  /// Load progress data by book ID
  Future<ProgressMapById> loadProgressDataById() async {
    try {
      if (_pendingMishnahWrites.isNotEmpty) {
        throw StateError('A Mishnah write is waiting for retry');
      }
      final decoded = _readProgressJson();
      final progressMap = <int, Map<String, PageProgress>>{};
      final records = <int, MishnahProgressRecord>{};
      final versioned = <int>{};
      for (final entry in decoded.entries) {
        final bookId = int.parse(entry.key);
        final bookValue = entry.value;
        if (bookValue is! Map) continue;
        if (bookValue.containsKey('format')) {
          versioned.add(bookId);
          if (bookValue['format'] == MishnahProgressRecord.format) {
            try {
              final record = MishnahProgressRecord.fromJson(
                bookId,
                Map<String, dynamic>.from(bookValue),
              );
              records[bookId] = record;
              progressMap[bookId] = record.progress;
            } on FormatException catch (error) {
              _logger.warning('Invalid Mishnah progress for $bookId', error);
            }
          }
          continue;
        }
        final items = <String, PageProgress>{};
        for (final item in bookValue.entries) {
          if (item.key is String && item.value is Map) {
            items[item.key as String] = PageProgress.fromJson(
              Map<String, dynamic>.from(item.value as Map),
            );
          }
        }
        progressMap[bookId] = items;
      }
      if (versioned.isNotEmpty) {
        await Settings.flush();
        if (!_equality.equals(decoded, _readProgressJson())) {
          throw StateError('Progress changed while loading');
        }
      }
      if (_disposed) throw StateError('Progress service is disposed');
      _mishnahRecords
        ..clear()
        ..addAll(records);
      _versionedBooks
        ..clear()
        ..addAll(versioned);
      _recordBases
        ..clear()
        ..addEntries(
          decoded.entries.map(
            (entry) => MapEntry(int.parse(entry.key), _copyJson(entry.value)),
          ),
        );
      _progressLoaded = true;
      return progressMap;
    } catch (e, stackTrace) {
      if (e is ShamorZachorError) rethrow;
      throw ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        type: ShamorZachorErrorType.parseError,
        customMessage: 'Failed to load progress data by ID',
      );
    }
  }

  /// Save progress data by book ID
  Future<void> saveProgressDataById(
    ProgressMapById data,
  ) => _queueProgressWrite(() async {
    try {
      final fresh = _readProgressJson();
      final jsonData = <String, dynamic>{};
      for (final entry in data.entries) {
        final raw = fresh[entry.key.toString()];
        final marks = entry.value.map(
          (key, value) => MapEntry(key, value.toJson()),
        );
        if (raw is Map &&
            raw.containsKey('format') &&
            !_versionedBooks.contains(entry.key) &&
            !_equality.equals(marks, _recordBases[entry.key])) {
          throw StateError('Chapter view was replaced by versioned progress');
        }
        if (_versionedBooks.contains(entry.key) ||
            (raw is Map && raw.containsKey('format'))) {
          continue;
        }
        jsonData[entry.key.toString()] = marks;
      }
      for (final entry in fresh.entries) {
        if (entry.value is Map && (entry.value as Map).containsKey('format')) {
          jsonData[entry.key] = entry.value;
        }
      }
      await Settings.setValue<String>(_progressByIdKey, jsonEncode(jsonData));
      for (final bookId in _recordBases.keys.toList()) {
        if (!_versionedBooks.contains(bookId) &&
            !_pendingMishnahWrites.containsKey(bookId) &&
            !jsonData.containsKey(bookId.toString())) {
          _recordBases.remove(bookId);
        }
      }
      for (final entry in jsonData.entries) {
        final bookId = int.parse(entry.key);
        if (!_versionedBooks.contains(bookId) &&
            !(entry.value is Map &&
                (entry.value as Map).containsKey('format'))) {
          _recordBases[bookId] = _copyJson(entry.value);
        }
      }
      await _updateLastAccessed();
    } catch (e, stackTrace) {
      throw ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        type: ShamorZachorErrorType.storageUnavailable,
        customMessage: 'Failed to save progress data by ID',
      );
    }
  });

  /// Load completion dates by book ID
  Future<CompletionDatesByIdMap> loadCompletionDatesById() async {
    try {
      final jsonString = Settings.getValue<String>(_completionDatesByIdKey);

      if (jsonString == null || jsonString.isEmpty) {
        return {};
      }

      final Map<String, dynamic> decoded = json.decode(jsonString);
      final CompletionDatesByIdMap datesMap = {};

      decoded.forEach((bookIdKey, dateValue) {
        final bookId = int.parse(bookIdKey);
        if (dateValue is String) {
          datesMap[bookId] = dateValue;
        }
      });

      _logger.fine(
        'Loaded completion dates for ${datesMap.length} books by ID',
      );
      return datesMap;
    } catch (e, stackTrace) {
      _logger.severe('Failed to load completion dates by ID: $e');
      throw ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        type: ShamorZachorErrorType.parseError,
        customMessage: 'Failed to load completion dates by ID',
      );
    }
  }

  /// Save completion date for a book by ID
  Future<void> saveCompletionDateById(int bookId, String date) async {
    try {
      final dates = await loadCompletionDatesById();
      dates[bookId] = date;
      await saveCompletionDatesById(dates);
      _logger.fine('Saved completion date for book $bookId');
    } catch (e, stackTrace) {
      throw ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        customMessage: 'Failed to save completion date by ID',
      );
    }
  }

  /// Save all completion dates by book ID
  Future<void> saveCompletionDatesById(CompletionDatesByIdMap dates) async {
    try {
      final jsonString = json.encode(
        dates.map((k, v) => MapEntry(k.toString(), v)),
      );
      await Settings.setValue<String>(_completionDatesByIdKey, jsonString);
    } catch (e, stackTrace) {
      throw ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        customMessage: 'Failed to save completion dates by ID',
      );
    }
  }

  /// מתי הושלמה כל עמודה בספר (bookId → columnId → תאריך ISO).
  Future<ColumnCompletionDatesMap> loadColumnCompletionDates() async {
    try {
      final jsonString = Settings.getValue<String>(_columnCompletionDatesKey);
      if (jsonString == null || jsonString.isEmpty) return {};

      final Map<String, dynamic> decoded = json.decode(jsonString);
      final result = <int, Map<String, String>>{};
      decoded.forEach((bookIdKey, value) {
        if (value is Map) {
          result[int.parse(bookIdKey)] = {
            for (final e in value.entries)
              if (e.value is String) e.key as String: e.value as String,
          };
        }
      });
      return result;
    } catch (e, stackTrace) {
      _logger.warning('Failed to load column completion dates', e, stackTrace);
      return {};
    }
  }

  Future<void> saveColumnCompletionDates(
    ColumnCompletionDatesMap dates,
  ) async {
    try {
      await Settings.setValue<String>(
        _columnCompletionDatesKey,
        json.encode(dates.map((k, v) => MapEntry(k.toString(), v))),
      );
    } catch (e, stackTrace) {
      throw ShamorZachorError.fromException(
        e,
        stackTrace: stackTrace,
        type: ShamorZachorErrorType.storageUnavailable,
        customMessage: 'Failed to save column completion dates',
      );
    }
  }

  /// Build a book progress summary from in-memory progress data.
  ///
  /// [columns] רשימת מזהי העמודות של הספר. פריט נחשב "הושלם" כשכל העמודות
  /// מסומנות בו; ספר "במחזור פעיל" כשעמודה אחת הושלמה ואחרת בתהליך חלקי.
  BookProgressSummary buildBookProgressSummary(
    String categoryName,
    String bookName,
    BookDetails bookDetails,
    Map<String, PageProgress> bookProgress, {
    String? completionDate,
    DateTime? lastAccessed,
    required List<String> columns,
  }) {
    final totalItems = bookDetails.totalLearnableItems;
    int completedItems = 0;
    int inProgressItems = 0;

    for (final progress in bookProgress.values) {
      if (progress.isCompleteFor(columns)) {
        completedItems++;
      } else if (!progress.isEmpty) {
        inProgressItems++;
      }
    }

    bool isActiveReview = false;
    if (totalItems > 0 && columns.length > 1) {
      int fullyDoneColumns = 0;
      bool anyPartialColumn = false;
      for (final columnId in columns) {
        final count = getColumnCompletedCount(bookProgress, columnId);
        if (count >= totalItems) {
          fullyDoneColumns++;
        } else if (count > 0) {
          anyPartialColumn = true;
        }
      }
      isActiveReview = fullyDoneColumns >= 1 && anyPartialColumn;
    }

    return BookProgressSummary(
      categoryName: categoryName,
      bookName: bookName,
      totalItems: totalItems,
      completedItems: completedItems,
      inProgressItems: inProgressItems,
      completionDate: completionDate,
      lastAccessed: lastAccessed,
      isActiveReview: isActiveReview,
    );
  }

  /// סופר כמה פריטים מסומנים בעמודה נתונה
  static int getColumnCompletedCount(
    Map<String, PageProgress> bookProgress,
    String columnId,
  ) {
    return bookProgress.values
        .where((progress) => progress.getProperty(columnId))
        .length;
  }

  /// Update last accessed timestamp
  Future<void> _updateLastAccessed() async {
    try {
      await Settings.setValue<String>(
        _lastAccessedKey,
        DateTime.now().toIso8601String(),
      );
    } catch (e) {
      _logger.fine('Failed to update last accessed: $e');
    }
  }

  void dispose() {
    _disposed = true;
  }
}

class _PendingMishnahWrite {
  // Once written, a later return to the old value is an external replacement.
  bool requiresStoredCandidate = false;
  _PendingMishnahWrite({
    required this.record,
    required this.before,
    required this.source,
    required this.references,
    required this.expectedLegacyColumns,
  });

  final MishnahProgressRecord record;
  final dynamic before;
  final String source;
  final Map<String, String> references;
  final List<ProgressColumn>? expectedLegacyColumns;

  bool matches(BookDetails book) =>
      book.canTrackMishnayot &&
      book.mishnahSource == source &&
      const DeepCollectionEquality().equals(
        book.mishnahUnitReferences,
        references,
      );
}
