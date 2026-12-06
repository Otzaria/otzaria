import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/ref_helper.dart';

typedef HistoryLocationLookup = Future<String?> Function(
  TextBook book,
  int lineIndex,
);

typedef _LocationKey = ({
  String identity,
  String title,
  int? categoryId,
  int index,
});

class _LocationRequest {
  final _LocationKey key;
  final TextBook book;
  final Object generation;
  String? reference;

  _LocationRequest(this.key, this.book, this.generation);
}

/// מפיק כותרות לתצוגת רשומות היסטוריה שנשמרו עם מספר שורה.
/// שומר תוצאות לרשימה הנוכחית ומגביל את הקריאות לשתיים במקביל.
class HistoryLocationResolver extends ChangeNotifier {
  HistoryLocationResolver({
    this._lookup,
    this._catalogGeneration,
    SqliteDataProvider? provider,
  }) : _provider = provider ?? SqliteDataProvider.instance {
    _provider.repositoryChanges.addListener(_repositoryChanged);
  }

  final HistoryLocationLookup? _lookup;
  final Object Function()? _catalogGeneration;
  final SqliteDataProvider _provider;
  final _entries = <_LocationKey, _LocationRequest>{};
  final _pending = Queue<_LocationRequest>();
  Object? _generation;
  int _active = 0;
  bool _disposed = false;

  Object get _currentGeneration => (
    _catalogGeneration?.call() ?? BooksCache.instance.generation,
    _provider.repository,
    _provider.dbPath,
  );

  _LocationKey? _key(Bookmark item) {
    final book = item.book;
    if (item.isSearch ||
        item.targetKind != BookmarkTargetKind.book ||
        book is! TextBook ||
        !book.isOfficialLibraryBook ||
        (book.filePath?.isNotEmpty ?? false) ||
        BookCompositeKey.normalizeFileType(book.fileType) != 'txt' ||
        book.id == null ||
        book.id! <= 0 ||
        book.versionTitle != null ||
        item.index < 0 ||
        (item.label?.trim().isNotEmpty ?? false) ||
        (item.readingAnchor != null &&
            item.readingAnchor!.line != item.index) ||
        item.ref != '${book.title} ${item.index + 1}') {
      return null;
    }
    return (
      identity: bookIdentity(book),
      title: book.title,
      categoryId: book.categoryId,
      index: item.index,
    );
  }

  /// מכין את הרשימה מתוך ה־builder ומודיע למאזינים רק לאחר הבנייה.
  void prepare(Iterable<Bookmark> history) {
    if (_disposed) return;
    final generation = _currentGeneration;
    if (_generation != generation) {
      invalidate();
      _generation = generation;
    }
    final needed = <_LocationKey>{};
    for (final item in history) {
      final key = _key(item);
      if (key == null || !needed.add(key)) continue;
      _entries.putIfAbsent(key, () {
        final request = _LocationRequest(
          key,
          item.book as TextBook,
          generation,
        );
        _pending.add(request);
        return request;
      });
    }
    _entries.removeWhere((key, _) => !needed.contains(key));
    _pending.removeWhere(
      (request) => !identical(_entries[request.key], request),
    );
    _startNext();
  }

  String referenceFor(Bookmark item) {
    if (_disposed || _generation != _currentGeneration) return item.ref;
    return _entries[_key(item)]?.reference ?? item.ref;
  }

  /// מבטל את התוצאות והתור, גם כשמתחלפת הספרייה על אותו חיבור למסד.
  void invalidate() {
    _generation = null;
    _entries.clear();
    _pending.clear();
  }

  void _repositoryChanged() {
    invalidate();
    scheduleMicrotask(() {
      if (!_disposed && _generation == null) notifyListeners();
    });
  }

  void _startNext() {
    while (!_disposed &&
        _generation == _currentGeneration &&
        _active < 2 &&
        _pending.isNotEmpty) {
      final request = _pending.removeFirst();
      _active++;
      unawaited(_resolve(request));
    }
  }

  bool _isCurrent(_LocationRequest request) =>
      !_disposed &&
      identical(_entries[request.key], request) &&
      _currentGeneration == request.generation;

  Future<void> _resolve(_LocationRequest request) async {
    try {
      // Even a synchronously throwing lookup must notify after the build.
      await Future<void>.value();
      if (!_isCurrent(request)) return;
      final future =
          _lookup?.call(request.book, request.key.index) ??
          _readLocation(request);
      final breadcrumb = await future;
      if (!_isCurrent(request)) return;
      if (breadcrumb == null || breadcrumb.trim().isEmpty) return;
      final reference = addBookTitleToRef(
        refUpToDaf(breadcrumb.trim()),
        request.book.title,
      );
      if (reference != request.book.title) request.reference = reference;
    } catch (_) {
      // An unavailable/stale catalog keeps the exact saved label.
    } finally {
      _active--;
      if (!_disposed && identical(_entries[request.key], request)) {
        // Also rebuild after a generation change during I/O, so prepare starts
        // a fresh request instead of leaving a stale negative cache.
        notifyListeners();
      }
      _startNext();
    }
  }

  Future<String?> _readLocation(_LocationRequest request) async {
    final repository = _provider.repository;
    if (repository == null) return null;
    final book = request.book;
    final bookId = book.id!;
    final index = request.key.index;
    final stored = await repository.database.bookDao.getBookById(bookId);
    if (!_isCurrent(request) ||
        stored == null ||
        stored.title != book.title ||
        (book.categoryId != null && stored.categoryId != book.categoryId) ||
        stored.isContentExternal ||
        (stored.filePath?.isNotEmpty ?? false) ||
        BookCompositeKey.normalizeFileType(stored.fileType) != 'txt') {
      return null;
    }
    final path = _provider.dbPath;
    if (path.isEmpty) return repository.getLineBreadcrumb(bookId, index);
    return await DbReadWorker.batched('breadcrumb', {
      'dbPath': path,
      'bookId': bookId,
      'lineIndex': index,
    }) as String?;
  }

  @override
  void dispose() {
    _disposed = true;
    _provider.repositoryChanges.removeListener(_repositoryChanged);
    invalidate();
    super.dispose();
  }
}
