part of 'search_bloc.dart';

extension _SearchBlocConfiguration on SearchBloc {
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
      distance: SearchBloc._resolveDistanceForModeChange(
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
      distance: SearchBloc._resolveDistanceForModeChange(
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
}
