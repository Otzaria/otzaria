import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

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

  Future<SearchEngineOperations> _engine({
    SearchEngineRequest? request,
    bool morphology = false,
  }) async {
    final provider = _engineProvider;
    if (provider != null) return provider();

    final owner = TantivyDataProvider.instance;
    final engine = await (morphology
        ? owner.engineForMorphology()
        : request == null
        ? owner.engine
        : owner.engineForSearch(request));
    await AttachedLibraryRegistry.instance.engineSourcesSettled;
    return RustSearchEngineOperations(engine);
  }

  Future<SemanticSearchEngineOperations> _semanticEngine({
    bool searching = false,
  }) async {
    final engine = await _engine(morphology: searching);
    if (engine case final SemanticSearchEngineOperations semanticEngine) {
      return semanticEngine;
    }
    throw StateError('מנוע החיפוש שסופק אינו תומך בפעולות סמנטיות');
  }

  /// מבצע חיפוש לקסיקלי, היברידי או סמנטי דרך חוזה המנוע המאוחד.
  Future<SemanticSearchResponse> searchSemantic(
    SemanticSearchRequest request,
  ) async {
    return _gateway.searchSemantic(
      await _semanticEngine(searching: true),
      request,
    );
  }

  /// פותח session סמנטי. המודל נטען עצלנית בתחילת האינדוקס.
  Future<SemanticStatus> configureSemantic(SemanticConfigInput config) async {
    return _gateway.configureSemantic(await _semanticEngine(), config);
  }

  /// סוגר את ה-session הסמנטי ומאפשר להגדיר מודל או שורש אחרים.
  Future<void> disableSemantic() async {
    return _gateway.disableSemantic(await _semanticEngine());
  }

  /// מחזיר את זמינות ה-backend, מצב המודל ונתוני האינדקס הסמנטי.
  Future<SemanticStatus> semanticStatus() async {
    return _gateway.semanticStatus(await _semanticEngine());
  }

  /// מחשב אילו ספרים נוספו, השתנו או הוסרו מאז האינדוקס האחרון.
  Future<SemanticIndexDiff> semanticIndexDiff() async {
    return _gateway.semanticIndexDiff(await _semanticEngine());
  }

  /// מוסיף או מעדכן ספרים באינדקס הסמנטי.
  Future<SemanticIndexingSummary> semanticIndexBooks(
    List<SemanticBookInput> books,
  ) async {
    return _gateway.semanticIndexBooks(await _semanticEngine(), books);
  }

  /// מסיר ספרים מהאינדקס הסמנטי לפי מפתחות המקור שלהם.
  Future<SemanticRemoveResult> removeSemanticBooks(
    List<String> sourceBookKeys,
  ) async {
    return _gateway.removeSemanticBooks(
      await _semanticEngine(),
      sourceBookKeys,
    );
  }

  /// מוחק את כל הווקטורים וה-manifest של האינדקס הסמנטי.
  Future<SemanticResetResult> resetSemanticIndex() async {
    return _gateway.resetSemanticIndex(await _semanticEngine());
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
    if (expected != null) await _verifySnapshot(engine, expected, request);
    return results;
  }

  /// תבנית לקורא PDF, אם הספר נכתב כמסמכי עמוד.
  Future<HighlightPattern?> preparePdfWordHighlightPattern(
    SearchEngineRequest request, {
    required String indexedFilePath,
  }) async {
    if (indexedFilePath.isEmpty ||
        (_engineProvider == null &&
            !TantivyDataProvider.instance.isInitialized.value)) {
      return null;
    }
    final engine = await _engine(request: request);
    return engine is RustSearchEngineOperations
        ? engine.preparePdfWordHighlightPattern(
            request,
            indexedFilePath: indexedFilePath,
          )
        : null;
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
    if (request != null && !TantivyDataProvider.usesDictionaries(request)) {
      final unchanged = _withoutDictionaryEpoch(current);
      if (unchanged != null && unchanged == _withoutDictionaryEpoch(expected)) {
        return;
      }
    }
    throw const SearchSnapshotChanged();
  }

  // Dictionaries load on first use and bump the snapshot's third field, which
  // cannot change a request that reads none. Another format compares whole.
  static String? _withoutDictionaryEpoch(String snapshot) {
    final fields = snapshot.split(':');
    return fields.length == 4 ? (fields..removeAt(2)).join(':') : null;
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
