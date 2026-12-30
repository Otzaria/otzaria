part of 'search_bloc.dart';

extension _SearchBlocFacets on SearchBloc {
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
        ..removeWhere((facet) => SearchBloc.facetContains(facet, event.facet))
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
        ? SearchBloc.intersectFacetWithScope(
            event.facet,
            state.searchScopeFacets,
          )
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
        !SearchBloc.isFacetNarrowing(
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
          (facet) => SearchBloc.facetContains(facet, facetPath),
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
}
