import 'dart:async';
import 'dart:isolate';

import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/models/books.dart' show PdfBook;
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;
import 'package:otzaria/search/models/search_engine_types.dart'
    show ResultsOrder;
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchEngineRequest;
import 'package:otzaria/search/seforim/app_seforim_db.dart' show AppSeforimDb;
import 'package:otzaria/search/seforim/noted_line.dart' show notedLinesOf;
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_snippet.dart' show snippetHtml;
import 'package:otzaria/semantic_search/engine/resolved_result_list.dart';
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria_search/async_search.dart' show SearchWorker;
import 'package:otzaria_search/otzaria_search.dart'
    show PlacedHit, SearchCancelToken, SearchOptions;
import 'package:otzaria_search/seforim_db.dart' show SearchHit;

/// What the keyed backend needs from the app: the library index's worker,
/// the full-text side of a combined search, and where a line opens.
abstract interface class KeyedSemanticHost {
  /// The worker of the library index (full-text and semantic calls share it).
  Future<SearchWorker> worker();

  /// Bumped when the library index is reopened (open result lists restart).
  int get generation;

  /// The full-text side of [request] (null: semantic only).
  Future<SearchOptions?> fullText(SemanticSearchRequest request);

  /// The engine books in the order [order] shows them; empty for relevance.
  Future<List<int>> bookOrder(ResultsOrder order);

  /// The place of each book in the order [order] shows them, personal books
  /// too; null for relevance.
  Future<Map<int, int>?> bookRanks(ResultsOrder order);

  /// The library's foundational books, which relevance prefers slightly.
  Future<Set<int>> foundationalBooks();

  /// The engine books of the app's facets (null: every book). [insideBook]: see
  /// [SearchEngineRequest.insideBook].
  Future<List<int>?> booksFor(List<String> facets, {bool insideBook = false});

  /// The lines of personal and attached books the words of [request] find,
  /// each with its place among all the lines they find (0 first).
  Future<List<({int place, ShownLine line})>> personal(
    SemanticSearchRequest request, {
    SearchCancelToken? cancel,
  });

  /// The texts of these lines (absent: unknown).
  Future<Map<int, String>> texts(List<int> lineIds);

  /// The text of a line, null when it is not of the book [filePath].
  Future<String?> lineText(int lineId, {required String filePath});

  /// The live lines of these places ([resolveVectorPlaces]).
  Future<List<ResolvedPlace>> resolve(String? keyFile, List<HitPlace> places);

  /// The passage each vector stands for ([embeddedPassagesOf]).
  Future<List<String?>> passages(List<({int id, int window})> lines);

  /// The snippet of each of [texts] (by line id, all in [books]) with the
  /// words of [request] marked; absent when they are not found in it.
  Future<Map<int, String>> marked(
    SemanticSearchRequest request,
    Map<int, String> texts,
    Set<int> books,
  );

  /// The reference (heRef) of these lines.
  Future<Map<int, String>> references(List<int> lineIds);

  /// A book's title, the key the app's results carry for it, and whether its
  /// lines are named by their page.
  Future<({String title, String filePath, bool isPdf})> book(int bookId);

  /// The engine book id of a result key (null: not a library book).
  Future<int?> bookIdOf(String filePath);
}

/// [KeyedSemanticHost] over the app's open library ([SeforimBackend]).
class AppKeyedSemanticHost implements KeyedSemanticHost {
  AppKeyedSemanticHost();

  SeforimBackend get _b => SeforimBackend.instance;

  @override
  Future<SearchWorker> worker() async => (await _b.library()).$1.worker;

  @override
  int get generation => _b.generation;

  @override
  Future<SearchOptions?> fullText(SemanticSearchRequest r) async {
    if (r.retrievalMode == SemanticRetrievalMode.semanticOnly) return null;
    final ops = await _b.operations();
    return ops.smartOptions(
      SearchEngineRequest(
        query: r.query,
        facets: r.facets,
        insideBook: r.insideBook,
        searchMode: r.lexicalMode == SemanticLexicalMode.fuzzy
            ? SearchMode.fuzzy
            : SearchMode.exact,
        distance: r.effectiveFuzzyMaxDistance,
        matchNikud: r.matchNikud,
        matchTaamim: r.matchTaamim,
        order: r.order,
      ),
    );
  }

  @override
  Future<List<int>?> booksFor(
    List<String> facets, {
    bool insideBook = false,
  }) async {
    final (_, catalog) = await _b.library();
    return catalog.booksFor(
      facets,
      hidden: insideBook ? null : const HiddenLibraryStore().load(),
    );
  }

  /// כמה מהשורות שנמצאו במילים משתתפות בדירוג, כמו במנוע.
  static const _rankedLines = 10000;

  @override
  Future<List<({int place, ShownLine line})>> personal(
    SemanticSearchRequest request, {
    SearchCancelToken? cancel,
  }) async {
    final (lib, catalog) = await _b.library();
    if (catalog.byUserBookId.isEmpty) return const [];
    final options = await fullText(request);
    if (options == null) return const [];
    final scope = options.books;
    final books = [
      for (final id in scope ?? catalog.byUserBookId.keys)
        if (catalog.byUserBookId.containsKey(id)) id,
    ];
    if (books.isEmpty) return const [];

    Future<List<PlacedHit>> found(List<int>? among) async {
      final session = await lib.worker.searchStreaming(
        options..books = among,
        cancel: cancel,
      );
      try {
        await session.pull(_rankedLines);
        return await session.hits(0, _rankedLines);
      } finally {
        await session.close();
      }
    }

    var hits = await found(books);
    if (hits.isEmpty) return const [];
    // בסדר ספרים המקום נקבע לפי הספר, ולא לפי שאר מה שנמצא
    if (request.order == ResultsOrder.relevance &&
        (scope == null || scope.length > books.length)) {
      hits = await found(scope);
    }
    final placed = [
      for (final (place, hit) in hits.indexed)
        if (catalog.byUserBookId.containsKey(hit.bookId)) (place, hit),
    ];
    final sources = await lib.lineSources([
      for (final (_, hit) in placed) hit.lineId,
    ]);
    return [
      for (final (i, (place, hit)) in placed.indexed)
        if (sources[i] case final source?)
          (
            place: place,
            line: (
              book: hit.bookId,
              line: catalog.of(hit.bookId)?.book is PdfBook
                  ? source.locator
                  : source.line,
              id: hit.lineId,
            ),
          ),
    ];
  }

  @override
  Future<Map<int, String>> texts(List<int> lineIds) async {
    if (lineIds.isEmpty) return const {};
    final (lib, _) = await _b.library();
    // a line with its footnotes when the index holds them as its parts
    final texts = await lib.withNotes(
      Map.of(await lib.source.lineTexts(lineIds)),
    );
    final others = [
      for (final id in lineIds)
        if (!texts.containsKey(id)) id,
    ];
    if (others.isNotEmpty) {
      final personal = await lib.userLineTexts(others);
      for (final (i, id) in others.indexed) {
        if (personal[i] case final text?) texts[id] = text;
      }
    }
    return texts;
  }

  @override
  Future<String?> lineText(int lineId, {required String filePath}) =>
      _b.lineText(lineId, filePath: filePath);

  @override
  Future<List<int>> bookOrder(ResultsOrder order) async {
    if (order == ResultsOrder.relevance) return const [];
    final entries = [
      ...await IndexingRepository.buildBookOrder(
        await DataRepository.instance.library,
      ),
    ];
    final byGeneration = order == ResultsOrder.generation;
    entries.sort((a, b) {
      final c = byGeneration
          ? a.generationOrder.compareTo(b.generationOrder)
          : 0;
      return c != 0 ? c : a.catalogueOrder.compareTo(b.catalogueOrder);
    });
    return [
      for (final e in entries)
        if (e.filePath.startsWith('id:'))
          ?int.tryParse(e.filePath.substring(3)),
    ];
  }

  @override
  Future<Map<int, int>?> bookRanks(ResultsOrder order) async =>
      order == ResultsOrder.relevance
      ? null
      : (await _b.library()).$2.ranks(order);

  (int, Set<int>)? _foundational;

  @override
  Future<Set<int>> foundationalBooks() async {
    final (lib, _) = await _b.library();
    final db = lib.source;
    if (db is! AppSeforimDb) return const {};
    final cached = _foundational;
    if (cached != null && cached.$1 == generation) return cached.$2;
    final books = db.baseBooks();
    _foundational = (generation, books);
    return books;
  }

  (String?, int)? _scannedOf;
  final _scanned = <int, ScannedBook>{};

  @override
  Future<List<ResolvedPlace>> resolve(
    String? keyFile,
    List<HitPlace> places,
  ) async {
    final (lib, _) = await _b.library();
    final db = lib.source;
    if (db is! AppSeforimDb) {
      return List.filled(places.length, (here: null, match: null));
    }
    final of = (keyFile, generation);
    if (_scannedOf != of) {
      _scannedOf = of;
      _scanned.clear();
    }
    final found = await _resolve(db.path, keyFile, places, {
      for (final place in places) place.book: ?_scanned[place.book],
    });
    if (_scannedOf == of) _scanned.addAll(found.scanned);
    return found.places;
  }

  static Future<({List<ResolvedPlace> places, Map<int, ScannedBook> scanned})>
  _resolve(
    String database,
    String? keyFile,
    List<HitPlace> places,
    Map<int, ScannedBook> known,
  ) => Isolate.run(
    () => resolveVectorPlaces(
      database: database,
      keyFile: keyFile,
      places: places,
      known: known,
    ),
  );

  @override
  Future<List<String?>> passages(List<({int id, int window})> lines) async {
    if (lines.isEmpty) return const [];
    final (lib, _) = await _b.library();
    final db = lib.source;
    return db is AppSeforimDb
        ? embeddedPassagesOf(db.sql, lines)
        : List.filled(lines.length, null);
  }

  @override
  Future<Map<int, String>> marked(
    SemanticSearchRequest request,
    Map<int, String> texts,
    Set<int> books,
  ) async {
    final options = await fullText(request);
    if (options == null || texts.isEmpty) return const {};
    final (lib, _) = await _b.library();
    // הסימון נקבע לפי הטקסטים; צמצום הספרים חוסך חיפוש חוזר בכל הספרייה
    final session = await lib.worker.searchStreaming(
      options..books = books.toList(),
    );
    try {
      final snippets = await session.locateBatch(texts.values.toList());
      final notedLines = notedLinesOf(lib.source as AppSeforimDb, texts);
      return {
        for (final (i, MapEntry(key: id, value: text)) in texts.entries.indexed)
          if (snippets[i] case final snippet?)
            id: snippetHtml(
              SearchHit(
                hitIndex: 0,
                lineId: id,
                bookId: 0,
                bookTitle: '',
                lineIndex: 0,
                reference: '',
                text: text,
                snippet: snippet,
              ),
              notedLines[id],
            ),
      };
    } finally {
      await session.close();
    }
  }

  @override
  Future<Map<int, String>> references(List<int> lineIds) async {
    if (lineIds.isEmpty) return const {};
    final (lib, _) = await _b.library();
    final sources = await lib.lineSources(lineIds);
    final personal = {
      for (final (i, id) in lineIds.indexed) id: ?sources[i],
    };
    return {
      ...await lib.source.heRefs([
        for (final id in lineIds)
          if (!personal.containsKey(id)) id,
      ]),
      ...await (await _b.operations()).userReferences(personal),
    };
  }

  @override
  Future<({String title, String filePath, bool isPdf})> book(int bookId) async {
    final (_, catalog) = await _b.library();
    final b = catalog.of(bookId);
    return (
      title: b?.book.title ?? '',
      filePath: b?.key ?? 'id:$bookId',
      isPdf: b?.book is PdfBook,
    );
  }

  @override
  Future<int?> bookIdOf(String filePath) async {
    if (filePath.startsWith('id:')) return int.tryParse(filePath.substring(3));
    final (_, catalog) = await _b.library();
    for (final e in catalog.byId.entries) {
      if (e.value.key == filePath) return e.key;
    }
    return null;
  }
}
