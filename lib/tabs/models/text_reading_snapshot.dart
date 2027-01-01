part of 'text_tab.dart';

/// מצב הקריאה שמשותף לשכפול ולשמירה, ללא יצירת BLoC.
class TextReadingSnapshot {
  TextReadingSnapshot._capture(TextBookTab tab) {
    final state = tab.blocState;
    _book = tab.book;
    _persistedBook = state is TextBookLoaded ? state.book : tab.book;
    _title = tab.title;
    // גם בתצוגת טקסט נשמר העמוד האחרון; צורת הדף בודקת שהוא עדיין מכיל את השורה.
    _readingAnchor = _anchorWithPage(
      tab.lines.captureAnchor(),
      tab.lines.position.value?.isTarget == true ? null : tab.lastFixedPage,
    );
    _navigationHistory = tab.lines.historyToJson();
    _index = _readingAnchor?.line ?? tab.index;
    // טאב שטרם הוצג (למשל תוצאה נוספת מאיתור) עדיין לא חישב עוגן מהסמן.
    _markerReference = _readingAnchor == null ? tab.markerReference : null;
    _isPinned = tab.isPinned;
    _dedupeKey = tab.dedupeKey;
    _historySlot = tab.historySlot;
    _pageShapeLayout = tab.pageShapeLayout.localLayout;
    _pageShapeShown = tab.pageShapeLayout.shown;
    _showLeftPane = state.showLeftPane;
    _openCommentaryPane = tab.openCommentaryPane;
    _commentators = tab.commentators;
    _commentaryPaneOpen = tab.commentaryPaneOpen;
    _persistedSplitView = tab._lastSplitView;
    _persistedPageShapeView = tab._lastShowPageShapeView;
    _persistedFixedPageView = tab._lastShowFixedPageView;
    _highlightText = tab.highlightText;
    _highlightRange = tab.highlightRange;
    _permanentHighlightLine = tab.permanentHighlightLine;
    _searchResultLines = tab.initialSearchResultLines;
    _pinpointHighlight = tab.pinpointHighlight;
    _pinpointHighlightSectionIndex = tab.pinpointHighlightSectionIndex;

    final (
      text,
      options,
      alternatives,
      spacing,
      mode,
      distance,
      policy,
      origin,
      template,
    ) = switch (state) {
      TextBookLoaded s => (
        s.searchText,
        s.searchOptions,
        s.alternativeWords,
        s.spacingValues,
        s.searchMode,
        s.searchDistance,
        s.matchPolicy,
        s.searchOrigin,
        s.searchTemplate,
      ),
      TextBookInitial s => (
        s.searchText,
        s.searchOptions,
        s.alternativeWords,
        s.spacingValues,
        s.searchMode,
        s.searchDistance,
        s.matchPolicy,
        s.searchOrigin,
        s.searchTemplate,
      ),
      _ => (
        tab.searchText,
        tab.searchOptions,
        tab.alternativeWords,
        tab.spacingValues,
        tab.searchMode,
        tab.searchDistance,
        tab.matchPolicy,
        tab.searchOrigin,
        tab.searchTemplate,
      ),
    };
    _search = ReadingTabSearchState(
      searchText: text,
      searchOrigin: origin,
      searchTemplate: template,
      searchOptions: options,
      alternativeWords: alternatives,
      spacingValues: spacing,
      searchMode: mode,
      searchDistance: distance,
      matchPolicy: policy,
    ).copy();

    if (state is TextBookLoaded) {
      _splitView = state.showSplitView;
      _pageShapeView = state.showPageShapeView;
      _fixedPageView = state.showFixedPageView;
      _commentators =
          state.activeCommentators.isNotEmpty || state.hasExplicitCommentators
          ? state.activeCommentators
          : null;
      _highlightText = state.highlightText;
      _highlightRange = state.highlightRange;
      _permanentHighlightLine = state.permanentHighlightLine;
      _searchResultLines = state.searchResultLines;
      _pinpointHighlight = state.pinpointHighlightText;
      _pinpointHighlightSectionIndex = state.pinpointHighlightIndex;
      _persistedSplitView = state.showSplitView;
      if (!state.showFixedPageView) {
        _persistedPageShapeView = state.showPageShapeView;
      }
      _persistedFixedPageView = state.showFixedPageView;
    } else if (state is TextBookInitial) {
      _splitView = state.splitedView;
      _pageShapeView = state.showPageShapeView;
      _fixedPageView = state.showFixedPageView;
    }
    _commentators = _commentators == null ? null : List.of(_commentators!);
    _searchResultLines = _searchResultLines == null
        ? null
        : Set.of(_searchResultLines!);
  }

  late final TextBook _book;
  late final TextBook _persistedBook;
  late final String _title;
  late final int _index;
  late final ReadingAnchor? _readingAnchor;
  late final String? _markerReference;
  late final Map<String, Object>? _navigationHistory;
  late final bool _isPinned;
  late final String? _dedupeKey;
  late final String? _historySlot;
  late final PageShapeTabLayout? _pageShapeLayout;
  late final PageShapeTabLayout? _pageShapeShown;
  late final bool _showLeftPane;
  late final bool _openCommentaryPane;
  late final ReadingTabSearchState _search;
  List<String>? _commentators;
  late final bool? _commentaryPaneOpen;
  bool? _splitView;
  bool? _pageShapeView;
  bool? _fixedPageView;
  late bool _persistedSplitView;
  late bool _persistedPageShapeView;
  late bool _persistedFixedPageView;
  late String _highlightText;
  TextHighlightRange? _highlightRange;
  int? _permanentHighlightLine;
  Set<int>? _searchResultLines;
  String? _pinpointHighlight;
  int? _pinpointHighlightSectionIndex;

  /// בונה טאב עצמאי ושומר את זהותו הזמנית, שאינה נשמרת לדיסק.
  TextBookTab createTab() {
    final search = _search.copy();
    final tab = TextBookTab(
      book: _book,
      index: _index,
      initialReadingAnchor: _readingAnchor,
      searchText: search.searchText,
      searchOrigin: search.searchOrigin,
      searchTemplate: search.searchTemplate,
      searchOptions: search.searchOptions,
      alternativeWords: search.alternativeWords,
      spacingValues: search.spacingValues,
      searchMode: search.searchMode,
      searchDistance: search.searchDistance,
      matchPolicy: search.matchPolicy,
      highlightText: _highlightText,
      highlightRange: _highlightRange,
      permanentHighlightLine: _permanentHighlightLine,
      initialSearchResultLines: _searchResultLines == null
          ? null
          : Set.of(_searchResultLines!),
      pinpointHighlight: _pinpointHighlight,
      pinpointHighlightSectionIndex: _pinpointHighlightSectionIndex,
      commentators: _commentators == null ? null : List.of(_commentators!),
      commentaryPaneOpen: _commentaryPaneOpen,
      openLeftPane: _showLeftPane,
      restoredLeftPane: true,
      openCommentaryPane: _openCommentaryPane,
      splitedView: _splitView,
      showPageShapeView: (_fixedPageView ?? _persistedFixedPageView)
          ? _persistedPageShapeView
          : _pageShapeView,
      showFixedPageView: _fixedPageView ?? _persistedFixedPageView,
      isPinned: _isPinned,
      dedupeKey: _dedupeKey,
      markerReference: _markerReference,
    )..historySlot = _historySlot;
    tab.lines.restoreHistory(_navigationHistory);
    tab.pageShapeLayout
      ..setOverride(_pageShapeLayout)
      ..noteShown(_pageShapeShown);
    return tab;
  }

  /// שומר את פורמט הטאב הקיים ואת נתוני הספר שהועשרו בזמן הקריאה.
  Map<String, dynamic> toJson() => {
    'title': _title,
    'book': _persistedBook.toJson(),
    'initalIndex': _index,
    if (_readingAnchor != null) 'readingAnchor': _readingAnchor.toJson(),
    'markerReference': ?_markerReference,
    'commentators': _commentators ?? <String>[],
    if (_commentators?.isEmpty ?? false) 'hasExplicitCommentators': true,
    'commentaryPaneOpen': ?_commentaryPaneOpen,
    'splitedView': _persistedSplitView,
    'showPageShapeView': _persistedPageShapeView,
    'showFixedPageView': _persistedFixedPageView,
    'showLeftPane': _showLeftPane,
    'isPinned': _isPinned,
    'type': 'TextBookTab',
    'historySlot': ?_historySlot,
    'pageShapeLayout': ?_pageShapeLayout?.toJson(),
    'navigationHistory': ?_navigationHistory,
    if (_highlightText.isNotEmpty) 'highlightText': _highlightText,
    if (_highlightRange != null) 'highlightRange': _highlightRange!.toJson(),
    'permanentHighlightLine': ?_permanentHighlightLine,
    // null = חיפוש שלא רץ; סט ריק = חיפוש שלא מצא תוצאות.
    if (_searchResultLines != null)
      'initialSearchResultLines': _searchResultLines!.toList(),
    if (_pinpointHighlight != null && _pinpointHighlight!.isNotEmpty)
      'pinpointHighlight': _pinpointHighlight,
    'pinpointHighlightSectionIndex': ?_pinpointHighlightSectionIndex,
    ..._search.toJson(),
  };
}

/// [anchor] עם [page] כ-viewHint, כשאין לו כבר עמוד.
ReadingAnchor? _anchorWithPage(ReadingAnchor? anchor, TalmudDafRef? page) =>
    anchor == null || anchor.viewHint != null || page == null
    ? anchor
    : ReadingAnchor(
        line: anchor.line,
        intraLineFraction: anchor.intraLineFraction,
        alignment: anchor.alignment,
        viewHint: page.viewHint,
      );
