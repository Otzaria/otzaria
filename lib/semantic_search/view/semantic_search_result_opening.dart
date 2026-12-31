part of 'semantic_search_results_screen.dart';

/// פתיחת תוצאה בקורא, והתצוגה המקדימה: פתיחה, סגירה ועיגון הכרטיס שנבחר.
extension _ResultOpeningAndPreview on _SemanticSearchResultsScreenState {
  static bool _containsCard(
    SemanticResultsState state,
    int index,
    SemanticResultItem item,
  ) => index < state.items.length && identical(state.items[index], item);

  void _anchorResult(
    int index,
    SemanticResultItem item,
    SearchPreviewTarget? expectedTarget,
  ) {
    final bloc = _bloc;
    final searchId = bloc.state.searchId;
    _anchor.keep(
      (
        list: _listController,
        index: index,
        findRenderObject: () => _cardRenderObject(index),
        isCurrent: () =>
            identical(bloc, _bloc) &&
            bloc.state.searchId == searchId &&
            _containsCard(bloc.state, index, item),
      ),
      isCurrent: () =>
          identical(widget.tab.previewTarget.value, expectedTarget),
    );
  }

  void _closePreview() {
    final selection = _previewSelection;
    final hadPreview = widget.tab.previewTarget.value != null;
    _clearPreview();
    if (selection != null && hadPreview) {
      _anchorResult(selection.index, selection.item, null);
    }
  }

  void _clearPreview() {
    _previewRequestId++;
    _previewSelection = null;
    _anchor.clear();
    widget.tab.previewTarget.value = null;
  }

  /// החיפוש בספר רץ באותו מצב שבו הצד המילולי מצא את התוצאה — מילים בכל
  /// סדר ובצורותיהן; חיפוש מדויק היה מחפש רצף ליטרלי ולא מוצא.
  InBookSearchParameters get _inBookParameters =>
      InBookSearchRouting.resolveForReadingTab(
        searchMode: switch (kSmartSearchLexicalMode) {
          SemanticLexicalMode.exact => SearchMode.exact,
          SemanticLexicalMode.fuzzy => SearchMode.fuzzy,
        },
        distance: kSmartSearchFuzzyMaxDistance,
        searchOptions: const {},
        matchPolicy: SearchMatchPolicy.smart,
      );

  /// גם תוצאה לפי עניין בלבד נפתחת עם השאילתה, כדי שהחיפוש בספר ידגיש את
  /// המילים היכן שהן מופיעות; הקטע שלה אינו התאמה, ולכן אינו מסומן כשורת תוצאה.
  bool _marksResultLine(SemanticResultItem? item) =>
      item == null ||
      (item.textStatus == TextStatus.ok && !item.isSemanticOnly);

  Future<void> _openItem(
    int index,
    SearchFeedbackOpenVia via, {
    bool inBackground = false,
    MergedSibling? sibling,
  }) async {
    final bloc = _bloc;
    final state = bloc.state;
    if (index < 0 || index >= state.items.length) return;
    final parent = state.items[index];
    final item = sibling == null ? parent : parent.forSibling(sibling);
    final resultsTab = widget.tab;
    final tracker = SemanticDwellBinding.of(
      context.read<TabsBloc>(),
      context.read<NavigationBloc>(),
    ).tracker;
    final didOpen = Completer<bool>();
    final feedback = bloc.recordOpenWithContext(
      index,
      via,
      sibling: sibling,
      expectedItem: parent,
      opened: didOpen.future,
    );
    OpenedTab? opened;
    try {
      opened = await _openLocation(
        title: item.title,
        reference: item.reference,
        segment: item.segment,
        isPdf: item.isPdf,
        filePath: item.filePath,
        marksResultLine: _marksResultLine(item),
        inBackground: inBackground,
      );
    } finally {
      didOpen.complete(opened != null);
    }
    if (opened == null) return;
    tracker.begin(
      // פתיחה רגילה עשויה למקד כרטיסייה קיימת — נקשרת לפעילה הבאה.
      tab: inBackground ? opened : null,
      resultsTab: resultsTab,
      onEnd: (dwell, reason) async {
        final recorded = await feedback;
        if (recorded != null) {
          await bloc.recordDwell(
            recorded.context,
            recorded.openId,
            dwell,
            reason,
          );
        }
      },
    );
  }

  Future<OpenedTab?> _openLocation({
    required String title,
    required String reference,
    required int segment,
    required bool isPdf,
    required String filePath,
    required bool marksResultLine,
    bool inBackground = false,
  }) async {
    final resolution = await widget.tab.searchBloc.resolveBookForIndexedPath(
      filePath,
      indexedTitle: title,
    );
    if (!mounted) return null;
    if (resolution.isStale) {
      UiSnack.showError(LibraryMessages.searchResultIndexOutOfDate);
      return null;
    }
    return openSearchResultInReader(
      context,
      resolvedBook: resolution.book,
      title: title,
      reference: reference,
      segment: segment,
      isPdf: isPdf,
      filePath: filePath,
      searchText: widget.tab.options.query,
      searchOptions: const {},
      alternativeWords: const {},
      spacingValues: const {},
      inBook: _inBookParameters,
      inBackground: inBackground,
      markResultLine: marksResultLine,
    );
  }

  Future<void> _togglePreview({
    required int index,
    required SemanticResultItem item,
    required String title,
    required String reference,
    required int segment,
    required bool isPdf,
    required String filePath,
    MergedSibling? recordSibling,
  }) async {
    final requestId = ++_previewRequestId;
    final bloc = _bloc;
    if (!_containsCard(bloc.state, index, item)) return;
    final searchId = bloc.state.searchId;
    final searchContext = bloc.searchContext;
    final current = widget.tab.previewTarget.value;
    if (current != null &&
        current.matchesResult(
          filePath: filePath,
          segment: segment,
          isPdf: isPdf,
        )) {
      _closePreview();
      return;
    }
    final resolution = await widget.tab.searchBloc.resolveBookForIndexedPath(
      filePath,
      indexedTitle: title,
    );
    if (!mounted ||
        requestId != _previewRequestId ||
        !identical(bloc, _bloc) ||
        searchId != bloc.state.searchId ||
        !_containsCard(bloc.state, index, item) ||
        !context.read<SettingsBloc>().state.searchShowPreview) {
      return;
    }
    if (resolution.isStale) {
      UiSnack.showError(LibraryMessages.searchResultIndexOutOfDate);
      return;
    }
    final target = SearchPreviewTarget(
      book: searchResultBook(resolution.book, title, filePath, isPdf: isPdf),
      title: title,
      reference: reference,
      segment: segment,
      isPdf: isPdf,
      filePath: filePath,
    );
    _anchor.clear();
    if (widget.tab.previewTarget.value == null) {
      _anchorResult(index, item, target);
    }
    _previewSelection = (index: index, item: item);
    widget.tab.previewTarget.value = target;
    unawaited(
      bloc.recordOpen(
        index,
        SearchFeedbackOpenVia.preview,
        sibling: recordSibling,
        expectedContext: searchContext,
        expectedItem: item,
      ),
    );
  }

  void _togglePreviewOf(int index, SemanticResultItem item) {
    unawaited(
      _togglePreview(
        index: index,
        item: item,
        title: item.title,
        reference: item.reference,
        segment: item.segment,
        isPdf: item.isPdf,
        filePath: item.filePath,
      ),
    );
  }
}
