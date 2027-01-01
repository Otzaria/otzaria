part of 'pdf_search_screen.dart';

/// מעבר להתאמה בעמוד: תוצאת מנוע או עמוד שנסרק, והדגשת המילים שהמנוע מצא בעמודים.
extension _PdfSearchPageMatches on PdfBookSearchViewState {
  /// תוצאת מנוע: ההתאמה בעמוד שהטקסט שלה הוא הרצף של התוצאה.
  Future<bool?> _goToEngineResultMatch(SearchResult result, int pageNumber) {
    _schedulePdfHighlight(_lastAdvancedHighlightPattern);
    return _goToMatchOnPage(
      pageNumber,
      (pageMatches) => _engineResultMatchIndex(result, pageNumber, pageMatches),
      beforeNavigate: () => widget.onNavigationStarted?.call(pageNumber),
      revealPageIfPending: () => _revealResultPage(pageNumber),
    );
  }

  Future<bool> _revealResultPage(int pageNumber) async {
    final controller = widget.textSearcher.controller;
    if (controller == null ||
        !controller.isReady ||
        controller.layout.pageLayouts.isEmpty) {
      return false;
    }
    final layout = controller.layout;
    final page =
        layout.pageLayouts[pageNumber.clamp(1, layout.pageLayouts.length) - 1];
    final halfViewHeight =
        controller.viewSize.height / 2 / controller.value.zoom;
    widget.onNavigationStarted?.call(pageNumber);
    await controller.goTo(
      controller.calcMatrixFor(page.topCenter.translate(0, halfViewHeight)),
    );
    return true;
  }

  /// לפי הרצף של התוצאה, ובתוצאות עם אותו רצף — לפי הסדר ביניהן. בלי רצף
  /// תואם: לפי מקום התוצאה בין תוצאות העמוד.
  int _engineResultMatchIndex(
    SearchResult result,
    int pageNumber,
    List<PdfTextSearchResult> pageMatches,
  ) {
    final pattern = _lastAdvancedHighlightPattern;
    var cached = _engineOrdinals[_searchResults];
    if (cached == null ||
        !identical(cached.pattern, pattern) ||
        cached.length != _searchResults.length) {
      cached = (
        pattern: pattern,
        length: _searchResults.length,
        index: PdfEngineResultOrdinals<SearchResult>(
          _searchResults,
          pageOf: _getPdfPageNumber,
          spanOf: (result) => pattern is ProximityHighlightPattern
              ? _resultSpanKey(pattern, result)
              : null,
        ),
      );
      _engineOrdinals[_searchResults] = cached;
    }
    final position = cached.index.positionOf(result, pageNumber);
    final key = position.span;
    if (key != null) {
      var seen = 0;
      for (var i = 0; i < pageMatches.length; i++) {
        final match = pageMatches[i];
        final span = _pdfMatchSpans[match] ??= _normalizedSpan(match.text);
        if (span == key && seen++ == position.spanOffset) return i;
      }
    }
    return position.offset;
  }

  static String? _resultSpanKey(
    ProximityHighlightPattern pattern,
    SearchResult result,
  ) {
    final plain = SnippetBuilder.htmlToPlainText(result.text);
    final spans = pattern.spans(plain);
    return spans.isEmpty
        ? null
        : _normalizedSpan(plain.substring(spans.first[0], spans.first[1]));
  }

  static final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// אותיות וספרות בלבד: הפיסוק והרווחים בקטע ובשכבת הטקסט אינם זהים.
  static String _normalizedSpan(String text) =>
      utils.removeVolwels(text).replaceAll(_nonWord, ' ').trim();

  /// ממרכז את ההתאמה ש-[pick] בוחר בעמוד אחרי שנסרק. false — אין בו התאמה;
  /// null — מעבר או חיפוש חדש החליפו את המעבר הזה.
  Future<bool?> _goToMatchOnPage(
    int pageNumber,
    int Function(List<PdfTextSearchResult> pageMatches) pick, {
    bool onlyIfShown = false,
    VoidCallback? beforeNavigate,
    Future<bool> Function()? revealPageIfPending,
  }) async {
    _cancelPageScanWait();
    final waiter = _pageScanWaiter = Completer<void>();
    final searcher = widget.textSearcher;
    final pageHighlighter =
        searcher is CenteredTextSearchSession && searcher.isPageHighlighting
        ? searcher
        : null;
    final generation = _searchGeneration;
    bool isCurrent() =>
        mounted &&
        generation == _searchGeneration &&
        identical(searcher, widget.textSearcher) &&
        identical(waiter, _pageScanWaiter);
    var revealed = false;
    List<PdfTextSearchResult>? highlightedMatches;
    try {
      if (pageHighlighter != null) {
        highlightedMatches = pageHighlighter.pageHighlights(pageNumber);
        if (highlightedMatches == null) {
          final pending = pageHighlighter.ensurePageHighlights(
            pageNumber,
            forNavigation: true,
          );
          revealed = await revealPageIfPending?.call() ?? false;
          if (!isCurrent()) return null;
          highlightedMatches = await Future.any([
            pending,
            waiter.future.then<List<PdfTextSearchResult>?>((_) => null),
          ]);
        }
      } else if (searcher.getMatchesRangeForPage(pageNumber) == null &&
          searcher.isSearching) {
        // הסריקה מתחילה מעמוד 1: מעבירים אותה לעמוד היעד כדי לא להמתין לכל מה שלפניו.
        final pattern = searcher.pattern;
        if (pattern != null) {
          searcher.startTextSearch(
            pattern,
            goToFirstMatch: false,
            startPageNumber: pageNumber,
          );
        }
        revealed = await revealPageIfPending?.call() ?? false;
        if (!isCurrent()) return null;
        if (searcher.getMatchesRangeForPage(pageNumber) == null &&
            searcher.isSearching) {
          void onUpdate() {
            if (searcher.getMatchesRangeForPage(pageNumber) != null ||
                !searcher.isSearching) {
              if (!waiter.isCompleted) waiter.complete();
            }
          }

          searcher.addListener(onUpdate);
          try {
            onUpdate();
            await waiter.future;
          } finally {
            searcher.removeListener(onUpdate);
          }
        }
      }
      if (!mounted || !isCurrent()) return null;
      final range = pageHighlighter == null
          ? searcher.getMatchesRangeForPage(pageNumber)
          : null;
      if (onlyIfShown || revealed) {
        final state = context.read<PdfBookBloc>().state;
        if (state is! PdfBookLoaded || _currentPage(state) != pageNumber) {
          return null;
        }
      }
      // בזמן הצגת העמוד, המסמך יכול לפסול התאמות שהחילוץ כבר החזיר.
      if (pageHighlighter != null &&
          !identical(
            highlightedMatches,
            pageHighlighter.pageHighlights(pageNumber),
          )) {
        return null;
      }
      final pageMatches = pageHighlighter != null
          ? highlightedMatches ?? const <PdfTextSearchResult>[]
          : range == null
          ? const <PdfTextSearchResult>[]
          : searcher.matches.sublist(range.start, range.end);
      if (pageMatches.isEmpty) return revealed;
      final index = pick(pageMatches).clamp(0, pageMatches.length - 1);
      if (!revealed) beforeNavigate?.call();
      if (pageHighlighter != null) {
        await pageHighlighter.goToPageHighlight(pageMatches[index]);
      } else {
        await searcher.goToMatchOfIndex(range!.start + index);
      }
      return isCurrent() ? true : null;
    } finally {
      if (identical(waiter, _pageScanWaiter)) _pageScanWaiter = null;
    }
  }

  /// מדגיש על העמוד את מה שהמנוע מצא בפועל (כולל fuzzy/מילים חלופיות).
  void _updateAdvancedHighlight(
    List<SearchResult> results,
    String query, {
    HighlightPattern? indexPattern,
  }) {
    final pattern = PdfBookSearchView.buildAdvancedHighlightPattern(
      results.map((r) => r.text),
      query: query,
      settings: _settings,
      indexPattern: indexPattern,
    );
    _lastAdvancedHighlightPattern = pattern;
    _schedulePdfHighlight(pattern);
  }

  static final _phraseQuotes = RegExp(r'(?<![א-ת])["״“”„]|["״“”„](?![א-ת])');

  static bool _hasQuotedFuzzyPhrase(String query) {
    final segments = query.split(_phraseQuotes);
    for (var i = 1; i + 1 < segments.length; i += 2) {
      if (SearchQueryBuilder.hasMultipleWords(segments[i])) return true;
    }
    return false;
  }

  Future<HighlightPattern?> _preparePageWordHighlights(
    String query,
    int requestId,
  ) async {
    final policy = _settings.matchPolicy;
    final needsWordMatcher = switch (_settings.searchMode) {
      SearchMode.exact => false,
      SearchMode.fuzzy =>
        policy.querySemantics == SearchQuerySemantics.regular &&
            !_hasQuotedFuzzyPhrase(query),
      SearchMode.advanced =>
        policy.proximityScope != SearchScope.wordDistance ||
            policy.wordMatchMode != WordMatchMode.all,
    };
    final options = _settings.searchOptions;
    if (!needsWordMatcher ||
        SearchQueryBuilder.optionsRequestVocalized(options) ||
        options.values.any((word) => word['תרגום ארמי'] == true)) {
      return null;
    }
    try {
      return await widget.searchRepository.preparePdfWordHighlightPattern(
        inBookSearchRequest(
          query: query,
          bookPath: _bookPath,
          bookRange: _indexedFilePath.isEmpty
              ? null
              : BookLineRange(filePath: _indexedFilePath, start: 0),
          settings: _settings,
          cancelRequestId: requestId,
        ),
        indexedFilePath: _indexedFilePath,
      );
    } catch (error) {
      debugPrint('[PdfSearch] page word highlights unavailable: $error');
      return null;
    }
  }
}
