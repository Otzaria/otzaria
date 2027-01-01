import 'dart:async';

import 'package:collection/collection.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/models/search_engine_types.dart'
    show BookOrderEntry, ResultsOrder;
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria_search/seforim_db.dart';

import 'seforim_index_writer.dart';

/// One indexed book as the app knows it.
class CatalogBook {
  CatalogBook(this.book, this.key, this.facets);
  final Book book;

  /// The app's indexed file path (`BookIdentity.indexedFilePath`): the key
  /// results and per-book counts carry.
  final String key;

  /// Its category facet path and dimension facets (author / era / base).
  final List<String> facets;
}

/// The app's official DB books by seforim.db book id, and facet -> books.
class BookCatalog {
  BookCatalog(this.byId, [Map<String, CatalogBook>? byKey, this.library])
    : byKey = byKey ?? {};
  final Map<int, CatalogBook> byId;

  /// The app's full library tree (hidden categories resolve their books on it).
  Library? library;

  HiddenLibrarySelection? _hiddenFor;
  Set<int> _hiddenIds = const {};

  /// Library books whose indexed lines are not their lines in seforim.db: a
  /// hit in one could open another line, so no search reads them.
  Set<int> staleBooks = const {};

  /// The books seforim.db marks as base books, once a search by relevance
  /// read them.
  Set<int>? baseBooks;

  /// The library books a search skips: [staleBooks], and those [hidden] keeps
  /// out (Otzaria drops them from its index; here the index stays whole).
  Set<int> hiddenBookIds(HiddenLibrarySelection hidden) => staleBooks.isEmpty
      ? _hiddenBookIds(hidden)
      : {..._hiddenBookIds(hidden), ...staleBooks};

  /// The books the library keeps out of the search (`book.unlisted`).
  List<int> get _unsearchableBooks => _unsearchable ??= [
    for (final e in byId.entries)
      if (!e.value.book.listing.isSearchable) e.key,
  ];
  List<int>? _unsearchable;

  Set<int> _hiddenBookIds(HiddenLibrarySelection hidden) {
    if (hidden.isEmpty) return const {};
    if (hidden == _hiddenFor) return _hiddenIds;
    final byCategory = library == null
        ? const <Book>{}
        : hidden.booksHiddenByCategory(library!);
    _hiddenIds = {
      for (final e in byId.entries)
        if (hidden.excludesFromIndex(
          e.value.book,
          categoryHiddenBooks: byCategory,
        ))
          e.key,
    };
    _hiddenFor = hidden;
    return _hiddenIds;
  }

  /// Every indexable book outside the official library by its indexed file
  /// path (user documents: text books, PDFs, attached libraries).
  final Map<String, CatalogBook> byKey;

  /// The app's books by user-index book id (set when the library opens and
  /// after each user-index commit).
  final Map<int, CatalogBook> byUserBookId = {};

  /// The app's order of all its books ([IndexingRepository.buildBookOrder]).
  List<BookOrderEntry> _order = const [];
  final _ranks = <ResultsOrder, Map<int, int>>{};

  /// Takes the app's [order]; the library's book ids in it, in catalogue order.
  List<int> setOrder(List<BookOrderEntry> order) {
    _order = [...order]..sort(_byCatalogue);
    _ranks.clear();
    return [for (final e in _order) ?_libraryId(e.filePath)];
  }

  /// The library's book ids in the app's catalogue order: the order the
  /// index is built in (empty before [setOrder]).
  List<int> get catalogueIds => [
    for (final e in _order) ?_libraryId(e.filePath),
  ];

  static int _byCatalogue(BookOrderEntry a, BookOrderEntry b) =>
      a.catalogueOrder.compareTo(b.catalogueOrder);

  static int? _libraryId(String key) =>
      key.startsWith('id:') ? int.tryParse(key.substring('id:'.length)) : null;

  /// The place of each book in [order], for the engine's order by book. The
  /// library index is in catalogue order, so library books in a row share a
  /// place; the engine numbers user documents as they are written, so each of
  /// them has its own.
  Map<int, int> ranks(ResultsOrder order) => _ranks[order] ??= () {
    final byGeneration = order == ResultsOrder.generation;
    final entries = byGeneration
        ? _order.sorted((a, b) {
            final c = a.generationOrder.compareTo(b.generationOrder);
            return c != 0 ? c : _byCatalogue(a, b);
          })
        : _order;
    final users = {
      for (final MapEntry(:key, :value) in byUserBookId.entries) value.key: key,
    };
    final ranks = <int, int>{};
    var rank = 0;
    int? row;
    for (final e in entries) {
      final library = _libraryId(e.filePath);
      final id = library ?? users[e.filePath];
      if (id == null) continue;
      final next = library == null
          ? null
          : byGeneration
          ? e.generationOrder
          : 0;
      if (next == null || next != row) rank++;
      row = next;
      ranks[id] = rank;
    }
    return ranks;
  }();

  static Future<BookCatalog> load() async {
    final catalog = BookCatalog({});
    await catalog.refresh(await DataRepository.instance.library);
    return catalog;
  }

  /// Takes the books of [library], the app's library as it is now.
  Future<void> refresh(Library library) async {
    await BookFacetMetadataCache.instance.warmUp();
    final official = <int, CatalogBook>{};
    final others = <String, CatalogBook>{};
    for (final book in library.getIndexableBooks()) {
      final entry = _entry(book);
      if (_isOfficial(book)) {
        official[book.id!] = entry;
      } else {
        others[entry.key] = entry;
      }
    }
    byId
      ..clear()
      ..addAll(official);
    byKey
      ..clear()
      ..addAll(others);
    this.library = library;
    _hiddenFor = null;
    _unsearchable = null;
  }

  /// A book of seforim.db. A PDF is a file, and its id may be that of the text
  /// book beside it.
  static bool _isOfficial(Book book) =>
      book.id != null && book.source is OfficialBookSource && book is! PdfBook;

  static CatalogBook _entry(Book book) => CatalogBook(
    book,
    BookIdentity.indexedFilePath(book),
    <String>[
      BookFacet.buildFacetPath(
        title: book.title,
        topics: book.topics,
        externalLibraryId: book.externalLibraryId,
        bookId: book.id,
        source: book.source,
        categoryPath: book.category?.path ?? book.categoryPath,
        fileType: book.fileType,
        filePath: book is FileBook ? book.path : book.filePath,
      ),
      ...BookFacetMetadataCache.instance.extraFacetsForBook(
        book,
        isFoundational:
            // ignore: invalid_use_of_visible_for_testing_member
            IndexingRepository.foundationalTierForBook(book) != null,
      ),
    ],
  );

  /// Re-reads the books outside the official library from the app's current
  /// library: a folder of user documents added after the library opened has
  /// books [byKey] did not hold, so their hits found no book (a PDF hit then
  /// opened as text).
  Future<void> refreshUserBooks() async {
    final library = await DataRepository.instance.library;
    byKey
      ..clear()
      ..addAll({
        for (final book in library.getIndexableBooks())
          if (!_isOfficial(book))
            BookIdentity.indexedFilePath(book): _entry(book),
      });
  }

  /// Maps the user index's documents to the app's books by key.
  void attachUserDocuments(List<UserDocumentInfo> docs) {
    byUserBookId.clear();
    _ranks.clear();
    for (final d in docs) {
      if (byKey[appUserKey(d.key)] case final b?) byUserBookId[d.bookId] = b;
    }
  }

  /// The real book behind an engine book id (a notes book: its book; a user
  /// document: the app's book of that key).
  CatalogBook? of(int bookId) =>
      byUserBookId[bookId] ??
      byId[isVirtualId(bookId) ? bookId - noteIdBase : bookId];

  static bool _under(String facet, String filter) {
    if (filter == '/' || filter.isEmpty) return true;
    final f = filter.endsWith('/')
        ? filter.substring(0, filter.length - 1)
        : filter;
    return facet == f || facet.startsWith('$f/');
  }

  /// The engine book filter for the app's facets: null = every book. The
  /// category facets are OR-ed; each dimension (author / era / base) narrows
  /// them: OR inside a dimension, AND between them. Notes books follow their book.
  /// Hidden library books ([hidden]) and [_unsearchableBooks] are left out, with
  /// their notes books, also when [facets] name them (a saved scope may).
  /// [hidden] null: a search inside an open book, which reads both.
  List<int>? booksFor(
    List<String> facets, {
    HiddenLibrarySelection? hidden = const HiddenLibrarySelection(),
  }) {
    final cats = FacetHelper.categoryFacetsOf(facets);
    final dims = FacetHelper.dimensionFacetsOf(facets);
    // `/era/x` -> era, `/author/x` -> author, `/base` -> base
    final dimensions = groupBy(dims, (d) => d.split('/')[1]).values;
    final skip = hidden == null
        ? staleBooks
        : {...hiddenBookIds(hidden), ..._unsearchableBooks};
    final all =
        dims.isEmpty &&
        (cats.isEmpty || cats.any((c) => c == '/' || c.isEmpty));
    if (all && skip.isEmpty) return null;
    final ids = <int>[];
    bool matches(List<String> f) {
      if (all) return true;
      final catOk =
          cats.isEmpty ||
          cats.any(
            (c) =>
                f.any((x) => !FacetHelper.isDimensionFacet(x) && _under(x, c)),
          );
      return catOk &&
          dimensions.every(
            (values) => values.any((d) => f.any((x) => _under(x, d))),
          );
    }

    for (final e in byId.entries) {
      if (skip.contains(e.key)) continue;
      if (matches(e.value.facets)) {
        ids
          ..add(e.key)
          ..add(noteIdBase + e.key);
      }
    }
    // user documents: the same facets as the old engine indexed with them
    for (final e in byUserBookId.entries) {
      if (matches(e.value.facets)) ids.add(e.key);
    }
    return ids;
  }
}
