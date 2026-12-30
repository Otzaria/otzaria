import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_search_engine_operations.dart';

export 'package:otzaria/search/search_engine_gateway.dart'
    show SearchEngineRequest;

/// ה-snapshot נלכד לפני תחילת הזרם, ונישא על העדכון הראשון בלבד. עטיפת
/// העדכון הקיים משמרת את מספר המנות ואת כל השדות גם לצרכני תוספים.
class SearchSnapshotUpdate extends SearchStreamUpdate {
  final String snapshot;
  final SearchStreamUpdate update;

  SearchSnapshotUpdate(this.snapshot, this.update)
    : super(
        totalCount: update.totalCount,
        bookCounts: update.bookCounts,
        results: update.results,
        truncated: update.truncated,
        groupCount: update.groupCount,
      );
}

/// העמוד שייך לתוכן או לסדר שונים מאלה של התוצאות שכבר מוצגות.
class SearchSnapshotChanged implements Exception {
  const SearchSnapshotChanged();
}

/// Performs a search operation across indexed texts.
class SearchRepository {
  final SearchEngineGateway _gateway;
  final Future<SearchEngineOperations> Function()? _engineProvider;

  const SearchRepository({
    this._gateway = const SearchEngineGateway(),
    this._engineProvider,
  });

  Future<SearchEngineOperations> _engine({SearchEngineRequest? request}) async {
    final provider = _engineProvider;
    if (provider != null) return provider();

    return engineOperations();
  }

  /// The app's search engine operations (the seforim engine).
  static Future<SearchEngineOperations> engineOperations() =>
      (debugEngine ?? SeforimBackend.instance.operations)();

  /// Replaces the seforim engine for every repository without its own
  /// provider (widget tests that search through the app's own blocs).
  @visibleForTesting
  static Future<SearchEngineOperations> Function()? debugEngine;

  /// Cancels the engine calls of [requestId]. [engineOperations] would wait
  /// for the very engine that the search keeps busy.
  static Future<void> cancelEngineSearch(int requestId) async {
    if (debugEngine case final engine?) {
      return (await engine()).cancelLexicalSearch(requestId);
    }
    SeforimSearchEngineOperations.cancel(requestId);
  }

  /// ביטוי ליטרלי בסדר הקטלוג, ללא הרחבות של מילות השאילתה.
  Future<List<SearchResult>> searchLiteralPhrase(
    String query,
    List<String> facets,
    int limit, {
    int offset = 0,
    bool includeAdjacentLine = false,
  }) async {
    final engine = await _engine();
    final request = SearchEngineRequest(
      query: query,
      facets: facets,
      limit: limit,
      offset: offset,
      order: ResultsOrder.catalogue,
    );
    return _gateway.searchLiteralPhrase(
      engine,
      request,
      includeAdjacentLine: includeAdjacentLine,
    );
  }

  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async {
    final engine = await _engine(request: request);
    final expected = request.expectedSnapshot;
    if (expected != null) await _verifySnapshot(engine, expected, request);
    final results = await _gateway.search(engine, request);
    if (expected != null) {
      // the operations of before the search know only the state of then
      await _verifySnapshot(await _engine(), expected, request);
    }
    return results;
  }

  /// השורה הראשונה של [facet] בתוצאות של [request] (#7625); null כשהמנוע
  /// אינו יודע אותה במדויק.
  Future<int?> firstRowOf(SearchEngineRequest request, String facet) async {
    final engine = await _engine(request: request);
    final expected = request.expectedSnapshot;
    if (expected != null) await _verifySnapshot(engine, expected, request);
    final row = await _gateway.firstRowOf(engine, request, facet);
    if (expected != null) {
      await _verifySnapshot(await _engine(), expected, request);
    }
    return row;
  }

  /// תבנית לקורא PDF מהמילים שהמנוע התאים בו (הדגשת מילים בעמוד).
  Future<HighlightPattern?> preparePdfWordHighlightPattern(
    SearchEngineRequest request, {
    required String indexedFilePath,
  }) async {
    if (indexedFilePath.isEmpty) return null;
    final engine = await _engine(request: request);
    return engine.preparePdfWordHighlightPattern(
      request,
      indexedFilePath: indexedFilePath,
    );
  }

  /// מאמת שמקורות החיפוש והאינדקס עדיין תואמים לעמוד שכבר נשלף.
  Future<void> verifySearchSnapshot(
    String expected, {
    SearchEngineRequest? request,
  }) async => _verifySnapshot(await _engine(), expected, request);

  Future<void> _verifySnapshot(
    SearchEngineOperations engine,
    String expected,
    SearchEngineRequest? request,
  ) async {
    if (engine is! SearchSnapshotEngineOperations) {
      throw const SearchSnapshotChanged();
    }
    final current = await (engine as SearchSnapshotEngineOperations)
        .searchSnapshot();
    if (current == expected) return;
    throw const SearchSnapshotChanged();
  }

  /// חיפוש חכם בסדר הספר, בלי חיתוך לפי דירוג סמנטי.
  Future<List<SearchResult>> searchSmartLexical(
    SearchEngineRequest request,
  ) async => (await _engine(request: request)).searchSmartLexical(request);

  /// Performs a combined search + count in a single engine pass.
  /// Returns total hit count alongside paged results, without streaming.
  /// Prefer this over separate search() + count() calls when streaming is not needed.
  ///
  /// Returns a Future containing [SearchPageResult] with results and totalCount
  Future<SearchPageResult> searchTextsAndCount(
    SearchEngineRequest request,
  ) async => _gateway.searchAndCount(await _engine(request: request), request);

  /// עוצר במנוע את קריאות החיפוש שנשאו את [requestId] (זרם, ספירות, `/…/`).
  /// לא נוגע במנוע שעוד לא נפתח.
  Future<void> cancelLexicalSearch(int requestId) async {
    final provider = _engineProvider;
    if (provider == null) {
      return TantivyDataProvider.instance.cancelLexicalSearch(requestId);
    }
    await (await provider()).cancelLexicalSearch(requestId);
  }

  /// חיפוש בזרם של chunks. האירוע הראשון נושא גם את הספירה הכוללת
  /// ואת הספירה לפי ספר — מחושבות באותו מעבר אינדקס של החיפוש עצמו, במקום
  /// שלוש ריצות נפרדות של אותה שאילתה.
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) async* {
    final engine = await _engine(request: request);
    String? snapshot = engine is SearchSnapshotEngineOperations
        ? await (engine as SearchSnapshotEngineOperations).searchSnapshot()
        : null;
    await for (final update in _gateway.searchStreamWithCounts(
      engine,
      request,
      chunkSize: chunkSize,
    )) {
      yield snapshot == null ? update : SearchSnapshotUpdate(snapshot, update);
      snapshot = null;
    }
  }
}
