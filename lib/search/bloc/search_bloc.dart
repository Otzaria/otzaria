import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/search/models/search_engine_types.dart';

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/search/active_lexical_searches.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/search/search_paint_trace.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/models/search_completion.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/models/search_result_pages.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show LexicalSearchRequestIds, isSearchCancelledError, SearchCountProgress;
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:flutter/foundation.dart';

/// צילום קלטי ספירת ה-facets ברגע בניית החתימה. אירועי *WithoutSearch יכולים
/// לשנות את ה-state בזמן שהספירה רצה ברקע — הספירה חייבת לרוץ בדיוק עם
/// הערכים שנחתמו, אחרת ספירה של state חדש נשמרת תחת חתימה ישנה.
typedef _FacetRecountInputs = ({
  List<String> scopeFacets,
  bool fuzzy,
  int distance,
  SearchMode searchMode,
  String negativeQuery,
  SearchScope proximityScope,
  WordMatchMode wordMatchMode,
  int wordMatchCount,
  bool anyOrder,
});

typedef IndexedBookResolution = ({Book? book, bool isStale});

class SearchBloc extends Bloc<SearchEvent, SearchState> {
  final SearchRepository _repository;
  final Future<void> Function()? _waitForFirstResultFrame;
  int _facetAggregationVersion = 0;
  int _searchRequestId = 0;

  /// מזהה הביטול במנוע של החיפוש הנוכחי; חיפוש חדש או סגירה מבטלים אותו.
  int? _engineRequestId;
  StreamIterator<SearchStreamUpdate>? _searchStream;

  /// כמה זמן חיפוש יכול לרוץ בלי תוצאה ראשונה לפני שמציעים למשתמש לעצור אותו.
  static const Duration defaultSlowSearchAfter = Duration(seconds: 10);
  final Duration _slowSearchAfter;
  Timer? _slowSearchTimer;

  final _submitted = Expando<({Stopwatch elapsed, int session})>();
  SearchPaintTrace? _paintTrace;
  SearchPaintTrace? get paintTrace => _paintTrace;

  @override
  void onEvent(SearchEvent event) {
    if (event is UpdateSearchQuery) {
      final session = DeveloperDiagnostics.instance.collectionSession;
      if (session != null) {
        _submitted[event] = (elapsed: Stopwatch()..start(), session: session);
      }
    }
    super.onEvent(event);
  }

  TrackedLexicalSearch? _tracked;

  /// תמונת האינדקס שנלכדה לפני הזרם של התוצאות המוצגות.
  String? _searchSnapshot;
  ({SearchEngineRequest request, int total})? _appliedSearch;

  bool get canExportResults =>
      !isClosed &&
      _appliedSearch != null &&
      _searchSnapshot != null &&
      !state.isLoading &&
      !state.isCounting &&
      state.errorMessage == null &&
      state.results.isNotEmpty;

  SearchResultsExportCubit? createResultsExport({
    required Future<String?> Function(SearchResult) formatResult,
  }) {
    if (!canExportResults) return null;
    final applied = _appliedSearch!;
    return SearchResultsExportCubit(
      query: state.searchQuery,
      total: applied.total,
      request: applied.request.copyWith(expectedSnapshot: _searchSnapshot),
      repository: _repository,
      formatResult: formatResult,
      truncated: state.resultsTruncated,
    );
  }

  SearchResultsExportCubit? createPreparedResultsExport({
    required Future<PreparedSearchResultExport?> Function(SearchResult)
    prepareResult,
    required int maxResults,
    required int maxCharacters,
    int reservedCharacters = 0,
  }) {
    final applied = _appliedSearch;
    if (applied == null || !canExportResults) return null;
    return SearchResultsExportCubit.prepared(
      query: state.searchQuery,
      total: applied.total,
      request: applied.request.copyWith(expectedSnapshot: _searchSnapshot),
      repository: _repository,
      prepareResult: prepareResult,
      truncated: state.resultsTruncated,
      maxResults: maxResults,
      maxCharacters: maxCharacters,
      reservedCharacters: reservedCharacters,
    );
  }

  /// חתימת החיפוש שעבורו חושבו ספירות ה-facets שב-state כרגע.
  /// מאפשרת לדלג על ספירת כל-האינדקס (countByBook) כשלחיצה על קטגוריה
  /// מפעילה חיפוש חוזר עם אותה שאילתה ואותן אפשרויות — התוצאה זהה ממילא.
  String? _facetCountsSignature;

  /// ספירות המנוע לפי ספר שמהן נבנו הספירות שב-state.
  Map<String, int>? _facetBookCounts;

  /// טעינת הקטלוג (DataRepository.libraryCacheIdentity) שממנה נבנו.
  Object? _facetCatalog;

  /// מקור הפרמטרים המתקדמים בחיפוש-מחדש פנימי — הם חיים באירוע בלבד.
  UpdateSearchQuery? _lastUserSearch;

  final StreamController<SearchCompletion> _completions =
      StreamController<SearchCompletion>.broadcast();

  /// חיפושים שהסתיימו בהצלחה, פעם אחת לכל חיפוש: אחרי שהתוצאות והמונה
  /// הסופיים נכנסו ל-state. חיפוש שבוטל, הוחלף או נכשל אינו נפלט, וגם לא
  /// "טען עוד" — אלה המשך של אותו חיפוש. שינוי הגדרה שמריץ חיפוש מחדש
  /// (מיון, מספר תוצאות, מרווח) הוא חיפוש חדש ונפלט שוב.
  Stream<SearchCompletion> get completions => _completions.stream;

  /// מאפשר לחלון להירשם גם כשהחיפוש הסתיים לפני שהטאב נוסף לרשימה.
  SearchCompletion? get lastCompletion => _lastCompletion;
  SearchCompletion? _lastCompletion;

  @visibleForTesting
  SearchRepository get repositoryForTesting => _repository;

  @visibleForTesting
  String facetRecountSignatureForTesting(UpdateSearchQuery event) =>
      _facetRecountSignature(event.query, event, _currentFacetRecountInputs());

  @visibleForTesting
  String? get facetCountsSignatureForTesting => _facetCountsSignature;

  static int _defaultDistanceForMode(SearchMode mode) {
    return mode == SearchMode.fuzzy ? kMaxFuzzyDistance : 0;
  }

  static SearchConfiguration _normalizeInitialConfiguration(
    SearchConfiguration configuration,
  ) {
    if (configuration.searchMode != SearchMode.fuzzy) return configuration;

    final distance = configuration.distance.clamp(0, kMaxFuzzyDistance).toInt();
    return distance == configuration.distance
        ? configuration
        : configuration.copyWith(distance: distance);
  }

  static int _resolveDistanceForModeChange(
    SearchMode currentMode,
    SearchMode newMode,
    int currentDistance,
  ) {
    final currentDefault = _defaultDistanceForMode(currentMode);
    final distance = currentDistance != currentDefault
        ? currentDistance
        : _defaultDistanceForMode(newMode);
    // מרווח מילים שנשמר ממצב אחר עלול לחרוג ממה שהמנוע המקורב מכבד.
    return newMode == SearchMode.fuzzy
        ? distance.clamp(0, kMaxFuzzyDistance).toInt()
        : distance;
  }

  SearchBloc({
    SearchConfiguration? initialConfiguration,
    this._repository = const SearchRepository(),
    this._waitForFirstResultFrame,
    this._slowSearchAfter = defaultSlowSearchAfter,
  }) : super(
         SearchState(
           configuration: _normalizeInitialConfiguration(
             initialConfiguration ?? const SearchConfiguration(),
           ),
         ),
       ) {
    on<UpdateSearchQuery>(_onUpdateSearchQuery);
    on<RerunSearch>((_, _) => _reSearch());
    on<StopSearch>(_onStopSearch);
    on<UpdateDistance>(_onUpdateDistance);
    on<UpdateDistanceWithoutSearch>(_onUpdateDistanceWithoutSearch);
    on<UpdateProximityScopeWithoutSearch>(_onUpdateProximityScopeWithoutSearch);
    on<UpdateWordMatchMode>(_onUpdateWordMatchMode);
    on<UpdateWordMatchModeWithoutSearch>(_onUpdateWordMatchModeWithoutSearch);
    on<UpdateWordOrder>(_onUpdateWordOrder);
    on<UpdateWordOrderWithoutSearch>(_onUpdateWordOrderWithoutSearch);
    on<ToggleSearchMode>(_onToggleSearchMode);
    on<SetSearchMode>(_onSetSearchMode);
    on<SetSearchModeWithoutSearch>(_onSetSearchModeWithoutSearch);
    on<UpdatePluginSearchSelectionsWithoutSearch>(
      _onUpdatePluginSearchSelectionsWithoutSearch,
    );
    on<AddFacet>(_onAddFacet);
    on<RemoveFacet>(_onRemoveFacet);
    on<SetFacet>(_onSetFacet);
    on<SetFacetsWithoutSearch>(_onSetFacetsWithoutSearch);
    on<UpdateSortOrder>(_onUpdateSortOrder);
    on<UpdateResultGrouping>(_onUpdateResultGrouping);
    on<UpdateNumResults>(_onUpdateNumResults);
    on<ResetSearch>(_onResetSearch);
    on<UpdateFilterQuery>(_onUpdateFilterQuery);
    on<ClearFilter>(_onClearFilter);
    on<UpdateFacetCounts>(_onUpdateFacetCounts);
    on<ReplaceFacetCounts>(_onReplaceFacetCounts);
    on<LoadMoreResults>(_onLoadMoreResults);
    on<LoadEarlierResults>(_onLoadEarlierResults);
    on<JumpToFacet>(_onJumpToFacet);
  }

  SearchQuerySnapshot? _snapshotFor(
    UpdateSearchQuery event,
    SearchConfiguration configuration,
  ) => event.query.trim().isEmpty
      ? null
      : SearchQuerySnapshot(
          query: event.query,
          negativeQuery: event.negativeQuery ?? state.negativeQuery,
          configuration: configuration,
          customSpacing: event.customSpacing ?? const {},
          alternativeWords: event.alternativeWords ?? const {},
          searchOptions: event.searchOptions ?? const {},
          negativeCustomSpacing: event.negativeCustomSpacing ?? const {},
          negativeAlternativeWords: event.negativeAlternativeWords ?? const {},
          negativeSearchOptions: event.negativeSearchOptions ?? const {},
        );

  Future<void> _onUpdateSearchQuery(
    UpdateSearchQuery event,
    Emitter<SearchState> emit,
  ) async {
    if (isClosed) return;
    final requestId = ++_searchRequestId;
    _lastCompletion = null;
    _cancelEngineSearch();
    _searchSnapshot = null;
    _appliedSearch = null;
    final query = event.query;
    final negativeQuery = event.negativeQuery ?? state.negativeQuery;
    final executedQuery = _snapshotFor(event, state.configuration);
    // גם חיפוש שנעצר כאן מייצג את כוונת המשתמש העדכנית — שמירתו מונעת
    // הרצה חוזרת עם אפשרויות של שאילתה קודמת.
    _lastUserSearch = event.query.isEmpty ? null : event;
    if (event.query.isEmpty || state.currentFacets.isEmpty) {
      emit(
        state.copyWith(
          searchQuery: event.query,
          negativeQuery: negativeQuery,
          executedQuery: executedQuery,
          results: [],
          resultsStart: 0,
          jump: null,
          totalResults: 0,
          totalGroups: null,
          isLoading: false,
          isCounting: false,
          facetCounts: const {},
          facetCountsPending: false,
          isSlowSearch: false,
          searchStopped: false,
        ),
      );
      return;
    }

    final engineRequestId = _engineRequestId = LexicalSearchRequestIds.next();
    final submitted = _submitted[event];
    final trace = _paintTrace =
        submitted == null ||
            submitted.session != DeveloperDiagnostics.instance.collectionSession
        ? null
        : SearchPaintTrace(
            engineRequestId,
            submitted.elapsed,
            submitted.session,
          );
    final requestedFacets = List<String>.from(state.currentFacets);
    final configuration = state.configuration;
    // הצילום והחתימה נבנים באותו בלוק סינכרוני — בלי await ביניהם — כדי
    // שהספירה שתרוץ ברקע תתאים תמיד לחתימה שתישמר איתה.
    final recountInputs = _currentFacetRecountInputs();
    final recountSignature = _facetRecountSignature(
      query,
      event,
      recountInputs,
    );
    final shouldSkipFacetRecount =
        state.facetCounts.isNotEmpty &&
        recountSignature == _facetCountsSignature;

    // עץ ה-facets נבנה על טווח הסריקה המקורי: כשהחיפוש רץ על אותו טווח, ספירות
    // ה-stream המשולב משרתות גם את העץ — ריצה אחת של השאילתה במקום שלוש.
    final scopeEqualsSearch = setEquals(
      requestedFacets.toSet(),
      state.searchScopeFacets.toSet(),
    );

    emit(
      state.copyWith(
        searchQuery: query,
        negativeQuery: negativeQuery,
        executedQuery: executedQuery,
        results: [],
        resultsStart: 0,
        jump: null,
        totalResults: 0,
        totalGroups: null,
        isLoading: true,
        isCounting: true,
        facetCounts: shouldSkipFacetRecount ? state.facetCounts : const {},
        facetCountsPending: !scopeEqualsSearch && !shouldSkipFacetRecount,
        // איפוס שגיאה קודמת בתחילת חיפוש חדש, אחרת הודעת שגיאה ישנה הייתה
        // נשארת ב-state ומבלבלת את המשתמש במהלך החיפוש החדש.
        errorMessage: null,
        // איפוס דגל התוצאות-החלקיות; ייקבע מחדש מאירוע הספירות אם השאילתה
        // חורגת מתקציב האיסוף במנוע.
        resultsTruncated: false,
        isSlowSearch: false,
        searchStopped: false,
      ),
    );
    final slowSearchTimer = _slowSearchTimer = Timer(_slowSearchAfter, () {
      if (isClosed || emit.isDone || requestId != _searchRequestId) return;
      if (state.isLoading && state.results.isEmpty) {
        emit(state.copyWith(isSlowSearch: true));
      }
    });

    final tracked = _tracked = ActiveLexicalSearches.instance.start(
      _describeQuery(
        query,
        negativeQuery,
        requestedFacets.length,
        searchOptions: event.searchOptions,
        alternativeWords: event.alternativeWords,
        customSpacing: event.customSpacing,
      ),
    );
    // לטאב גלוי נותנים תחילה לצייר את התוצאות. גם ספירת תת-בחירה
    // שרצה במקביל ממתינה כאן לפני מיפוי הקטלוג על ה-UI isolate.
    final firstResultFrame = Completer<void>();
    // Standalone consumers do not render a results frame. Their independent
    // count stream can publish even when the hit stream is idle.
    if (_waitForFirstResultFrame == null) firstResultFrame.complete();

    // ספירת-ספרים נפרדת נדרשת רק כשהחיפוש רץ על תת-בחירה מהעץ (אחרת
    // ה-stream המשולב מספק את הספירות), וגם אז רק אם החתימה השתנתה.
    void refreshFacetCounts() => unawaited(
      _refreshFacetCountsForAllBooks(
        event,
        requestId,
        engineRequestId,
        recountSignature,
        recountInputs,
        firstResultFrame.future,
      ),
    );
    final recountFacets = !scopeEqualsSearch && !shouldSkipFacetRecount;
    // רג'קס חוצה-רווחים קורא שורות: ספירת הטווח המלא רצה אחרי הזרם, ולא
    // כסריקה שנייה במקביל לו.
    final recountAfterStream =
        recountFacets &&
        UserRegexQuery.plan(query)?.kind == UserRegexKind.crossSpace;

    try {
      if (recountFacets && !recountAfterStream) refreshFacetCounts();

      // stream משולב: האירוע הראשון נושא ספירה כוללת + ספירה לפי ספר
      // מאותו מעבר אינדקס, ואחריו chunks של תוצאות.
      final request = SearchEngineRequest(
        query: SearchQueryBuilder.engineQuery(query),
        facets: List.unmodifiable(requestedFacets),
        limit: state.numResults,
        distance: state.distance,
        negativeQuery: SearchQueryBuilder.sanitizeQuery(negativeQuery),
        negativeDistance: state.distance,
        scope: state.proximityScope,
        negativeScope: state.proximityScope,
        searchMode: state.configuration.searchMode,
        order: state.sortBy,
        customSpacing: Map.unmodifiable(event.customSpacing ?? const {}),
        alternativeWords: _snapshotAlternatives(event.alternativeWords),
        searchOptions: _snapshotOptions(event.searchOptions),
        negativeCustomSpacing: Map.unmodifiable(
          event.negativeCustomSpacing ?? const {},
        ),
        negativeAlternativeWords: _snapshotAlternatives(
          event.negativeAlternativeWords,
        ),
        negativeSearchOptions: _snapshotOptions(event.negativeSearchOptions),
        grouping: state.configuration.resultGrouping.engineGrouping,
        wordMatchMode: state.wordMatchMode,
        wordMatchCount: state.wordMatchCount,
        anyOrder: state.configuration.appliesAnyOrder(
          customSpacing: event.customSpacing ?? const {},
          query: state.searchQuery,
        ),
        cancelRequestId: engineRequestId,
      );
      final stream = _searchStream = StreamIterator(
        _repository.searchTextsStreamWithCounts(request, chunkSize: 50),
      );

      final allResults = <SearchResult>[];

      while (await stream.moveNext()) {
        if (requestId != _searchRequestId) {
          return; // החיפוש בוטל
        }

        final received = stream.current;
        final SearchStreamUpdate update;
        if (received is SearchSnapshotUpdate) {
          _searchSnapshot = received.snapshot;
          update = received.update;
        } else {
          update = received;
        }

        final bookCounts = update.bookCounts;
        if (update.totalCount != null) {
          trace?.countsReceived();
          tracked.onEvent(
            phase: update is SearchCountProgress
                ? LexicalSearchPhase.counting
                : allResults.isEmpty
                ? LexicalSearchPhase.waitingFirstPage
                : LexicalSearchPhase.streamingResults,
            total: update.totalCount,
          );
          final countsForTree =
              scopeEqualsSearch && update is! SearchCountProgress
              ? bookCounts
              : null;
          final reusableCatalog =
              countsForTree != null &&
                  shouldSkipFacetRecount &&
                  !state.facetCountsPending &&
                  identical(
                    DataRepository.instance.libraryCacheIdentity,
                    _facetCatalog,
                  ) &&
                  mapEquals(countsForTree, _facetBookCounts)
              ? _facetCatalog
              : null;
          if (countsForTree != null) {
            unawaited(
              _publishBookCounts(
                countsForTree,
                requestId,
                recountSignature,
                firstResultFrame.future,
                reusableCatalog: reusableCatalog,
              ),
            );
          }
          emit(
            state.copyWith(
              totalResults: update.totalCount,
              isCounting: update is SearchCountProgress,
              facetCountsPending:
                  countsForTree != null && reusableCatalog == null
                  ? true
                  : null,
              // מספר הקבוצות כשהאיחוד פעיל; null בחיפוש שטוח — ואז הרשימה
              // נמדדת ב-totalResults כרגיל.
              totalGroups: update.groupCount,
              isLoading: true,
              // דגל התוצאות-החלקיות מגיע באירוע הספירות בלבד.
              resultsTruncated:
                  update.truncated ||
                  (update.groupCount ?? update.totalCount!) >
                      SearchState.engineResultWindow,
            ),
          );
        }

        if (update.results.isNotEmpty) trace?.chunkReceived();
        if (update.results.isEmpty) {
          continue;
        }
        slowSearchTimer.cancel();
        allResults.addAll(update.results);
        tracked.onEvent(
          phase: tracked.phase == LexicalSearchPhase.waitingFirstPage
              ? LexicalSearchPhase.streamingResults
              : null,
          received: allResults.length,
        );
        emit(
          state.copyWith(
            // אורך התצוגה קבוע, והרשימה שמתחתיה מקבלת רק תוספות בסוף.
            results: UnmodifiableListView(allResults.take(allResults.length)),
            isLoading: true, // עדיין טוען
            isSlowSearch: false,
          ),
        );
        if (!firstResultFrame.isCompleted) {
          firstResultFrame.complete(_waitForFirstResultFrame?.call());
        }
      }

      // סיום - כל התוצאות התקבלו
      if (requestId != _searchRequestId) {
        return;
      }
      if (!firstResultFrame.isCompleted) firstResultFrame.complete();
      if (recountAfterStream) refreshFacetCounts();

      // מסמך שנספר אך נכשל בשליפה מה-store משאיר "טען עוד" שלעולם לא מספק, ולכן
      // הספירה מיושרת למה שהוחזר בפועל (במצב איחוד — מונה הקבוצות).
      final effectiveTotal = state.displayTotal;
      final reconciledTotal =
          (effectiveTotal <= state.numResults &&
              allResults.length < effectiveTotal)
          ? allResults.length
          : effectiveTotal;
      if (!state.isCounting) {
        _appliedSearch = (request: request, total: state.totalResults);
      }

      emit(
        state.copyWith(
          // הרשימה הסופית נפרדת מהרשימה של התצוגות שכבר פורסמו.
          results: List.of(allResults),
          totalResults: state.totalGroups == null
              ? reconciledTotal
              : state.totalResults,
          totalGroups: state.totalGroups == null ? null : reconciledTotal,
          isLoading: false,
          isCounting: false,
          isSlowSearch: false,
        ),
      );
      tracked.finish('completed');
      _announceCompletion(
        requestId,
        query,
        negativeQuery,
        configuration,
        request,
        allResults.length,
      );
    } catch (e, stackTrace) {
      if (requestId != _searchRequestId) return;
      _facetAggregationVersion++;
      tracked.finish(isSearchCancelledError(e) ? 'cancelled' : 'failed');
      if (isSearchCancelledError(e)) {
        emit(
          state.copyWith(
            isLoading: false,
            isCounting: false,
            facetCountsPending: false,
            isSlowSearch: false,
          ),
        );
        return;
      }
      final libraryMissing = e is LibraryMissingError;
      // שגיאת החיפוש מוצגת בהודעה וב-state כדי שלא תיראה כ"0 תוצאות".
      if (!libraryMissing) _reportSearchFailure(e, stackTrace);
      emit(
        state.copyWith(
          results: [],
          resultsStart: 0,
          jump: null,
          totalResults: 0,
          totalGroups: null,
          isLoading: false,
          isCounting: false,
          errorMessage: libraryMissing
              ? CommonMessages.libraryMissing
              : 'אירעה שגיאה בעת החיפוש',
          facetCountsPending: false,
          isSlowSearch: false,
        ),
      );
    } finally {
      slowSearchTimer.cancel();
      if (requestId == _searchRequestId) {
        _slowSearchTimer = null;
        _cancelSearchStream();
      }
      if (!firstResultFrame.isCompleted) firstResultFrame.complete();
    }
  }

  /// כשל אמיתי של החיפוש: הודעה צפה ורישום ביומן.
  void _reportSearchFailure(Object e, StackTrace stackTrace) {
    debugPrint('❌ Search failed: $e\n$stackTrace');
    // בלי רישום ליומן, כשל חיפוש (כמו אחרי יציאה משינה, issue #1012)
    // אינו משאיר עקבות לאבחון — errors.txt נשאר ריק.
    try {
      ErrorLogFile.appendInBackground(
        title: 'כשל חיפוש',
        error: e,
        stackTrace: stackTrace,
        details: {'query': state.searchQuery},
      );
    } catch (_) {}
    UiSnack.showError(LibraryMessages.searchError);
  }

  /// מודיע למאזינים שהחיפוש [requestId] הסתיים. נקרא רק מהמסלול המוצלח של
  /// [_onUpdateSearchQuery], אחרי בדיקת מזהה הבקשה: ביטול, החלפה, שגיאה,
  /// שאילתה ריקה ו"טען עוד" אינם מגיעים לכאן.
  void _announceCompletion(
    int requestId,
    String query,
    String negativeQuery,
    SearchConfiguration configuration,
    SearchEngineRequest request,
    int returned,
  ) {
    if (_completions.isClosed || requestId != _searchRequestId) return;
    final current = state;
    final completion = SearchCompletion(
      requestId: requestId,
      query: query,
      negativeQuery: negativeQuery,
      facets: request.facets,
      configuration: configuration,
      request: request,
      total: current.displayTotal,
      countsGroups: current.totalGroups != null,
      truncated: current.resultsTruncated,
      returned: returned,
    );
    _lastCompletion = completion;
    _completions.add(completion);
  }

  static Map<int, List<String>> _snapshotAlternatives(
    Map<int, List<String>>? values,
  ) => Map.unmodifiable({
    for (final entry in (values ?? const <int, List<String>>{}).entries)
      entry.key: List<String>.unmodifiable(entry.value),
  });

  static Map<String, Map<String, bool>> _snapshotOptions(
    Map<String, Map<String, bool>>? values,
  ) => Map.unmodifiable({
    for (final entry in (values ?? const <String, Map<String, bool>>{}).entries)
      entry.key: Map<String, bool>.unmodifiable(entry.value),
  });

  Map<String, Object?> _describeQuery(
    String query,
    String negativeQuery,
    int facets, {
    Map<String, Map<String, bool>>? searchOptions,
    Map<int, List<String>>? alternativeWords,
    Map<String, String>? customSpacing,
  }) => ActiveLexicalSearches.describeQuery(
    query: query,
    negativeQuery: negativeQuery,
    mode: state.configuration.searchMode.name,
    searchOptions: searchOptions ?? const {},
    alternativeWords: alternativeWords ?? const {},
    customSpacing: customSpacing ?? const {},
    facets: facets,
    isRegex: UserRegexQuery.isValid(query),
  );

  void _onStopSearch(StopSearch event, Emitter<SearchState> emit) {
    if (isClosed || !state.isSlowSearch) return;
    _searchRequestId++;
    _cancelEngineSearch();
    emit(
      state.copyWith(
        totalResults: 0,
        totalGroups: null,
        isLoading: false,
        isCounting: false,
        facetCountsPending: false,
        resultsTruncated: false,
        isSlowSearch: false,
        searchStopped: true,
      ),
    );
  }

  void _cancelSearchStream() {
    final stream = _searchStream;
    _searchStream = null;
    if (stream == null) return;
    unawaited(
      stream.cancel().catchError((Object error) {
        debugPrint('Search stream cancellation failed: $error');
      }),
    );
  }

  void _cancelEngineSearch() {
    _slowSearchTimer?.cancel();
    _slowSearchTimer = null;
    _paintTrace?.cancel();
    _paintTrace = null;
    _tracked?.finish('cancelled');
    _tracked = null;
    final id = _engineRequestId;
    _engineRequestId = null;
    if (id != null) {
      unawaited(
        _repository.cancelLexicalSearch(id).catchError((Object error) {
          debugPrint('Search cancel failed: $error');
        }),
      );
    }
    _cancelSearchStream();
  }

  @override
  Future<void> close() {
    _searchRequestId++;
    _lastCompletion = null;
    _cancelEngineSearch();
    unawaited(_completions.close());
    return super.close();
  }

  /// אותו אירוע חייב לשמש גם לחתימת הספירות וגם לשליחה — אחרת החתימות
  /// לא מתיישבות והמסלול המקומי נפסל תמיד.
  UpdateSearchQuery _rerunEvent() {
    final last = _lastUserSearch;
    return UpdateSearchQuery(
      state.searchQuery,
      customSpacing: last?.customSpacing,
      alternativeWords: last?.alternativeWords,
      searchOptions: last?.searchOptions,
      negativeCustomSpacing: last?.negativeCustomSpacing,
      negativeAlternativeWords: last?.negativeAlternativeWords,
      negativeSearchOptions: last?.negativeSearchOptions,
    );
  }

  void _reSearch() => add(_rerunEvent());

  /// צילום סינכרוני של קלטי הספירה מתוך ה-state הנוכחי.
  _FacetRecountInputs _currentFacetRecountInputs() {
    return (
      scopeFacets: List<String>.from(state.searchScopeFacets),
      fuzzy: state.fuzzy,
      distance: state.distance,
      searchMode: state.configuration.searchMode,
      negativeQuery: state.negativeQuery,
      proximityScope: state.proximityScope,
      wordMatchMode: state.wordMatchMode,
      wordMatchCount: state.wordMatchCount,
      anyOrder: state.anyOrder,
    );
  }

  /// חתימה של כל הקלטים שמשפיעים על תוצאת countByBook. חוסר-התאמה גורר
  /// לכל היותר ספירה מיותרת (הכיוון הבטוח), לכן הצפנת ה-JSON אינה ממוינת.
  String _facetRecountSignature(
    String query,
    UpdateSearchQuery event,
    _FacetRecountInputs inputs,
  ) {
    return [
      query,
      inputs.searchMode.name,
      inputs.fuzzy,
      inputs.distance,
      inputs.scopeFacets.join(','),
      event.negativeQuery ?? inputs.negativeQuery,
      inputs.proximityScope.name,
      inputs.wordMatchMode.name,
      inputs.wordMatchCount,
      inputs.anyOrder,
      jsonEncode(event.customSpacing ?? const <String, String>{}),
      jsonEncode(
        (event.alternativeWords ?? const <int, List<String>>{}).map(
          (k, v) => MapEntry(k.toString(), v),
        ),
      ),
      jsonEncode(event.searchOptions ?? const <String, Map<String, bool>>{}),
      jsonEncode(event.negativeCustomSpacing ?? const <String, String>{}),
      jsonEncode(
        (event.negativeAlternativeWords ?? const <int, List<String>>{}).map(
          (k, v) => MapEntry(k.toString(), v),
        ),
      ),
      jsonEncode(
        event.negativeSearchOptions ?? const <String, Map<String, bool>>{},
      ),
    ].join('|');
  }

  Future<void> _refreshFacetCountsForAllBooks(
    UpdateSearchQuery event,
    int requestId,
    int engineRequestId,
    String signature,
    _FacetRecountInputs inputs,
    Future<void> firstResultFrame,
  ) async {
    final query = event.query;
    final negativeQuery = event.negativeQuery ?? inputs.negativeQuery;
    if (query.isEmpty) return;
    if (requestId != _searchRequestId) return;

    // סופר ברמת ספר במנוע עצמו, בלי למשוך עשרות אלפי snippets לדארט.
    // הקלטים מגיעים מהצילום שנלקח עם החתימה — לא מ-state שאולי השתנה מאז.
    final Map<String, int> bookCounts;
    try {
      bookCounts = await TantivyDataProvider.instance.countByBook(
        SearchQueryBuilder.engineQuery(query),
        inputs.scopeFacets,
        fuzzy: inputs.fuzzy,
        distance: inputs.distance,
        negativeQuery: SearchQueryBuilder.sanitizeQuery(negativeQuery),
        negativeDistance: inputs.distance,
        scope: inputs.proximityScope,
        negativeScope: inputs.proximityScope,
        searchMode: inputs.searchMode,
        wordMatchMode: inputs.wordMatchMode,
        wordMatchCount: inputs.wordMatchCount,
        anyOrder:
            SearchConfiguration(
              searchMode: inputs.searchMode,
              proximityScope: inputs.proximityScope,
              wordMatchMode: inputs.wordMatchMode,
              anyOrder: inputs.anyOrder,
            ).appliesAnyOrder(
              customSpacing: event.customSpacing ?? const {},
              query: query,
            ),
        customSpacing: event.customSpacing,
        alternativeWords: event.alternativeWords,
        searchOptions: event.searchOptions,
        negativeCustomSpacing: event.negativeCustomSpacing,
        negativeAlternativeWords: event.negativeAlternativeWords,
        negativeSearchOptions: event.negativeSearchOptions,
        cancelRequestId: engineRequestId,
      );
    } catch (e, stackTrace) {
      // העדכון רץ ב-unawaited: בלי ה-catch שגיאת max expansions של המנוע בורחת
      // כחריגה אסינכרונית. החיפוש הראשי כבר מציג עליה toast, ולכן כאן רק לוג.
      debugPrint('❌ Facet count refresh failed: $e\n$stackTrace');
      if (!isClosed && requestId == _searchRequestId) {
        add(ReplaceFacetCounts(const {}, requestId: requestId));
      }
      return;
    }

    await _publishBookCounts(
      bookCounts,
      requestId,
      signature,
      firstResultFrame,
    );
  }

  Future<void> _publishBookCounts(
    Map<String, int> bookCounts,
    int requestId,
    String signature,
    Future<void> firstResultFrame, {
    Object? reusableCatalog,
  }) async {
    if (requestId != _searchRequestId) return;
    final version = ++_facetAggregationVersion;
    bool stale() =>
        isClosed ||
        requestId != _searchRequestId ||
        version != _facetAggregationVersion ||
        state.errorMessage != null;
    try {
      await firstResultFrame;
      if (stale()) return;
      final catalog = DataRepository.instance.library;
      // הקטלוג עשוי להתחלף בין קבלת הספירות לציור התוצאות הראשונות.
      if (identical(catalog, reusableCatalog)) return;
      final library = await catalog;
      if (stale()) return;
      final aggregated = FacetHelper.buildFacetCountsFromBookCounts(
        bookCounts,
        _booksByIndexedFilePathFor(library),
      );
      add(
        ReplaceFacetCounts(
          aggregated,
          requestId: requestId,
          signature: signature,
          bookCounts: bookCounts,
          catalog: catalog,
        ),
      );
    } catch (error, stack) {
      // כשל בטעינת הקטלוג צריך להשאיר את תוצאות החיפוש עצמן זמינות.
      debugPrint('Facet aggregation failed: $error\n$stack');
      if (!stale()) add(ReplaceFacetCounts(const {}, requestId: requestId));
    }
  }

  /// שדה "איתור ספר" בחלונית סינון התוצאות. הסינון עצמו מתבצע ב-
  /// [SearchNavigationTree] מול הספרים שיש להם תוצאות, ישירות מטקסט השדה —
  /// ולכן כאן רק מפרסמים את השאילתה כדי שהעץ ייבנה מחדש. סינכרוני בכוונה:
  /// חיפוש ספרייה כאן היה שורף שנייה של CPU בכל תו ומעכב את רענון העץ עד
  /// שהסתיים.
  void _onUpdateFilterQuery(
    UpdateFilterQuery event,
    Emitter<SearchState> emit,
  ) {
    emit(state.copyWith(filterQuery: event.query));
  }

  void _onClearFilter(
    ClearFilter event,
    Emitter<SearchState> emit,
  ) {
    emit(
      state.copyWith(
        filterQuery: null,
      ),
    );
  }

  void _onUpdateDistance(
    UpdateDistance event,
    Emitter<SearchState> emit,
  ) {
    if (!_updateDistanceConfiguration(event.distance, emit)) {
      return;
    }
    _reSearch();
  }

  void _onUpdateDistanceWithoutSearch(
    UpdateDistanceWithoutSearch event,
    Emitter<SearchState> emit,
  ) {
    _updateDistanceConfiguration(event.distance, emit);
  }

  void _onUpdateProximityScopeWithoutSearch(
    UpdateProximityScopeWithoutSearch event,
    Emitter<SearchState> emit,
  ) {
    _updateProximityScopeConfiguration(event.scope, emit);
  }

  bool _updateProximityScopeConfiguration(
    SearchScope scope,
    Emitter<SearchState> emit,
  ) {
    final newConfig = state.configuration.copyWith(proximityScope: scope);
    if (newConfig == state.configuration) {
      return false;
    }

    emit(state.copyWith(configuration: newConfig));
    return true;
  }

  void _onUpdateWordMatchMode(
    UpdateWordMatchMode event,
    Emitter<SearchState> emit,
  ) {
    if (!_updateWordMatchConfiguration(event.mode, event.count, emit)) {
      return;
    }
    _reSearch();
  }

  void _onUpdateWordMatchModeWithoutSearch(
    UpdateWordMatchModeWithoutSearch event,
    Emitter<SearchState> emit,
  ) {
    _updateWordMatchConfiguration(event.mode, event.count, emit);
  }

  bool _updateWordMatchConfiguration(
    WordMatchMode mode,
    int? count,
    Emitter<SearchState> emit,
  ) {
    final newConfig = state.configuration.copyWith(
      wordMatchMode: mode,
      wordMatchCount: count,
    );
    if (newConfig == state.configuration) {
      return false;
    }

    emit(state.copyWith(configuration: newConfig));
    return true;
  }

  void _onUpdateWordOrder(UpdateWordOrder event, Emitter<SearchState> emit) {
    if (!_updateWordOrderConfiguration(event.anyOrder, emit)) return;
    _reSearch();
  }

  void _onUpdateWordOrderWithoutSearch(
    UpdateWordOrderWithoutSearch event,
    Emitter<SearchState> emit,
  ) {
    _updateWordOrderConfiguration(event.anyOrder, emit);
  }

  bool _updateWordOrderConfiguration(bool anyOrder, Emitter<SearchState> emit) {
    if (anyOrder == state.anyOrder) return false;
    emit(
      state.copyWith(
        configuration: state.configuration.copyWith(anyOrder: anyOrder),
      ),
    );
    return true;
  }

  void _onToggleSearchMode(
    ToggleSearchMode event,
    Emitter<SearchState> emit,
  ) {
    // מעבר בין שלושת המצבים: מתקדם -> מדוייק -> מקורב -> מתקדם
    SearchMode newMode;
    switch (state.configuration.searchMode) {
      case SearchMode.advanced:
        newMode = SearchMode.exact;
        break;
      case SearchMode.exact:
        newMode = SearchMode.fuzzy;
        break;
      case SearchMode.fuzzy:
        newMode = SearchMode.advanced;
        break;
    }

    final newConfig = state.configuration.copyWith(
      searchMode: newMode,
      distance: _resolveDistanceForModeChange(
        state.configuration.searchMode,
        newMode,
        state.configuration.distance,
      ),
    );
    emit(state.copyWith(configuration: newConfig));
    _reSearch();
  }

  void _onSetSearchMode(
    SetSearchMode event,
    Emitter<SearchState> emit,
  ) {
    if (!_updateSearchModeConfiguration(event.searchMode, emit)) {
      return;
    }

    _reSearch();
  }

  void _onSetSearchModeWithoutSearch(
    SetSearchModeWithoutSearch event,
    Emitter<SearchState> emit,
  ) {
    _updateSearchModeConfiguration(event.searchMode, emit);
  }

  void _onUpdatePluginSearchSelectionsWithoutSearch(
    UpdatePluginSearchSelectionsWithoutSearch event,
    Emitter<SearchState> emit,
  ) {
    final selections = Map<String, bool>.unmodifiable(event.selections);
    final newConfig = state.configuration.copyWith(
      pluginSearchSelections: selections,
    );
    if (newConfig == state.configuration) return;
    emit(state.copyWith(configuration: newConfig));
  }

  bool _updateDistanceConfiguration(int distance, Emitter<SearchState> emit) {
    final effectiveDistance = state.configuration.searchMode == SearchMode.fuzzy
        ? distance.clamp(0, kMaxFuzzyDistance).toInt()
        : distance;
    final newConfig = state.configuration.copyWith(distance: effectiveDistance);
    if (newConfig == state.configuration) {
      return false;
    }

    emit(state.copyWith(configuration: newConfig));
    return true;
  }

  bool _updateSearchModeConfiguration(
    SearchMode searchMode,
    Emitter<SearchState> emit,
  ) {
    final newConfig = state.configuration.copyWith(
      searchMode: searchMode,
      distance: _resolveDistanceForModeChange(
        state.configuration.searchMode,
        searchMode,
        state.configuration.distance,
      ),
    );

    if (newConfig == state.configuration) {
      return false;
    }

    emit(state.copyWith(configuration: newConfig));
    return true;
  }

  Future<void> _onAddFacet(
    AddFacet event,
    Emitter<SearchState> emit,
  ) async {
    final newFacets = List<String>.from(state.currentFacets);
    if (!newFacets.contains(event.facet)) {
      debugPrint('➕ AddFacet: ${event.facet} (before=$newFacets)');
      // קטגוריה שמכילה את החדשה (השורש, או ההורה שלה) תשאיר ב-OR את כולה,
      // ולכן החדשה מחליפה אותה (#7625).
      newFacets
        ..removeWhere((facet) => facetContains(facet, event.facet))
        ..add(event.facet);
      final newConfig = state.configuration.copyWith(currentFacets: newFacets);
      final searchEvent = _rerunEvent();
      if (await _applyClientSideFacetNarrow(
        newFacets,
        newConfig,
        searchEvent,
        emit,
      )) {
        return;
      }
      emit(state.copyWith(configuration: newConfig));
      add(searchEvent);
    }
  }

  Future<void> _onRemoveFacet(
    RemoveFacet event,
    Emitter<SearchState> emit,
  ) async {
    final newFacets = List<String>.from(state.currentFacets);
    if (newFacets.contains(event.facet)) {
      debugPrint('➖ RemoveFacet: ${event.facet} (before=$newFacets)');
      newFacets.remove(event.facet);
      // ביטול הסינון האחרון חוזר לכל ההיקף; רשימה ריקה הייתה נקראת בחיפוש
      // כ"אין במה לחפש" ומציגה "אין תוצאות" בלי לפנות למנוע.
      if (newFacets.isEmpty) {
        newFacets.addAll(
          state.hasScopedFacetFilter ? state.searchScopeFacets : const ['/'],
        );
      }
      final newConfig = state.configuration.copyWith(currentFacets: newFacets);
      final searchEvent = _rerunEvent();
      if (await _applyClientSideFacetNarrow(
        newFacets,
        newConfig,
        searchEvent,
        emit,
      )) {
        return;
      }
      emit(state.copyWith(configuration: newConfig));
      add(searchEvent);
    }
  }

  Future<void> _onSetFacet(
    SetFacet event,
    Emitter<SearchState> emit,
  ) async {
    // בחיפוש בהיקף מוגבל הלחיצה נחתכת עם ההיקף — החלפה גורפת הייתה בורחת
    // ממנו ומחזירה תוצאות שהעץ (שסופר בתוך ההיקף) מעולם לא הראה.
    final effectiveFacets = state.hasScopedFacetFilter
        ? intersectFacetWithScope(event.facet, state.searchScopeFacets)
        : [event.facet];
    final newConfig = state.configuration.copyWith(
      currentFacets: effectiveFacets,
    );
    // SetFacet נושא רק את הפרמטרים החיוביים; השליליים נשמרים מהחיפוש האחרון
    // כדי שלחיצה על קטגוריה לא תאבד אותם.
    final last = _lastUserSearch;
    final searchEvent = UpdateSearchQuery(
      state.searchQuery,
      customSpacing: event.customSpacing,
      alternativeWords: event.alternativeWords,
      searchOptions: event.searchOptions,
      negativeCustomSpacing: last?.negativeCustomSpacing,
      negativeAlternativeWords: last?.negativeAlternativeWords,
      negativeSearchOptions: last?.negativeSearchOptions,
    );
    if (await _applyClientSideFacetNarrow(
      effectiveFacets,
      newConfig,
      searchEvent,
      emit,
    )) {
      return;
    }
    emit(state.copyWith(configuration: newConfig));
    add(searchEvent);
  }

  /// הלחיצה האחרונה על קטגוריה, והלחיצה שעמוד שלה בטעינה (#7625).
  int _jumpRequest = 0;
  ({int run, int id})? _jumpLoading;

  /// מזהה ההרצה של החיפוש הנוכחי. משתנה בכל הרצה חדשה, גם של אותו ביטוי,
  /// בסינון מקומי, באיפוס ובעצירה, ולא בעמוד המשך (#7625).
  int get searchRunId => _searchRequestId;

  /// אינדקס התוצאה הראשונה ב-[results] מ-[start] שספרה, או הספר של אחד
  /// המופעים המאוחדים בה, בתוך [facet]; -1 כשאין (#7625).
  Future<int> firstResultIndexIn(
    String facet,
    List<SearchResult> results, {
    int start = 0,
  }) async {
    final books = _booksByIndexedFilePathFor(
      await DataRepository.instance.library,
    );
    bool inFacet(String filePath) {
      final book = books[filePath];
      return book != null &&
          facetContains(
            facet,
            FacetHelper.buildBookFacet(
              FacetHelper.resolveCategoryPath(book),
              book,
            ),
          );
    }

    return results.indexWhere(
      (result) =>
          inFacet(result.filePath) ||
          result.merged.any((sibling) => inFacet(sibling.filePath)),
      start,
    );
  }

  /// האם [child] נמצא בתוך היקף ה-facet של [parent] (או שווה לו).
  static bool facetContains(String parent, String child) =>
      parent == '/' || child == parent || child.startsWith('$parent/');

  /// חיתוך [facet] עם [scopeFacets] שומר את הצד הצר בכל ענף.
  /// ענף זר שהעץ הציג נשמר כפי שהוא כדי לא לרוקן את הבחירה.
  static List<String> intersectFacetWithScope(
    String facet,
    List<String> scopeFacets,
  ) {
    final intersection = <String>{
      for (final scopeFacet in scopeFacets)
        if (facetContains(facet, scopeFacet))
          scopeFacet
        else if (facetContains(scopeFacet, facet))
          facet,
    };
    return intersection.isEmpty ? [facet] : intersection.toList();
  }

  /// האם המעבר ל-[newFacets] רק מצמצם את ההיקף הנוכחי [oldFacets] —
  /// כלומר כל facet חדש מוכל באחד הקיימים.
  @visibleForTesting
  static bool isFacetNarrowing(
    List<String> oldFacets,
    List<String> newFacets,
  ) =>
      newFacets.isNotEmpty &&
      newFacets.every(
        (newFacet) => oldFacets.any((old) => facetContains(old, newFacet)),
      );

  /// לחיצת קטגוריה מצמצמת כשכל התוצאות כבר בידינו — סינון מקומי מיידי
  /// במקום חיפוש מנוע מלא. מחזירה false כשהתנאים לא מתקיימים (תוצאות
  /// חלקיות, הרחבה, או שהאפשרויות השתנו מאז החיפוש האחרון) — ואז
  /// הקורא ממשיך במסלול המנוע הרגיל.
  Future<bool> _applyClientSideFacetNarrow(
    List<String> newFacets,
    SearchConfiguration newConfig,
    UpdateSearchQuery searchEvent,
    Emitter<SearchState> emit,
  ) async {
    // רק על סט שלם (פחות מהמכסה) ובלי איחוד: נציג קבוצה עשוי להיות מספר אחר
    // מחברותיה, ו-totalGroups אינו מתעדכן כאן — אז חוזרים למנוע.
    if (state.searchQuery.isEmpty ||
        state.isLoading ||
        state.searchStopped ||
        state.errorMessage != null ||
        state.currentFacets.isEmpty ||
        state.resultsStart > 0 ||
        state.results.length >= state.numResults ||
        state.configuration.resultGrouping != ResultGroupingMode.none) {
      return false;
    }

    // האפשרויות המתקדמות אינן נשמרות ב-state; חתימת הספירות מעידה שהחיפוש
    // האחרון רץ עם בדיוק אותם קלטים כמו הלחיצה הנוכחית.
    final signature = _facetRecountSignature(
      state.searchQuery,
      searchEvent,
      _currentFacetRecountInputs(),
    );
    if (signature != _facetCountsSignature) {
      return false;
    }

    final applied = _appliedSearch;
    if ((applied != null && applied.total != state.results.length) ||
        !isFacetNarrowing(
          applied?.request.facets ?? state.currentFacets,
          newFacets,
        )) {
      return false;
    }

    final stateBeforeAwait = state;
    final library = await DataRepository.instance.library;
    // ה-handlers רצים במקביל (bloc 9) — אם state השתנה בזמן ההמתנה,
    // התנאים שנבדקו כבר לא תקפים ונופלים למסלול המנוע.
    if (!identical(state, stateBeforeAwait)) {
      return false;
    }

    // זיהוי לפי `filePath` — המפתח היציב של האינדקס. הסדר הקטלוגי שבמזהה
    // המסמך זז כשספרים נוספו/נמחקו מאז האינדוקס, ומזהה ספר שגוי.
    final booksByIndexedFilePath = _booksByIndexedFilePathFor(library);
    final matchesFacetByFilePath = <String, bool>{};
    final filtered = <SearchResult>[];
    for (final result in state.results) {
      final filePath = result.filePath;
      var matchesFacet = matchesFacetByFilePath[filePath];
      if (matchesFacet == null) {
        final book = booksByIndexedFilePath[filePath];
        if (book == null) {
          return false;
        }
        final facetPath = FacetHelper.buildBookFacet(
          FacetHelper.resolveCategoryPath(book),
          book,
        );
        matchesFacet = newFacets.any(
          (facet) => facetContains(facet, facetPath),
        );
        matchesFacetByFilePath[filePath] = matchesFacet;
      }
      if (matchesFacet) {
        filtered.add(result);
      }
    }

    // העץ הבטיח תוצאות ל-facet הזה אך הסינון התרוקן — סימן לאי-התאמה בזיהוי
    // הספר. חיפוש מנוע מלא עדיף על הצגת "אין תוצאות" על תוצאה שנמצאה.
    final treePromisedResults = newFacets.any(
      (facet) => (state.facetCounts[facet] ?? 0) > 0,
    );
    if (filtered.isEmpty && treePromisedResults) {
      return false;
    }

    // מבטל המשכים תלויים של החיפוש הקודם (כמו אירוע הספירות שעוד ממתין) —
    // אחרת הם היו דורסים את totalResults המסונן בספירת ההיקף הרחב.
    _searchRequestId++;
    if (applied != null) {
      _appliedSearch = (
        request: applied.request.copyWith(facets: List.unmodifiable(newFacets)),
        total: filtered.length,
      );
    }

    emit(
      state.copyWith(
        configuration: newConfig,
        executedQuery: _snapshotFor(searchEvent, newConfig),
        results: filtered,
        totalResults: filtered.length,
        isLoading: false,
        facetCountsPending: false,
      ),
    );
    return true;
  }

  void _onSetFacetsWithoutSearch(
    SetFacetsWithoutSearch event,
    Emitter<SearchState> emit,
  ) {
    final newConfig = state.configuration.copyWith(
      currentFacets: event.facets,
      searchScopeFacets: event.keepScope
          ? null
          : FacetHelper.withoutPersonalNotesFacet(
              event.facets,
              state.searchScopeFacets,
            ),
    );
    emit(state.copyWith(configuration: newConfig));
  }

  void _onUpdateSortOrder(
    UpdateSortOrder event,
    Emitter<SearchState> emit,
  ) {
    final newConfig = state.configuration.copyWith(sortBy: event.order);
    SearchDefaults.saveSortOrderDefault(event.order);
    emit(state.copyWith(configuration: newConfig));
    _reSearch();
  }

  void _onUpdateResultGrouping(
    UpdateResultGrouping event,
    Emitter<SearchState> emit,
  ) {
    // השמירה קודמת ל-early return: בטאב משוחזר ה-state עשוי כבר להיות במצב
    // שנבחר, ובחירת המשתמש עדיין צריכה להיות זו שתיזכר לחיפוש הבא.
    SearchDefaults.saveResultGroupingDefault(event.grouping);
    if (event.grouping == state.configuration.resultGrouping) return;
    final newConfig = state.configuration.copyWith(
      resultGrouping: event.grouping,
    );
    emit(state.copyWith(configuration: newConfig, totalGroups: null));
    _reSearch();
  }

  void _onUpdateNumResults(
    UpdateNumResults event,
    Emitter<SearchState> emit,
  ) {
    final newConfig = state.configuration.copyWith(
      numResults: event.numResults,
    );
    emit(state.copyWith(configuration: newConfig));
    _reSearch();
  }

  void _onResetSearch(
    ResetSearch event,
    Emitter<SearchState> emit,
  ) {
    _searchRequestId++;
    _lastCompletion = null;
    _cancelEngineSearch();
    _facetCountsSignature = null;
    _searchSnapshot = null;
    _appliedSearch = null;
    _lastUserSearch = null;
    emit(const SearchState());
  }

  void _onUpdateFacetCounts(
    UpdateFacetCounts event,
    Emitter<SearchState> emit,
  ) {
    debugPrint(
      '📝 Updating facet counts: ${event.facetCounts.entries.where((e) => e.value > 0).map((e) => '${e.key}: ${e.value}').join(', ')}',
    );
    final newFacetCounts = event.facetCounts.isEmpty
        ? <String, int>{} // אם מעבירים מפה ריקה, מנקים הכל
        : {...state.facetCounts, ...event.facetCounts};
    emit(
      state.copyWith(
        facetCounts: newFacetCounts,
      ),
    );
    debugPrint('📊 Total facets in state: ${newFacetCounts.length}');
    if (newFacetCounts.isNotEmpty) {
      debugPrint(
        '📋 All cached facets: ${newFacetCounts.keys.take(10).join(', ')}...',
      );
    } else {
      debugPrint('🧹 Facet counts cleared');
    }
  }

  void _onReplaceFacetCounts(
    ReplaceFacetCounts event,
    Emitter<SearchState> emit,
  ) {
    // התעלמות מספירות של חיפוש שכבר הוחלף בזמן שה-event המתין בתור.
    if (event.requestId != _searchRequestId) return;
    // החתימה נשמרת רק כשהספירות באמת נכנסות ל-state, כדי שהדילוג על ספירה
    // חוזרת לעולם לא יסתמך על ספירות שנזרקו בגלל requestId ישן.
    _facetCountsSignature = event.signature;
    _facetBookCounts = event.bookCounts;
    _facetCatalog = event.catalog;
    emit(
      state.copyWith(facetCounts: event.facetCounts, facetCountsPending: false),
    );
  }

  /// עמוד של החיפוש הנוכחי מ-[offset]: אותה בקשה כמו החיפוש עצמו, כדי
  /// שהמנוע יקרא אותו מהחיפוש שהוא מחזיק.
  SearchEngineRequest _pageRequest(
    SearchPageEvent event, {
    required int offset,
    required int limit,
  }) =>
      _appliedSearch?.request.copyWith(
        offset: offset,
        limit: limit,
        expectedSnapshot: _searchSnapshot,
      ) ??
      SearchEngineRequest(
        query: SearchQueryBuilder.engineQuery(state.searchQuery),
        facets: state.currentFacets,
        limit: limit,
        offset: offset,
        distance: state.distance,
        negativeQuery: SearchQueryBuilder.sanitizeQuery(state.negativeQuery),
        negativeDistance: state.distance,
        scope: state.proximityScope,
        negativeScope: state.proximityScope,
        searchMode: state.configuration.searchMode,
        order: state.sortBy,
        customSpacing: event.customSpacing ?? const {},
        alternativeWords: event.alternativeWords ?? const {},
        searchOptions: event.searchOptions ?? const {},
        negativeCustomSpacing: event.negativeCustomSpacing ?? const {},
        negativeAlternativeWords: event.negativeAlternativeWords ?? const {},
        negativeSearchOptions: event.negativeSearchOptions ?? const {},
        grouping: state.configuration.resultGrouping.engineGrouping,
        wordMatchMode: state.wordMatchMode,
        wordMatchCount: state.wordMatchCount,
        anyOrder: state.configuration.appliesAnyOrder(
          customSpacing: event.customSpacing ?? const {},
          query: state.searchQuery,
        ),
        cancelRequestId: _engineRequestId,
        expectedSnapshot: _searchSnapshot,
      );

  Future<void> _onLoadMoreResults(
    LoadMoreResults event,
    Emitter<SearchState> emit,
  ) async {
    if (state.searchQuery.isEmpty || state.isLoading) {
      return;
    }

    // במצב איחוד הרשימה והדפדוף נספרים בקבוצות (displayTotal מחזיר את
    // מונה הקבוצות כשהוא קיים).
    final canLoadMore = state.hasMoreEngineResults;

    if (!canLoadMore) {
      return;
    }

    final requestId = _searchRequestId;
    emit(state.copyWith(isLoading: true));
    final tracked = _tracked = ActiveLexicalSearches.instance.start(
      _describeQuery(
        state.searchQuery,
        state.negativeQuery,
        state.currentFacets.length,
        searchOptions: event.searchOptions,
        alternativeWords: event.alternativeWords,
        customSpacing: event.customSpacing,
      ),
      phase: LexicalSearchPhase.loadingMore,
      received: state.results.length,
    );

    try {
      // מבקשים רק את העמוד הבא מאותו דור אינדקס.
      final loaded = state.resultsStart + state.results.length;
      final nextResults = await _repository.searchTexts(
        _pageRequest(
          event,
          offset: loaded,
          limit: state.numResults.clamp(
            1,
            SearchState.engineResultWindow - loaded,
          ),
        ),
      );
      // חיפוש חדש החליף את התוצאות ומנהל את isLoading בעצמו.
      if (requestId != _searchRequestId) return;

      final combined = SearchResultPages.append(state.results, nextResults);
      final exhausted = nextResults.isEmpty;
      emit(
        state.copyWith(
          results: combined,
          // עמוד ריק: ההיטים הנותרים נספרו אך אינם ניתנים לשליפה, ובלי היישור
          // "טען תוצאות נוספות" מסתובב לנצח. במצב איחוד היישור חל על הקבוצות.
          totalResults: exhausted && state.totalGroups == null
              ? state.resultsStart + combined.length
              : null,
          totalGroups: exhausted && state.totalGroups != null
              ? state.resultsStart + combined.length
              : state.totalGroups,
          isLoading: false,
          isCounting: false,
        ),
      );
    } catch (e, stackTrace) {
      if (requestId != _searchRequestId) return;
      if (e is SearchSnapshotChanged) {
        _facetCountsSignature = null;
        emit(state.copyWith(facetCounts: const {}));
        // הרצה אחת בעקבות הדפדוף בלבד. הזרם הראשוני אינו מפעיל רענון
        // נוסף, גם אם האינדוקס ממשיך. ההרצה הישירה מחליפה מיד requestId,
        // כדי שספירות ישנות לא יחזרו למטמון בזמן המתנה לאירוע חדש.
        await _onUpdateSearchQuery(_rerunEvent(), emit);
        return;
      }
      if (isSearchCancelledError(e)) {
        emit(state.copyWith(isLoading: false, isCounting: false));
        return;
      }
      debugPrint('❌ Load more results failed: $e\n$stackTrace');
      UiSnack.showError(LibraryMessages.loadMoreResultsError);
      emit(state.copyWith(isLoading: false, isCounting: false));
    } finally {
      tracked.finish('loadMoreEnded');
    }
  }

  /// לחיצה על קטגוריה בעץ (#7625). קודם בתוצאות שכבר מוצגות, כולל מופע
  /// מאוחד בקבוצה. אחרת המנוע מוצא את השורה מספירת הספרים של החיפוש שהוא
  /// מחזיק, ומוצג חלון שמתחיל בה, בלי העמודים שלפניה. אחרי כל המתנה נבדק
  /// שזו עדיין ההרצה והרשימה של הלחיצה. כשאין שורה מדויקת (רלוונטיות, איחוד)
  /// הלחיצה מסננת, כמו לפני השינוי.
  Future<void> _onJumpToFacet(
    JumpToFacet event,
    Emitter<SearchState> emit,
  ) async {
    bool canJump() => !state.isLoading || _jumpLoading?.run == event.run;
    if (event.run != _searchRequestId || state.searchQuery.isEmpty) return;
    // לחיצה חדשה מחליפה לחיצה שעוד מחכה למנוע או לסוף הטעינה.
    final jumpId = ++_jumpRequest;
    // בזמן טעינה (ההרצה עוד זורמת, עמוד המשך) הלחיצה נשמרת ומתבצעת כשהטעינה
    // נגמרת, ולא הולכת לאיבוד (#8445). חיפוש חדש או לחיצה חדשה מחליפים אותה.
    while (!canJump()) {
      await stream.firstWhere(
        (s) => !s.isLoading,
        orElse: () => state,
      );
      if (isClosed ||
          emit.isDone ||
          jumpId != _jumpRequest ||
          event.run != _searchRequestId) {
        return;
      }
    }
    final results = state.results;
    final start = state.resultsStart;
    bool current() =>
        !isClosed &&
        !emit.isDone &&
        jumpId == _jumpRequest &&
        event.run == _searchRequestId &&
        identical(state.results, results);

    void jumpWithinWindow(int row) {
      _jumpLoading = null;
      emit(state.copyWith(jump: SearchJump(row, event.run), isLoading: false));
    }

    // בחלון מאמצע הרשימה התוצאה הראשונה של הקטגוריה יכולה להיות לפניו.
    final loaded = start > 0
        ? -1
        : await firstResultIndexIn(event.facet, results);
    if (!current() || !canJump()) return;
    if (loaded >= 0) {
      jumpWithinWindow(start + loaded);
      return;
    }
    if (start == 0 && !state.hasMoreEngineResults) return;

    int? row;
    try {
      row = await _repository.firstRowOf(
        _pageRequest(event, offset: 0, limit: state.numResults),
        event.facet,
      );
    } catch (e) {
      if (!isSearchCancelledError(e) && e is! SearchSnapshotChanged) {
        debugPrint('⚠️ Jump to facet failed: $e');
      }
      return;
    }
    if (!current() || !canJump()) return;
    if (row != null && row >= start && row < start + results.length) {
      jumpWithinWindow(row);
      return;
    }
    if (row == null || row >= state.pageableTotal) {
      final dimensions = FacetHelper.dimensionFacetsOf(state.currentFacets);
      if (dimensions.isNotEmpty) {
        final categories = intersectFacetWithScope(
          event.facet,
          FacetHelper.categoryFacetsOf(state.searchScopeFacets),
        );
        add(
          SetFacetsWithoutSearch(
            [
              ...(categories.isEmpty ? const ['/'] : categories),
              ...dimensions,
            ],
            keepScope: true,
          ),
        );
        add(const RerunSearch());
        return;
      }
      final parameters = SearchQueryBuilder.normalizeParametersForMode(
        state.configuration.searchMode,
        customSpacing: event.customSpacing,
        alternativeWords: event.alternativeWords,
        searchOptions: event.searchOptions,
      );
      add(
        SetFacet(
          event.facet,
          customSpacing: parameters.customSpacing,
          alternativeWords: parameters.alternativeWords,
          searchOptions: parameters.searchOptions,
        ),
      );
      return;
    }

    final loading = (run: event.run, id: jumpId);
    _jumpLoading = loading;
    emit(state.copyWith(isLoading: true));
    try {
      final page = await _repository.searchTexts(
        _pageRequest(
          event,
          offset: row,
          limit: state.numResults.clamp(
            1,
            SearchState.engineResultWindow - row,
          ),
        ),
      );
      // חיפוש חדש החליף את התוצאות ומנהל את isLoading בעצמו.
      if (event.run != _searchRequestId || emit.isDone) return;
      if (jumpId != _jumpRequest) {
        // הלחיצה החדשה לא טוענת עמוד משלה (גלילה בחלון, או סינון).
        if (_jumpLoading == loading) emit(state.copyWith(isLoading: false));
        return;
      }
      if (page.isEmpty) {
        emit(state.copyWith(isLoading: false));
        return;
      }
      emit(
        state.copyWith(
          results: page,
          resultsStart: row,
          jump: SearchJump(row, event.run),
          isLoading: false,
        ),
      );
    } catch (e) {
      if (event.run != _searchRequestId || emit.isDone) return;
      if (!isSearchCancelledError(e)) debugPrint('⚠️ Jump to facet: $e');
      if (_jumpLoading == loading) emit(state.copyWith(isLoading: false));
    } finally {
      if (_jumpLoading == loading) _jumpLoading = null;
    }
  }

  /// העמוד שלפני החלון המוצג (#7625), באותה הרצה.
  Future<void> _onLoadEarlierResults(
    LoadEarlierResults event,
    Emitter<SearchState> emit,
  ) async {
    final start = state.resultsStart;
    if (start == 0 || state.isLoading || state.searchQuery.isEmpty) return;
    final requestId = _searchRequestId;
    final from = max(0, start - state.numResults);
    emit(state.copyWith(isLoading: true));
    try {
      final page = await _repository.searchTexts(
        _pageRequest(event, offset: from, limit: start - from),
      );
      if (requestId != _searchRequestId || emit.isDone) return;
      if (page.length != start - from) {
        emit(state.copyWith(isLoading: false));
        return;
      }
      emit(
        state.copyWith(
          results: SearchResultPages.append(page, state.results),
          resultsStart: from,
          isLoading: false,
        ),
      );
    } catch (e) {
      if (requestId != _searchRequestId || emit.isDone) return;
      if (!isSearchCancelledError(e)) debugPrint('⚠️ Load earlier: $e');
      emit(state.copyWith(isLoading: false));
    }
  }

  /// הספר האמיתי של תוצאת חיפוש לפי שדה ה-filePath של המסמך — מפתח יציב
  /// שאינו תלוי בסדר הקטלוג בזמן האינדוקס ('uid:5'/'id:5' או נתיב PDF).
  ///
  /// פתיחה לפי כותרת בלבד מאבדת את זהות הספר (isUserBook/categoryId),
  /// וספר אישי שכותרתו זהה לספר רשמי היה נפתח כרשמי. [indexedTitle] היא
  /// הכותרת מאותו מסמך, לאימות מול הקטלוג. [IndexedBookResolution.isStale]
  /// מונע נפילה לפי כותרת כשמסמך האינדקס כבר אינו שייך לספר שבקטלוג —
  /// כולל מפתח יציב שנעלם (סריקה מחדש של ספרים אישיים מקצה מזהים חדשים).
  /// רק מפתח legacy בפורמט נתיב ממשיך ליפול לפתיחה לפי כותרת.
  ///
  /// אימות זהות בלבד — בלי השוואת טביעת אצבע: החתימה הקנונית כוללת את
  /// הסדר הקטלוגי, שמשתנה בכל הוספת/הסרת ספר וחסם פתיחת תוצאות תקינות.
  Future<IndexedBookResolution> resolveBookForIndexedPath(
    String indexedFilePath, {
    required String indexedTitle,
  }) async {
    final isStableKey =
        indexedFilePath.startsWith('id:') ||
        indexedFilePath.startsWith('uid:') ||
        indexedFilePath.startsWith('ext:');
    final library = await DataRepository.instance.library;
    final book = _booksByIndexedFilePathFor(library)[indexedFilePath];
    if (book == null) return (book: null, isStale: isStableKey);
    if (book.title != indexedTitle) return (book: null, isStale: true);
    return (book: book, isStale: false);
  }

  /// מפת המפתח היציב של האינדקס → ספר, במטמון לכל עוד הספרייה לא הוחלפה.
  Map<String, Book> booksByIndexedFilePath(Library library) =>
      _booksByIndexedFilePathFor(library);

  Map<String, Book> _booksByIndexedFilePathFor(Library library) {
    final cached = _booksByIndexedFilePathCache;
    if (cached != null && identical(library, _resolveCacheLibrary)) {
      return cached;
    }
    final books = _buildBooksByIndexedFilePath(library);
    _resolveCacheLibrary = library;
    _booksByIndexedFilePathCache = books;
    return books;
  }

  Library? _resolveCacheLibrary;
  Map<String, Book>? _booksByIndexedFilePathCache;

  @visibleForTesting
  static Map<String, Book> bookForIndexedFilePathMap(Library library) =>
      _buildBooksByIndexedFilePath(library);

  static Map<String, Book> _buildBooksByIndexedFilePath(Library library) {
    final booksByIndexedFilePath = <String, Book>{};

    for (final book in library.getIndexableBooks()) {
      booksByIndexedFilePath.putIfAbsent(
        BookIdentity.indexedFilePath(book),
        () => book,
      );
    }

    return booksByIndexedFilePath;
  }
}
