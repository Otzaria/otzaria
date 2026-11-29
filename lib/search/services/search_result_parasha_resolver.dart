import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

typedef _BookKey = ({String path, String title});
typedef _LocationKey = ({String path, String title, int segment});

/// העשרת מראי־מקום לתצוגה בלבד, בקבוצות לפי זהות הספר ובדור הקטלוג הנוכחי.
class SearchResultParashaResolver {
  SearchResultParashaResolver({
    required Future<IndexedBookResolution> Function(
      String path, {
      required String indexedTitle,
    })
    resolveBook,
    Future<Map<int, String>> Function(TextBook, Iterable<int>)? loadLabels,
    int Function()? catalogGeneration,
  }) : _resolveBook = resolveBook,
       _loadLabels =
           loadLabels ?? DatabaseLibraryProvider.instance.getSearchParashaLabels,
       _catalogGeneration =
           catalogGeneration ??
           (() => DatabaseLibraryProvider.instance.catalogGeneration);

  final Future<IndexedBookResolution> Function(
    String path, {
    required String indexedTitle,
  })
  _resolveBook;
  final Future<Map<int, String>> Function(TextBook, Iterable<int>) _loadLabels;
  final int Function() _catalogGeneration;
  final Map<_BookKey, TextBook?> _books = {};
  final Map<_LocationKey, String?> _labels = {};
  int? _generation;
  int _request = 0;
  bool _disposed = false;

  bool get isCatalogCurrent => _generation == _catalogGeneration();

  void _syncGeneration() {
    final generation = _catalogGeneration();
    if (_generation == generation) return;
    _generation = generation;
    _books.clear();
    _labels.clear();
    _request++;
  }

  void cancelPending() => _request++;

  void dispose() {
    _disposed = true;
    cancelPending();
    _books.clear();
    _labels.clear();
  }

  String referenceFor({
    required String path,
    required String title,
    required int segment,
    required String reference,
    bool isPdf = false,
  }) {
    if (_disposed || isPdf) return reference;
    _syncGeneration();
    final label = _labels[(path: path, title: title, segment: segment)];
    if (label == null || label.isEmpty) return reference;
    return reference.isEmpty ? label : '$reference · $label';
  }

  Future<bool> load(List<SearchResult> results) async {
    if (_disposed) return false;
    _syncGeneration();
    final generation = _generation;
    final request = ++_request;
    bool isCurrent() =>
        !_disposed &&
        request == _request &&
        generation == _catalogGeneration();
    final groups = <_BookKey, Set<int>>{};
    void include(String path, String title, int segment, bool isPdf) {
      if (isPdf || segment < 0) return;
      groups.putIfAbsent((path: path, title: title), () => {}).add(segment);
    }

    for (final result in results) {
      include(
        result.filePath,
        result.title,
        result.segment.toInt(),
        result.isPdf,
      );
      for (final sibling in result.merged) {
        include(
          sibling.filePath,
          sibling.title,
          sibling.segment.toInt(),
          sibling.isPdf,
        );
      }
    }
    _books.removeWhere((key, _) => !groups.containsKey(key));
    _labels.removeWhere(
      (key, _) =>
          !(groups[(path: key.path, title: key.title)]?.contains(key.segment) ??
              false),
    );
    var changed = false;
    for (final group in groups.entries) {
      if (!isCurrent()) return false;
      final key = group.key;
      final missing = group.value
          .where(
            (segment) => !_labels.containsKey(
              (path: key.path, title: key.title, segment: segment),
            ),
          )
          .toList();
      if (missing.isEmpty) continue;
      try {
        if (!_books.containsKey(key)) {
          final resolution = await _resolveBook(
            key.path,
            indexedTitle: key.title,
          );
          if (!isCurrent()) return false;
          _books[key] = resolution.isStale
              ? null
              : switch (resolution.book) {
                  TextBook book => book,
                  ConvertibleDocumentBook book => book.toTextBook(),
                  _ => null,
                };
        }
        final book = _books[key];
        final labels = book == null
            ? const <int, String>{}
            : await _loadLabels(book, missing);
        if (!isCurrent()) return false;
        for (final segment in missing) {
          _labels[(path: key.path, title: key.title, segment: segment)] =
              labels[segment];
        }
        changed = true;
      } catch (error) {
        if (!isCurrent()) return false;
        // כשל זמני אינו תשובה שלילית במטמון: מקטע התוצאות הבא ינסה שוב.
        debugPrint('Search result parasha labels: $error');
      }
    }
    return changed;
  }
}
