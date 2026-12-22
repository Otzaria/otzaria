import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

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

  Future<SearchEngineOperations> _engine() async {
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
    final engine = await _engine();
    final expected = request.expectedSnapshot;
    if (expected != null) await _verifySnapshot(engine, expected);
    final results = await _gateway.search(engine, request);
    if (expected != null) await _verifySnapshot(engine, expected);
    return results;
  }

  Future<void> _verifySnapshot(
    SearchEngineOperations engine,
    String expected,
  ) async {
    if (engine is! SearchSnapshotEngineOperations ||
        await (engine as SearchSnapshotEngineOperations).searchSnapshot() !=
            expected) {
      throw const SearchSnapshotChanged();
    }
  }

  /// חיפוש חכם בסדר הספר, בלי חיתוך לפי דירוג סמנטי.
  Future<List<SearchResult>> searchSmartLexical(
    SearchEngineRequest request,
  ) async => (await _engine()).searchSmartLexical(request);

  /// Performs a combined search + count in a single engine pass.
  /// Returns total hit count alongside paged results, without streaming.
  /// Prefer this over separate search() + count() calls when streaming is not needed.
  ///
  /// Returns a Future containing [SearchPageResult] with results and totalCount
  Future<SearchPageResult> searchTextsAndCount(
    SearchEngineRequest request,
  ) async => _gateway.searchAndCount(await _engine(), request);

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
    final engine = await _engine();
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
