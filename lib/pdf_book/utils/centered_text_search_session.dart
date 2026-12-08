import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:otzaria/pdf_book/models/pdf_page_highlight_anchor.dart';
import 'package:otzaria/pdf_book/utils/pdf_page_highlights.dart';
import 'package:pdfrx/pdfrx.dart';

/// ממרכז התאמה באנימציה אחת, תוך שימור הבחירה וניהול הדור של pdfrx.
class CenteredTextSearchSession extends PdfTextSearchSession {
  CenteredTextSearchSession(
    super.controller, {
    super.contextLength,
    PdfPageHighlightAnchor? initialPageHighlight,
  }) : _pendingHighlightRestore = initialPageHighlight,
       _highlightQuery = initialPageHighlight?.query ?? '',
       super(onNavigateToMatch: _centerMatch);

  late final _pageHighlights = PdfPageHighlights(
    loadText: _loadHighlightText,
    onChanged: notifyListeners,
    contextLength: contextLength,
  );
  PdfPageHighlightAnchor? _highlightSelection;
  PdfPageHighlightAnchor? _pendingHighlightRestore;
  String _highlightQuery;
  PdfDocument? _highlightDocument;
  int? _highlightPageCount;
  int? _loadingReadyPage;
  int? _loadingGeneration;
  StreamSubscription<PdfDocumentEvent>? _highlightEvents;
  final _paintedPages = <int>{};
  bool _paintPending = false;
  bool _disposed = false;
  int _highlightNavigation = 0;
  int? _navigationOriginPage;
  VoidCallback? _removeMatchNavigationListener;

  /// ההדגשות הן לעמודים שנדרשו בלבד, ואינן מניין תוצאות של הספר כולו.
  bool get isPageHighlighting => _pageHighlights.pattern != null;

  PdfPageHighlightAnchor? get pageHighlightAnchor =>
      _highlightSelection ?? _pendingHighlightRestore;

  void startPageHighlights(Pattern? pattern, {String query = ''}) {
    if (_disposed) return;
    _observeHighlightDocument();
    if (_pendingHighlightRestore?.query != query) {
      _pendingHighlightRestore = null;
    }
    final generation = _pageHighlights.generation;
    if (_highlightQuery != query) _pageHighlights.clear();
    _highlightQuery = query;
    final wasHighlighting = isPageHighlighting;
    _pageHighlights.setPattern(pattern);
    if (generation == _pageHighlights.generation &&
        (pattern != null || super.pattern == null)) {
      return;
    }
    _highlightSelection = null;
    if (wasHighlighting) _pendingHighlightRestore = null;
    cancelSearchNavigation();
    super.resetTextSearch();
    if (pattern != null) {
      _observeHighlightDocument();
      if (_pendingHighlightRestore != null) {
        unawaited(_restorePageHighlight());
      } else {
        final page = controller?.pageNumber;
        if (page != null) unawaited(ensurePageHighlights(page));
      }
    }
  }

  Future<void> _restorePageHighlight() async {
    final anchor = _pendingHighlightRestore;
    if (anchor == null || !isActive || !isPageHighlighting) return;
    final generation = _pageHighlights.generation;
    final matches = await ensurePageHighlights(
      anchor.pageNumber,
      forNavigation: true,
    );
    if (_disposed ||
        !isActive ||
        generation != _pageHighlights.generation ||
        !identical(anchor, _pendingHighlightRestore)) {
      return;
    }
    _pendingHighlightRestore = null;
    _highlightSelection =
        matches?.any(
              (match) => match.start == anchor.start && match.end == anchor.end,
            ) ==
            true
        ? anchor
        : null;
    notifyListeners();
  }

  void discardPageHighlightSelection() {
    _highlightSelection = null;
    _pendingHighlightRestore = null;
    cancelSearchNavigation();
  }

  List<PdfTextSearchResult>? pageHighlights(int pageNumber) {
    if (_disposed) return null;

    _observeHighlightDocument();
    return _pageHighlights.matchesForPage(pageNumber);
  }

  bool get hasPendingSearchNavigation => _removeMatchNavigationListener != null;

  void cancelSearchNavigation() {
    _highlightNavigation++;
    _navigationOriginPage = null;
    _removeMatchNavigationListener?.call();
    _removeMatchNavigationListener = null;
  }

  void onDisplayedPageChanged(int? pageNumber) {
    final origin = _navigationOriginPage;
    if (origin != null && origin != pageNumber) cancelSearchNavigation();
  }

  /// ההתאמה הראשונה שאליה עוברים כשטרם נבחרה תוצאה: מהעמוד הנוכחי ואילך
  /// (בחזרה: האחרונה שלפניו), ובלי כאלה עוטפים לצד השני. null כשאין התאמות.
  static int? navigationStartIndex(
    List<PdfTextSearchResult> matches, {
    required int currentPage,
    required bool forward,
  }) {
    if (matches.isEmpty) return null;
    var low = 0;
    var high = matches.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (matches[mid].pageNumber < currentPage) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    if (forward) return low < matches.length ? low : 0;
    return low > 0 ? low - 1 : matches.length - 1;
  }

  /// מחפש לפי סדר המסמך גם בזמן שהתוצאות עדיין מתפרסמות.
  void navigateSearchMatch({
    required bool forward,
    ValueChanged<int>? beforeNavigate,
  }) {
    cancelSearchNavigation();
    if (isPageHighlighting) {
      unawaited(
        navigatePageHighlight(
          forward: forward,
          beforeNavigate: beforeNavigate,
        ),
      );
      return;
    }
    final viewer = controller;
    if (viewer == null || !isActive) return;
    final document = viewer.document;
    final total = document.pages.length;
    if (total == 0) return;
    final shown = viewer.pageNumber;
    final selectedIndex = currentIndex;
    final selected = selectedIndex == null ? null : matches[selectedIndex];
    final search = searchSession;
    final step = forward ? 1 : -1;
    final edge = forward ? 1 : total;
    var page =
        selected?.pageNumber ??
        (shown == null ? edge : shown + (forward ? 0 : -1));
    // בחירה קיימת נשארת מוגבלת לקצה הספר. ניווט ראשון בודק גם את הצד השני.
    var remaining = selected == null
        ? total
        : forward
        ? total - page + 1
        : page;
    _navigationOriginPage = shown;

    void navigate(int? index) {
      cancelSearchNavigation();
      if (index == null || index < 0 || index >= matches.length) return;
      beforeNavigate?.call(matches[index].pageNumber);
      unawaited(goToMatchOfIndex(index));
    }

    void advance() {
      final current = currentIndex;
      if (_disposed ||
          !isActive ||
          search != searchSession ||
          (current == null
              ? selected != null
              : !identical(matches[current], selected)) ||
          controller?.pageNumber != shown ||
          !identical(controller?.document, document)) {
        cancelSearchNavigation();
        return;
      }
      if (!isSearching) {
        navigate(
          current == null
              ? navigationStartIndex(
                  matches,
                  currentPage: shown ?? (forward ? 1 : total + 1),
                  forward: forward,
                )
              : current + step,
        );
        return;
      }
      while (remaining > 0) {
        if (page < 1 || page > total) page = edge;
        final range = getMatchesRangeForPage(page);
        if (range == null) return;
        final index = selected?.pageNumber == page && current != null
            ? current + step
            : forward
            ? range.start
            : range.end - 1;
        if (index >= range.start && index < range.end) {
          navigate(index);
          return;
        }
        page += step;
        remaining--;
      }
      cancelSearchNavigation();
    }

    _removeMatchNavigationListener = addListener(advance);
    advance();
    final activePattern = pattern;
    if (_removeMatchNavigationListener != null &&
        activePattern != null &&
        page != searchingPageNumber) {
      // מקדימים את העמוד החסר הראשון בלי לטעון אותו פעם נוספת במקביל לסריקה.
      super.startTextSearch(
        activePattern,
        goToFirstMatch: false,
        startPageNumber: page,
        maxResults: maxResults,
      );
    }
  }

  Future<PdfPageText?> _loadHighlightText(int page) {
    final document = controller?.document;
    _loadingReadyPage =
        document != null &&
            page <= document.pages.length &&
            document.pages[page - 1].isLoaded
        ? page
        : null;
    _loadingGeneration = _pageHighlights.generation;
    return loadText(pageNumber: page);
  }

  Future<List<PdfTextSearchResult>?> ensurePageHighlights(
    int pageNumber, {
    bool forNavigation = false,
  }) {
    final document = controller?.document;
    if (document == null ||
        pageNumber < 1 ||
        pageNumber > document.pages.length) {
      return Future.value(null);
    }
    _observeHighlightDocument();
    return _pageHighlights.ensurePage(pageNumber, forNavigation: forNavigation);
  }

  void _observeHighlightDocument() {
    final document = controller?.document;
    if (identical(document, _highlightDocument)) return;
    _highlightEvents?.cancel();
    if (_highlightDocument != null) {
      _pageHighlights.clear();
      discardPageHighlightSelection();
    }
    _highlightDocument = document;
    _highlightPageCount = document?.pages.length;
    if (document == null) return;
    final restorePage = _pendingHighlightRestore?.pageNumber;
    var restorePageLoaded =
        restorePage != null &&
        restorePage >= 1 &&
        restorePage <= document.pages.length &&
        document.pages[restorePage - 1].isLoaded;
    _highlightEvents = document.events.listen((event) {
      if (_disposed) return;
      bool affects(int page) =>
          _pageHighlights.hasCachedPage(page) ||
          _highlightSelection?.pageNumber == page ||
          (_pendingHighlightRestore?.pageNumber == page && restorePageLoaded) ||
          (_pageHighlights.loadingPage == page &&
              _loadingReadyPage == page &&
              _loadingGeneration == _pageHighlights.generation);
      if (isPageHighlighting &&
          event is PdfDocumentPageStatusChangedEvent &&
          (document.pages.length != _highlightPageCount ||
              event.changes.keys.any(affects) ||
              event.changes.values.whereType<PdfPageStatusMoved>().any(
                (change) => affects(change.oldPageNumber),
              ))) {
        _highlightPageCount = document.pages.length;
        _pageHighlights.clear();
        discardPageHighlightSelection();
        notifyListeners();
      }
      // metadata ראשונית אינה שינוי בתוכן שנבחר; שינוי נוסף כבר פוסל את העוגן.
      if (restorePage != null &&
          restorePage >= 1 &&
          restorePage <= document.pages.length &&
          document.pages[restorePage - 1].isLoaded) {
        restorePageLoaded = true;
      }
    });
  }

  Future<void> goToPageHighlight(PdfTextSearchResult match) async {
    final viewer = controller;
    if (viewer == null || !isActive || !isPageHighlighting) return;
    final navigation = ++_highlightNavigation;
    final generation = _pageHighlights.generation;
    _pendingHighlightRestore = null;
    _highlightSelection = PdfPageHighlightAnchor(
      pageNumber: match.pageNumber,
      start: match.start,
      end: match.end,
      query: _highlightQuery,
    );
    await _centerMatch(viewer, match);
    if (_disposed ||
        !isActive ||
        navigation != _highlightNavigation ||
        generation != _pageHighlights.generation) {
      return;
    }
    viewer.setCurrentPageNumber(match.pageNumber);
    notifyListeners();
  }

  /// קיצור הבא/הקודם מחפש מעבר לעמוד הנוכחי רק כשהמשתמש מבקש לעבור.
  /// ללא בחירה מתחילים מהעמוד המוצג, ואם אין התאמות בכיוון — עוטפים לצד השני.
  Future<void> navigatePageHighlight({
    required bool forward,
    ValueChanged<int>? beforeNavigate,
  }) async {
    final viewer = controller;
    if (viewer == null || !isPageHighlighting || !isActive) return;
    cancelSearchNavigation();
    final navigation = _highlightNavigation;
    final generation = _pageHighlights.generation;
    final shownPage = viewer.pageNumber;
    _navigationOriginPage = shownPage;
    await _restorePageHighlight();
    if (_disposed ||
        !isActive ||
        navigation != _highlightNavigation ||
        generation != _pageHighlights.generation ||
        viewer.pageNumber != shownPage) {
      if (navigation == _highlightNavigation) cancelSearchNavigation();
      return;
    }
    final selected = _highlightSelection;
    final total = viewer.document.pages.length;
    if (total == 0) {
      cancelSearchNavigation();
      return;
    }
    final end = forward ? total : 1;

    /// true: עברנו להתאמה; false: אין התאמה בטווח; null: הניווט בוטל או התיישן.
    Future<bool?> scan(int from, int to) async {
      for (
        var page = from;
        forward ? page <= to : page >= to;
        page += forward ? 1 : -1
      ) {
        final matches = await ensurePageHighlights(page, forNavigation: true);
        if (_disposed ||
            !isActive ||
            navigation != _highlightNavigation ||
            generation != _pageHighlights.generation ||
            viewer.pageNumber != shownPage ||
            matches == null) {
          return null;
        }
        final candidates = forward ? matches : matches.reversed;
        for (final match in candidates) {
          if (selected != null &&
              page == selected.pageNumber &&
              (forward
                  ? match.start <= selected.start
                  : match.start >= selected.start)) {
            continue;
          }
          _navigationOriginPage = null;
          beforeNavigate?.call(page);
          await goToPageHighlight(match);
          return true;
        }
      }
      return false;
    }

    try {
      if (selected != null) {
        await scan(selected.pageNumber, end);
        return;
      }
      final shown = shownPage?.clamp(1, total);
      if (shown == null) {
        await scan(forward ? 1 : total, end);
        return;
      }
      final found = await scan(forward ? shown : shown - 1, end);
      if (found == false) {
        await scan(forward ? 1 : total, forward ? shown - 1 : shown);
      }
    } finally {
      if (navigation == _highlightNavigation) _navigationOriginPage = null;
    }
  }

  @override
  void pageTextMatchPaintCallback(Canvas canvas, Rect pageRect, PdfPage page) {
    if (!isPageHighlighting) {
      super.pageTextMatchPaintCallback(canvas, pageRect, page);
      return;
    }
    if (!isActive || _disposed) return;
    _paintedPages.add(page.pageNumber);
    if (!_paintPending) {
      _paintPending = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _paintPending = false;
        if (_disposed) return;
        _pageHighlights.setVisiblePages(Set.of(_paintedPages));
        _paintedPages.clear();
      });
    }
    final matches = pageHighlights(page.pageNumber);
    if (matches == null) {
      unawaited(ensurePageHighlights(page.pageNumber));
      return;
    }
    final params = controller?.params;
    final selection = _highlightSelection;
    for (final match in matches) {
      final isSelected =
          selection != null &&
          match.pageNumber == selection.pageNumber &&
          match.start == selection.start &&
          match.end == selection.end;
      final color = isSelected
          ? params?.activeMatchTextColor
          : params?.matchTextColor;
      if (color == null) continue;
      final paint = Paint()..color = color;
      for (final bounds in match.rects) {
        canvas.drawRect(
          bounds
              .toRect(page: page, scaledPageSize: pageRect.size)
              .translate(pageRect.left, pageRect.top),
          paint,
        );
      }
    }
  }

  @override
  void startTextSearch(
    Pattern pattern, {
    bool caseInsensitive = true,
    bool goToFirstMatch = true,
    bool searchImmediately = false,
    int? startPageNumber,
    int? maxResults,
  }) {
    _pageHighlights.setPattern(null);
    discardPageHighlightSelection();
    super.startTextSearch(
      pattern,
      caseInsensitive: caseInsensitive,
      goToFirstMatch: goToFirstMatch,
      searchImmediately: searchImmediately,
      startPageNumber: startPageNumber,
      maxResults: maxResults,
    );
  }

  @override
  void resetTextSearch() {
    _pageHighlights.setPattern(null);
    discardPageHighlightSelection();
    super.resetTextSearch();
  }

  @override
  set isActive(bool value) {
    _pageHighlights.setActive(value);
    if (!value) cancelSearchNavigation();
    super.isActive = value;
    if (value) unawaited(_restorePageHighlight());
  }

  @override
  void releaseCachedText() {
    _pageHighlights.clear();
    cancelSearchNavigation();
    super.releaseCachedText();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelSearchNavigation();
    _highlightEvents?.cancel();
    _pageHighlights.dispose();
    super.dispose();
  }

  static Future<void> _centerMatch(
    PdfViewerController controller,
    PdfTextSearchResult match,
  ) {
    final rect = controller.calcRectForRectInsidePage(
      pageNumber: match.pageNumber,
      rect: match.bounds,
    );
    return controller.goTo(controller.calcMatrixFor(rect.center));
  }
}
