import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/plugins/view/plugin_search_field_actions.dart';

import 'dart:async';

import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/search/view/in_book_snippet_style.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/models/pdf_index_setting.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria/search/view/whole_word_search_action.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/pdf_book/utils/centered_text_search_session.dart';
import 'package:otzaria/pdf_book/utils/pdf_engine_result_ordinals.dart';
import 'package:otzaria/pdf_book/utils/pdf_search_result_list.dart';
import 'package:otzaria/pdf_book/utils/pdf_user_regex_pattern.dart';
import 'package:otzaria/pdf_book/utils/pdf_word_highlight_pattern.dart';
import 'package:otzaria/pdf_book/utils/proximity_highlight_pattern.dart';
import 'package:otzaria/pdf_book/utils/result_lines_highlight_pattern.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/search/view/in_book_advanced_search_dialog.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/reading_tab_search_state.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/search/utils/search_query_sync.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/navigation/search_pane_base.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

class PdfBookSearchView extends StatefulWidget {
  const PdfBookSearchView({
    required this.textSearcher,
    required this.searchController,
    required this.focusNode,
    this.outline,
    this.bookTitle,
    this.bookTopics,
    this.bookCategoryPath,
    this.bookId,
    this.source = BookSource.official,
    this.externalLibraryId,
    this.pdfFilePath,
    this.initialSearchOptions = const {},
    this.initialAlternativeWords = const {},
    this.initialSpacingValues = const {},
    this.initialSearchMode = SearchMode.exact,
    this.initialSearchDistance = 0,
    this.initialMatchPolicy = SearchMatchPolicy.standard,
    this.initialSearchOrigin = InBookSearchOrigin.inBook,
    this.initialSearchTemplate,
    this.incomingSearchConfiguration,
    this.onSearchResultNavigated,
    this.onNavigationStarted,
    this.takeCenterMatchPage,
    this.searchRepository = const SearchRepository(),
    super.key,
  });

  final PdfTextSearchSession textSearcher;
  final TextEditingController searchController;
  final FocusNode focusNode;
  final List<PdfOutlineNode>? outline;
  final String? bookTitle;
  final String? bookTopics;
  final String? bookCategoryPath;

  /// מזהי הספר לבניית נתיב ה-facet — חייבים להיכלל בדיוק כמו באינדוקס
  /// (id:/uid:/ext:), אחרת מסלול המנוע מחפש תחת facet שאינו קיים.
  final int? bookId;
  final BookSource source;
  final String? externalLibraryId;

  /// Absolute path to the currently opened PDF file.
  ///
  /// Used to ensure in-book PDF search doesn't return results from a same-title
  /// text book (TXT) that shares the same facet path in the search index.
  final String? pdfFilePath;

  final Map<String, Map<String, bool>> initialSearchOptions;
  final Map<int, List<String>> initialAlternativeWords;
  final Map<String, String> initialSpacingValues;
  final SearchMode initialSearchMode;
  final int initialSearchDistance;
  final SearchMatchPolicy initialMatchPolicy;
  final InBookSearchOrigin initialSearchOrigin;
  final InBookSearchTemplate? initialSearchTemplate;

  /// תצורת חיפוש שממתינה להחלה אטומית בחלונית.
  final ValueNotifier<ReadingTabSearchState?>? incomingSearchConfiguration;

  final VoidCallback? onSearchResultNavigated;
  final ValueChanged<int>? onNavigationStarted;

  /// עמוד התוצאה שפתחה את הספר; בקשה זמנית שנצרכת פעם אחת.
  final int? Function()? takeCenterMatchPage;

  /// מנוע החיפוש המתקדם. נחלף בבדיקות במימוש שלא נוגע במנוע ה-Rust.
  final SearchRepository searchRepository;

  /// חישוב האינדקס הוויזואלי ב-ScrollablePositionedList של תוצאות החיפוש,
  /// שאליו יש לגלול בהתאם לעמוד הנוכחי בספר.
  ///
  /// [resultsPageNumbersSorted] — מספרי עמוד לכל תוצאה, ממוינים בסדר עולה.
  /// [currentPage] — העמוד בו המשתמש נמצא כרגע.
  ///
  /// היעד: כותרת העמוד הראשון שגדול או שווה ל-[currentPage]. אם כל
  /// העמודים בתוצאות לפני המיקום הנוכחי, היעד הוא כותרת העמוד האחרון
  /// (התוצאה הקרובה ממעל), לא הראשון.
  @visibleForTesting
  static int computeTargetVisualIndexForTesting({
    required List<int> resultsPageNumbersSorted,
    required int currentPage,
  }) {
    if (resultsPageNumbersSorted.isEmpty) return 0;

    var resultIndex = 0;
    var visualIndex = 0;
    var lastHeaderIndex = 0;

    // הקלט כבר ממוין לפי עמוד. מעבר יחיד מספיק גם לאיתור עמוד היעד וגם
    // לספירת כותרות/תוצאות שקודמות לו; אין צורך ב-Set, העתקה ומיון חוזר.
    while (resultIndex < resultsPageNumbersSorted.length) {
      final page = resultsPageNumbersSorted[resultIndex];
      lastHeaderIndex = visualIndex;
      if (page >= currentPage) return visualIndex;

      visualIndex++; // כותרת העמוד
      do {
        visualIndex++;
        resultIndex++;
      } while (resultIndex < resultsPageNumbersSorted.length &&
          resultsPageNumbersSorted[resultIndex] == page);
    }

    // כל התוצאות לפני המיקום הנוכחי — כותרת העמוד האחרון.
    return lastHeaderIndex;
  }

  /// הודעה כשמסלול המנוע החזיר 0 תוצאות והספר כלל אינו באינדקס —
  /// בלעדיה "אין תוצאות" הגנרי מסתיר מהמשתמש את הסיבה האמיתית.
  @visibleForTesting
  static String? missingFromIndexNotice({
    required String? indexedFilePath,
    required bool indexInitialized,
    required Set<String> indexedFilePaths,
    bool excludedByIndexMode = false,
    bool pdfIndexingOff = false,
  }) {
    if (indexedFilePath == null || indexedFilePath.isEmpty) return null;
    if (!indexInitialized) return null;
    if (indexedFilePaths.contains(indexedFilePath)) return null;
    if (pdfIndexingOff) return PdfMessages.pdfBooksNotInSearchIndex;
    return excludedByIndexMode
        ? PdfMessages.personalBookNotInSearchIndex
        : PdfMessages.bookNotInSearchIndex;
  }

  /// אותיות עבריות ואנגליות — שכבת טקסט עם ספרות ופיסוק בלבד אינה שמישה.
  static final RegExp _searchableLetter = RegExp(r'[A-Za-zא-ת]');

  /// האם בטקסט שנדגם מהעמודים יש אות שאפשר לחפש בה.
  @visibleForTesting
  static bool hasSearchableText(Iterable<String> pageTexts) =>
      pageTexts.any(_searchableLetter.hasMatch);

  /// שורת ההקשר של ההתאמה, מוגבלת גם כששכבת הטקסט חסרה ירידות שורה.
  @visibleForTesting
  static String matchLineSnippet(PdfTextSearchResult match, String fallback) {
    final text = match.contextText;
    final start = match.start - match.contextStart;
    final end = match.end - match.contextStart;
    if (start < 0 || end < start || end > text.length) return fallback;
    const maxChars = 240;
    final leftLimit = (start - 80).clamp(0, text.length);
    final rightLimit = (leftLimit + maxChars).clamp(0, text.length);
    var lineStart = start;
    while (lineStart > leftLimit && text.codeUnitAt(lineStart - 1) != 10) {
      lineStart--;
    }
    var lineEnd = end.clamp(lineStart, rightLimit);
    while (lineEnd < rightLimit && text.codeUnitAt(lineEnd) != 10) {
      lineEnd++;
    }
    final line = text.substring(lineStart, lineEnd).trim();
    if (line.isEmpty) return fallback;
    final before = lineStart > 0
        ? text.codeUnitAt(lineStart - 1) != 10
        : match.contextStart > 0;
    final after = lineEnd < text.length
        ? text.codeUnitAt(lineEnd) != 10
        : match.contextStart + lineEnd < match.pageTextLength;
    return '${before ? '…' : ''}$line${after ? '…' : ''}';
  }

  /// העמודים שנדגמים לבדיקת קיום טקסט: העמוד שהמשתמש רואה ועוד שניים
  /// פרושׂים על הספר — עמוד בודד עלול להיות שער או לוח תמונות.
  @visibleForTesting
  static List<int> textLayerProbePages({
    required int currentPage,
    required int totalPages,
  }) {
    if (totalPages <= 0) return const [];
    int clamped(int page) => page.clamp(1, totalPages);
    return <int>{
      clamped(currentPage),
      clamped((totalPages / 3).ceil()),
      clamped((totalPages * 2 / 3).ceil()),
    }.toList();
  }

  /// תקרת מונחים ייחודיים לתבנית ההדגשה, כדי שהרגקס לא יתנפח.
  static const int _maxHighlightTerms = 50;

  /// תבנית הדגשה מהמתאם לעמוד, מהתאמת המרווח או מהסימונים ב-[resultHtmls].
  @visibleForTesting
  static Pattern? buildAdvancedHighlightPattern(
    Iterable<String> resultHtmls, {
    String query = '',
    InBookSearchSettings settings = const InBookSearchSettings(),
    HighlightPattern? indexPattern,
  }) {
    if (indexPattern?.matcher case final matcher?) {
      final policy = settings.matchPolicy;
      return PdfWordHighlightPattern(
        matcher,
        indexPattern!.wordBoundaryEligible,
        settings.searchMode == SearchMode.fuzzy
            ? WordMatchMode.all
            : policy.wordMatchMode,
        policy.wordMatchCount,
      );
    }
    final proximity = _proximityPattern(resultHtmls, query, settings);
    if (proximity != null) return proximity;

    // מונחים עם מקור זהה (`"`/`״`) חולקים אינדקס ותופסים מקום אחד בתקרה.
    final sourceIndex = <String, int>{};
    final sources = <String>[];
    final termSets = <Set<int>>[];
    for (final html in resultHtmls) {
      // קטע שחוצה שורה מחובר ב-<br>, וכל צד שלו הוא שורה משלו בעמוד.
      for (final line in html.split(_lineBreakTag)) {
        final set = <int>{};
        for (final term in SnippetBuilder.extractHighlightedTerms(line)) {
          final source = buildLiteralPattern(term)?.source;
          if (source == null) continue;
          var index = sourceIndex[source];
          if (index == null && sources.length < _maxHighlightTerms) {
            index = sourceIndex[source] = sources.length;
            sources.add(source);
          }
          if (index != null) set.add(index);
        }
        termSets.add(set);
      }
    }
    if (sources.isEmpty) return null;
    final lines = ResultLinesHighlightPattern.build(sources, termSets);
    if (lines != null && lines.requiresWholeLines) return lines;
    return RegExp(
      sources.map((source) => '(?:$source)').join('|'),
      caseSensitive: false,
      unicode: true,
    );
  }

  static final RegExp _lineBreakTag = RegExp(
    r'<br[\t\n\f\r ]*/?>',
    caseSensitive: false,
  );

  /// כמה קטעים נבדקים לפני שמוותרים על המתאם: כל קטע מפוענח כ-HTML.
  static const int _maxProximityProbes = 20;

  static ProximityHighlightPattern? _proximityPattern(
    Iterable<String> resultHtmls,
    String query,
    InBookSearchSettings settings,
  ) {
    // במקורב, בטווח פסקה/כותרת וב"לפחות N מילים" אין דרישה לרצף.
    if (query.isEmpty || settings.searchMode == SearchMode.fuzzy) return null;
    final policy = settings.matchPolicy;
    if (policy.proximityScope != SearchScope.wordDistance ||
        policy.wordMatchMode != WordMatchMode.all) {
      return null;
    }
    final pattern = ProximityHighlightPattern(query, settings);
    for (final html in resultHtmls.take(_maxProximityProbes)) {
      if (pattern.spans(SnippetBuilder.htmlToPlainText(html)).isNotEmpty) {
        return pattern;
      }
    }
    return null;
  }

  /// התבנית של החיפוש הפשוט. עם [reversed] היא נבנית על סדר המילים ההפוך —
  /// מסלול הנסיגה לשכבת טקסט סרוקה ששומרת כל שורה בסדר ויזואלי.
  ///
  /// בסדר ההפוך מוחזר `null` כשאין מה להפוך: מילה אחת, או שאילתה שסדרה
  /// ההפוך זהה לה.
  @visibleForTesting
  static LiteralSearchPattern? buildSimpleSearchPattern(
    String query, {
    bool wholeWord = true,
    bool reversed = false,
  }) {
    if (!reversed) return buildLiteralPattern(query, wholeWord: wholeWord);

    final normalized = normalizeLiteralQuery(query);
    final words = normalized.split(' ');
    if (words.length < 2) return null;
    final reversedQuery = words.reversed.join(' ');
    if (reversedQuery == normalized) return null;

    return buildLiteralPattern(reversedQuery, wholeWord: wholeWord);
  }

  @override
  State<PdfBookSearchView> createState() => PdfBookSearchViewState();
}

class PdfBookSearchViewState extends State<PdfBookSearchView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final ItemScrollController _resultsScrollController = ItemScrollController();
  final ItemPositionsListener _resultsPositions =
      ItemPositionsListener.create();

  /// ההתאמה הנוכחית שהרשימה כבר נגללה אליה.
  SearchResult? _revealedMatch;

  bool _isSearching = false;
  List<SearchResult> _searchResults = [];

  /// Whether the engine found more results than the pane shows.
  bool _resultsTruncated = false;
  String _simpleSearchQuery = '';

  /// Raw text for navigation results; the controller can contain an edit still
  /// waiting for debounce.
  String? _navigationQuery;
  ({String query, String title, String filePath}) _simpleResultContext = (
    query: '',
    title: '',
    filePath: '',
  );
  late final _simpleResults = PdfSearchResultList<SearchResult>(
    (match, id) => SearchResult(
      id: BigInt.from(id),
      title: _simpleResultContext.title,
      reference: '',
      text: PdfBookSearchView.matchLineSnippet(
        match,
        _simpleResultContext.query,
      ),
      segment: BigInt.from(match.pageNumber - 1),
      isPdf: true,
      filePath: _simpleResultContext.filePath,
      mergedCount: 1,
      merged: const [],
      textStatus: TextStatus.ok,
      continuesToNextLine: false,
    ),
  );

  List<SearchResult>? _groupedSource;
  final List<Object> _groupedItems = [];
  int _groupedCount = 0;
  int? _lastGroupedPage;

  /// מוצגת במקום "אין תוצאות" הגנרי: כשל מנוע/FFI או ספר שאינו באינדקס.
  String? _searchErrorMessage;
  String? _bookPath;
  bool _bookPathResolved = false;
  final Map<int, String> _pageTitles = <int, String>{};
  PdfPageReferenceLookup? _pageReferenceLookup;

  InBookSearchSettings _settings = const InBookSearchSettings();

  final _query = InBookSearchQueryState();

  // מסכת PDF מצורפת אינה מאונדקסת, וברירת מחדל שדורשת מנוע הייתה חוסמת בה.
  InBookSearchSettings get _paneDefaults => _isBundledTalmudPdf
      ? const InBookSearchSettings()
      : InBookSearchSettings.savedDefaults();

  Map<String, Map<String, bool>> get _searchOptions => _settings.searchOptions;
  Map<int, List<String>> get _alternativeWords => _settings.alternativeWords;
  Map<String, String> get _spacingValues => _settings.spacingValues;
  SearchMode get _searchMode => _settings.searchMode;
  int get _searchDistance => _settings.distance;
  SearchMatchPolicy get _matchPolicy => _settings.matchPolicy;

  Object _lastPdfHighlightSource = '';
  int _searchGeneration = 0;
  late final _engineSearch = InBookEngineSearchCancellation(
    widget.searchRepository,
  );
  int _navigationRequest = 0;

  /// הדור שעבורו כבר נבדק אם לספר יש טקסט — הסריקה מודיעה על כל עמוד,
  /// והבדיקה צריכה לרוץ פעם אחת בסיומה. הוא גם מונע נסיגה חוזרת: חיפוש
  /// הנסיגה אינו מקדם דור, ולכן אינו מפעיל נסיגה נוספת.
  int _textLayerCheckedGeneration = -1;

  /// האם התוצאות המוצגות הן של חיפוש הנסיגה בסדר המילים ההפוך.
  bool _simpleSearchReversed = false;

  /// התבנית שנבנתה מהמונחים שהמנוע מצא בפועל — לשימוש חוזר בלחיצה על תוצאה.
  Pattern? _lastAdvancedHighlightPattern;

  final _engineOrdinals =
      Expando<
        ({
          Pattern? pattern,
          int length,
          PdfEngineResultOrdinals<SearchResult> index,
        })
      >();
  final _pdfMatchSpans = Expando<String>();

  /// השאילתה שעבורה תוזמנה גלילה לעמוד הנוכחי בסיום חיפוש פשוט.
  /// בחיפוש פשוט התוצאות מגיעות אסינכרונית דרך ה-listener של pdfrx, ולכן
  /// אי אפשר לגלול ב-_searchTextUpdated. השדה נדלק שם וייושם בסיום החיפוש —
  /// רק אם השאילתה עדיין תואמת למה שהמשתמש מקליד, כדי למנוע גלילה על
  /// תוצאות מיושנות (race) של חיפוש קודם.
  String? _pendingSimpleSearchScrollFor;

  /// `/…/` also scans the pages: the engine's matcher runs on each text layer.
  bool get _isSimpleSearch =>
      _settings.isSimpleSearch ||
      UserRegexQuery.isValid(widget.searchController.text) ||
      (_isBundledTalmudPdf &&
          _matchPolicy.querySemantics == SearchQuerySemantics.smart);

  /// מסכת PDF מצורפת אינה מאונדקסת בכוונה, ולכן מסלול המנוע ריק בה תמיד.
  bool get _isBundledTalmudPdf =>
      widget.source.isOfficial &&
      DatabaseConstants.isTalmudBavliPdfExternalLibraryId(
        widget.externalLibraryId,
      );

  /// המפתח שבו רשומות מסמכי הספר באינדקס. לספר בעל מזהה חיצוני זה אינו
  /// נתיב הקובץ, ולכן השוואה ל-[pdfFilePath] הייתה משליכה את כל התוצאות.
  String get _indexedFilePath => BookIdentity.indexedPdfFilePath(
    externalLibraryId: widget.externalLibraryId,
    filePath: widget.pdfFilePath,
    source: widget.source,
    bookId: widget.bookId,
  );

  // The native key for an ordinary PDF is its path; two catalogue entries
  // can point to the same file. Their facets still distinguish those entries.
  bool get _needsCatalogueFacet =>
      widget.externalLibraryId?.isNotEmpty != true &&
      !(widget.source.isAttached && widget.bookId != null);

  /// החלפת מצב ההתאמה: הסריקה של pdfrx רצה מחדש עם התבנית המתאימה.
  void _toggleWholeWord() {
    setState(_query.toggleWholeWord);
    _syncSearchOptions(context.read<PdfBookBloc>());
    _searchTextUpdated();
  }

  int _getPdfPageNumber(SearchResult result) => result.segment.toInt() + 1;

  void _schedulePdfHighlight(Pattern? pattern) {
    final source = switch (pattern) {
      RegExp regExp => regExp.pattern,
      ProximityHighlightPattern proximity => proximity.key,
      ResultLinesHighlightPattern lines => lines.key,
      PdfWordHighlightPattern words => words,
      _ => '',
    };
    final searcher = widget.textSearcher;
    if (source == _lastPdfHighlightSource &&
        (searcher is! CenteredTextSearchSession ||
            searcher.isPageHighlighting ==
                (!_isSimpleSearch && pattern != null))) {
      return;
    }
    _lastPdfHighlightSource = source;
    if (!_isSimpleSearch && searcher is CenteredTextSearchSession) {
      searcher.startPageHighlights(
        pattern,
        query: widget.searchController.text,
      );
      return;
    }
    searcher.startTextSearch(
      pattern ?? '',
      goToFirstMatch: false,
      searchImmediately: true,
    );
  }

  int? _centerOnOpenTargetPage;

  void _centerOpenTargetMatch() {
    final page = _centerOnOpenTargetPage;
    _centerOnOpenTargetPage = null;
    if (page == null || _query.origin == InBookSearchOrigin.inBook) return;
    unawaited(_goToMatchOnPage(page, (_) => 0, onlyIfShown: true));
  }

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

  /// ההמתנה לסריקת עמוד של המעבר האחרון. מושלמת כשהמעבר כבר לא רלוונטי:
  /// dispose של pdfrx מנקה מאזינים בלי להודיע, וההמתנה הייתה נתקעת.
  Completer<void>? _pageScanWaiter;

  void _cancelPageScanWait() {
    final searcher = widget.textSearcher;
    if (searcher is CenteredTextSearchSession) {
      searcher.cancelSearchNavigation();
    }
    final waiter = _pageScanWaiter;
    _pageScanWaiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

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

  @override
  void initState() {
    super.initState();
    _settings = InBookSearchSettings(
      searchOptions: widget.initialSearchOptions,
      alternativeWords: widget.initialAlternativeWords,
      spacingValues: widget.initialSpacingValues,
      searchMode: widget.initialSearchMode,
      distance: widget.initialSearchDistance,
      matchPolicy:
          widget.initialSearchTemplate?.requestedPolicy ??
          widget.initialMatchPolicy,
      optionsForEveryWord: widget.initialSearchTemplate?.wordDefaults,
    );
    _query.open(widget.searchController.text, widget.initialSearchOrigin);
    _centerOnOpenTargetPage = widget.takeCenterMatchPage?.call();
    if (!_isBundledTalmudPdf &&
        searchableInBookQuery(widget.searchController.text) == null) {
      _settings = InBookSearchSettings.savedDefaults();
      _syncSearchOptions(context.read<PdfBookBloc>());
    }
    // התצורה הממתינה כבר משוקפת בערכי האתחול; אין להחילה שוב.
    widget.incomingSearchConfiguration?.value = null;
    widget.incomingSearchConfiguration?.addListener(
      _onIncomingSearchConfiguration,
    );
    widget.textSearcher.addListener(_onTextSearcherMatchesChanged);
    widget.searchController.addListener(_onNavigationQueryChanged);
    // Keep the loading state until the first engine query is dispatched.
    _isSearching =
        !_isSimpleSearch &&
        searchableInBookQuery(widget.searchController.text) != null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _initializeBookPath();
    });
  }

  @override
  void didUpdateWidget(covariant PdfBookSearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchController != widget.searchController) {
      oldWidget.searchController.removeListener(_onNavigationQueryChanged);
      widget.searchController.addListener(_onNavigationQueryChanged);
    }
    final searcherChanged = !identical(
      oldWidget.textSearcher,
      widget.textSearcher,
    );
    if (!identical(oldWidget.outline, widget.outline) ||
        oldWidget.bookTitle != widget.bookTitle ||
        searcherChanged) {
      _pageTitles.clear();
      _pageReferenceLookup = null;
    }
    if (!searcherChanged) {
      if (oldWidget.bookTitle != widget.bookTitle ||
          oldWidget.pdfFilePath != widget.pdfFilePath) {
        _cancelPageScanWait();
        final showingSimpleResults = identical(_searchResults, _simpleResults);
        _simpleResults.reset();
        if (showingSimpleResults) _updateSimpleResults();
      }
      return;
    }
    if (oldWidget.textSearcher case final CenteredTextSearchSession old) {
      old.cancelSearchNavigation();
    }
    oldWidget.textSearcher.removeListener(_onTextSearcherMatchesChanged);
    widget.textSearcher.addListener(_onTextSearcherMatchesChanged);
    _searchGeneration++;
    _engineSearch.cancel();
    _centerOnOpenTargetPage = null;
    _cancelPageScanWait();
    _lastPdfHighlightSource = '';
    _lastAdvancedHighlightPattern = null;
    _navigationQuery = null;
    _simpleResults.reset();
    _searchResults = [];
    _resultsTruncated = false;
    _isSearching = false;
    _searchErrorMessage = null;
    _pendingSimpleSearchScrollFor = null;
    if (searchableInBookQuery(widget.searchController.text) != null) {
      final generation = _searchGeneration;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchGeneration == generation) {
          unawaited(_searchTextUpdated());
        }
      });
    }
  }

  /// מחילה קונפיגורציית חיפוש שהגיעה מפתיחת תוצאה בספר שכבר פתוח.
  void _onIncomingSearchConfiguration() {
    final notifier = widget.incomingSearchConfiguration;
    final configuration = notifier?.value;
    if (configuration == null) return;
    // הריקון מונע מהטאב לכתוב את השאילתה במסלול נפרד עם תצורה ישנה.
    notifier!.value = null;
    if (!mounted) return;

    _query.open(configuration.searchText, configuration.searchOrigin);
    _centerOnOpenTargetPage = widget.takeCenterMatchPage?.call();
    _applySearchConfiguration(
      query: configuration.searchText,
      settings: InBookSearchSettings(
        searchOptions: configuration.searchOptions,
        alternativeWords: configuration.alternativeWords,
        spacingValues: configuration.spacingValues,
        searchMode: configuration.searchMode,
        distance: configuration.searchDistance,
        matchPolicy:
            configuration.searchTemplate?.requestedPolicy ??
            configuration.matchPolicy,
        optionsForEveryWord: configuration.searchTemplate?.wordDefaults,
      ),
      pdfBookBloc: context.read<PdfBookBloc>(),
    );
  }

  Future<void> _initializeBookPath() async {
    final title = widget.bookTitle?.trim();
    if (title != null && title.isNotEmpty && _needsCatalogueFacet) {
      try {
        await _resolveBookPath(title);
      } catch (e, st) {
        debugPrint('[PdfSearch] resolving the book path failed: $e\n$st');
      }
      if (!mounted) return;
    }
    _bookPathResolved = true;

    if (widget.searchController.text.isNotEmpty) {
      _searchTextUpdated();
    }
  }

  Future<void> _resolveBookPath(String title) async {
    final topics = await BookFacet.resolveTopics(
      title: title,
      initialTopics: widget.bookTopics ?? '',
      type: PdfBook,
      categoryPath: widget.bookCategoryPath,
      externalLibraryId: widget.externalLibraryId,
      bookId: widget.bookId,
      source: widget.source,
      fileType: 'pdf',
      filePath: widget.pdfFilePath,
    );

    if (!mounted) return;

    _bookPath = BookFacet.buildFacetPath(
      title: title,
      topics: topics,
      bookId: widget.bookId,
      source: widget.source,
      externalLibraryId: widget.externalLibraryId,
      categoryPath: widget.bookCategoryPath,
      fileType: 'pdf',
      filePath: widget.pdfFilePath,
    );
  }

  void _updateSimpleResults() {
    _simpleResultContext = (
      query: _simpleSearchQuery,
      title: widget.bookTitle ?? '',
      filePath: widget.pdfFilePath ?? '',
    );
    _simpleResults.update(
      widget.textSearcher.matches,
      generation: _searchGeneration,
    );
    _searchResults = _simpleResults;
  }

  bool get _simpleSearchComplete =>
      !widget.textSearcher.isSearching &&
      widget.textSearcher.searchError == null &&
      widget.textSearcher.searchProgress == 1;

  bool get _canCheckSimpleSearch =>
      _isSimpleSearch &&
      _simpleSearchComplete &&
      widget.textSearcher.isActive &&
      _simpleSearchQuery == widget.searchController.text;

  String? get _resultErrorMessage {
    if (!_isSimpleSearch) return _searchErrorMessage;
    final searcher = widget.textSearcher;
    if (_simpleSearchQuery == widget.searchController.text &&
        searcher.searchError != null) {
      return LibraryMessages.searchError;
    }
    return _searchErrorMessage ??
        (searcher.searchProgress != null && !_simpleSearchComplete
            ? PdfMessages.searchIncomplete
            : null);
  }

  void _onTextSearcherMatchesChanged() {
    final searcher = widget.textSearcher;
    if (searcher is CenteredTextSearchSession && searcher.isPageHighlighting) {
      return;
    }
    if (_isSimpleSearch) {
      if (mounted) {
        setState(() {
          _updateSimpleResults();
          _isSearching = widget.textSearcher.isSearching;
        });
        _revealCurrentMatch();
        // עצירה או השהיה אינן סיום סריקה, ושאילתה ישנה אינה מגלילה תוצאות.
        final pendingQuery = _pendingSimpleSearchScrollFor;
        if (pendingQuery != null &&
            _canCheckSimpleSearch &&
            _searchResults.isNotEmpty) {
          var controllerQuery = widget.searchController.text.trim();
          if (utils.hasNikud(controllerQuery)) {
            controllerQuery = utils.removeVolwels(controllerQuery);
          }
          if (pendingQuery == controllerQuery) {
            _pendingSimpleSearchScrollFor = null;
            _scheduleScrollToCurrentPage();
          }
        }

        if (_canCheckSimpleSearch &&
            _searchResults.isEmpty &&
            _searchErrorMessage == null &&
            _textLayerCheckedGeneration != _searchGeneration &&
            searchableInBookQuery(widget.searchController.text) != null) {
          _textLayerCheckedGeneration = _searchGeneration;
          unawaited(_onEmptySimpleSearch(_searchGeneration));
        }
      }
    }
  }

  /// התוצאה שהניווט עומד עליה; רק בחיפוש הפשוט כל תוצאה היא התאמה.
  SearchResult? get _currentMatchResult {
    if (!_isSimpleSearch || !identical(_searchResults, _simpleResults)) {
      return null;
    }
    final index = widget.textSearcher.currentIndex;
    return index == null || index >= _simpleResults.length
        ? null
        : _simpleResults[index];
  }

  void _revealCurrentMatch() {
    final match = _currentMatchResult;
    if (identical(match, _revealedMatch)) return;
    _revealedMatch = match;
    if (match == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_resultsScrollController.isAttached ||
          !identical(match, _currentMatchResult)) {
        return;
      }
      final pageHeader = _simpleResults.visualIndexForPage(
        _getPdfPageNumber(match),
      );
      final items = _simpleResults.groupedItems;
      var row = pageHeader + 1;
      while (row < items.length && !identical(items[row], match)) {
        row++;
      }
      if (row >= items.length ||
          _resultsPositions.itemPositions.value.any(
            (position) =>
                position.index == row &&
                position.itemLeadingEdge >= 0 &&
                position.itemTrailingEdge <= 1,
          )) {
        return;
      }
      _resultsScrollController.jumpTo(index: row, alignment: 0.4);
    });
  }

  /// בסריקה מלאה וריקה מנסים סדר מילים הפוך רק אם יש שכבת טקסט.
  Future<void> _onEmptySimpleSearch(int generation) async {
    final searcher = widget.textSearcher;
    final session = searcher.searchSession;
    bool isCurrent() =>
        mounted &&
        generation == _searchGeneration &&
        identical(searcher, widget.textSearcher) &&
        session == searcher.searchSession &&
        _canCheckSimpleSearch;
    var hasText = false;
    try {
      hasText = await _checkTextLayer(isCurrent);
    } catch (_) {
      if (isCurrent()) {
        setState(() => _searchErrorMessage = LibraryMessages.searchError);
      }
    }
    if (!isCurrent()) {
      if (mounted &&
          generation == _searchGeneration &&
          _textLayerCheckedGeneration == generation &&
          identical(searcher, widget.textSearcher)) {
        _textLayerCheckedGeneration = -1;
        if (_canCheckSimpleSearch) _onTextSearcherMatchesChanged();
      }
      return;
    }
    if (hasText) _startReversedOrderSearch();
  }

  /// חיפוש חוזר בסדר המילים ההפוך. שכבת הטקסט של חלק מהספרים הסרוקים
  /// שומרת כל שורה בסדר ויזואלי, ושם הסדר התקין מחזיר תמיד אפס.
  void _startReversedOrderSearch() {
    final query = searchableInBookQuery(widget.searchController.text);
    if (query == null || UserRegexQuery.isValid(query)) return;
    final reversed = PdfBookSearchView.buildSimpleSearchPattern(
      query,
      wholeWord: _query.wholeWord,
      reversed: true,
    );
    if (reversed == null) return;

    _simpleSearchReversed = true;
    _lastPdfHighlightSource = reversed.source;
    widget.textSearcher.startTextSearch(
      reversed.regExp,
      goToFirstMatch: false,
      searchImmediately: true,
      startPageNumber: widget.textSearcher.controller?.pageNumber,
    );
  }

  /// בודקת אם לספר בכלל יש טקסט לחפש בו, כדי שספר סרוק לא יציג
  /// "אין תוצאות" מטעה על מילה שרואים על העמוד. מחזירה אם יש טקסט שמיש.
  Future<bool> _checkTextLayer(bool Function() isCurrent) async {
    final pdfState = context.read<PdfBookBloc>().state;
    final pages = PdfBookSearchView.textLayerProbePages(
      currentPage: pdfState is PdfBookLoaded ? _currentPage(pdfState) : 1,
      totalPages: pdfState is PdfBookLoaded ? pdfState.totalPages : 1,
    );

    var hasLoadedText = false;
    for (final page in pages) {
      if (!isCurrent()) return false;
      final pageText = await widget.textSearcher.loadText(pageNumber: page);
      if (!isCurrent()) return false;
      if (pageText == null) continue;
      hasLoadedText = true;
      if (PdfBookSearchView.hasSearchableText([pageText.fullText])) return true;
    }

    // בלי טקסט כלל אי אפשר להכריע (המסמך עדיין לא נטען) — נשארים ב"אין תוצאות".
    if (!hasLoadedText) return false;
    setState(() => _searchErrorMessage = PdfMessages.noTextLayer);
    return false;
  }

  /// הקודמת/הבאה, ועצירה בזמן סריקה — רק בחיפוש הפשוט, שבו כל תוצאה היא התאמה.
  Widget? _buildResultToolbar() {
    if (!_isSimpleSearch) return null;
    final searcher = widget.textSearcher;
    final isScanning = _isSearching;
    if (_searchResults.isEmpty && !isScanning) return null;
    final current = searcher.currentIndex;
    final hasResults = _searchResults.isNotEmpty;
    final canWaitForResults =
        searcher is CenteredTextSearchSession && isScanning;
    return SearchResultNavigator(
      previousTooltip: 'התוצאה הקודמת',
      nextTooltip: 'התוצאה הבאה',
      onStop: isScanning ? searcher.stopTextSearch : null,
      onPrevious:
          canWaitForResults || (hasResults && (current == null || current > 0))
          ? () => navigateSearchMatch(forward: false)
          : null,
      onNext:
          canWaitForResults ||
              (hasResults &&
                  (current == null || current < _searchResults.length - 1))
          ? () => navigateSearchMatch(forward: true)
          : null,
    );
  }

  String? _resultCountString() {
    if (_searchResults.isEmpty) return null;
    final partial = _isSimpleSearch && !_simpleSearchComplete;
    final current = widget.textSearcher.currentIndex;
    if (_isSimpleSearch && current != null && current < _searchResults.length) {
      return partial
          ? PdfMessages.currentPartialSearchResult(
              current + 1,
              _searchResults.length,
            )
          : 'תוצאה ${current + 1} מתוך ${_searchResults.length}';
    }
    if (partial) {
      return PdfMessages.partialSearchResultCount(_searchResults.length);
    }
    if (_resultsTruncated) {
      return 'מוצגות ${_searchResults.length} התוצאות הראשונות';
    }
    return 'נמצאו ${_searchResults.length} תוצאות';
  }

  int _beginResultNavigation() {
    _centerOnOpenTargetPage = null;
    _cancelPageScanWait();
    return ++_navigationRequest;
  }

  void _onNavigationQueryChanged() {
    if (_navigationQuery != widget.searchController.text) _cancelPageScanWait();
  }

  void _submitSearch() => navigateSearchMatch(forward: true);

  void navigateSearchMatch({required bool forward}) {
    final query = widget.searchController.text;
    final searcher = widget.textSearcher;
    if (_navigationQuery != query ||
        searchableInBookQuery(query) == null ||
        !searcher.isActive) {
      return;
    }
    _beginResultNavigation();
    if (searcher is CenteredTextSearchSession) {
      searcher.navigateSearchMatch(
        forward: forward,
        beforeNavigate: widget.onNavigationStarted,
      );
      return;
    }
    final currentPage = searcher.controller?.pageNumber;
    if (searcher.currentIndex == null && currentPage != null) {
      final start = CenteredTextSearchSession.navigationStartIndex(
        searcher.matches,
        currentPage: currentPage,
        forward: forward,
      );
      if (start == null) return;
      widget.onNavigationStarted?.call(searcher.matches[start].pageNumber);
      unawaited(searcher.goToMatchOfIndex(start));
      return;
    }
    final index = forward
        ? (searcher.currentIndex ?? -1) + 1
        : (searcher.currentIndex ?? searcher.matches.length) - 1;
    if (index < 0 || index >= searcher.matches.length) return;
    widget.onNavigationStarted?.call(searcher.matches[index].pageNumber);
    unawaited(forward ? searcher.goToNextMatch() : searcher.goToPrevMatch());
  }

  /// currentPageNumber ב-state נקבע בפתיחה בלבד; העמוד המוצג בפועל נמצא בקונטרולר.
  int _currentPage(PdfBookLoaded state) =>
      widget.textSearcher.controller?.pageNumber ?? state.currentPageNumber;

  void _scheduleScrollToCurrentPage() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final pdfState = context.read<PdfBookBloc>().state;
      if (pdfState is! PdfBookLoaded) return;

      if (_searchResults.isEmpty) return;
      final currentPage = _currentPage(pdfState);
      final visualIdx = identical(_searchResults, _simpleResults)
          ? _simpleResults.visualIndexForPage(currentPage)
          : PdfBookSearchView.computeTargetVisualIndexForTesting(
              resultsPageNumbersSorted: _searchResults
                  .map(_getPdfPageNumber)
                  .toList(),
              currentPage: currentPage,
            );

      if (!_resultsScrollController.isAttached) return;
      _resultsScrollController.jumpTo(index: visualIdx, alignment: 0.0);
    });
  }

  @override
  void dispose() {
    widget.incomingSearchConfiguration?.removeListener(
      _onIncomingSearchConfiguration,
    );
    widget.searchController.removeListener(_onNavigationQueryChanged);
    widget.textSearcher.removeListener(_onTextSearcherMatchesChanged);
    _cancelPageScanWait();
    _engineSearch.cancel();
    super.dispose();
  }

  /// מחיל את הפרמטרים שחזרו מדיאלוג החיפוש המתקדם ומריץ חיפוש מחדש.
  ///
  /// חוזרים למסלול החיפוש הפשוט כשכל הפרמטרים ריקים והמצב מדויק.
  void applySearchDialogResult(
    SearchDialogResult result,
    PdfBookBloc pdfBookBloc,
  ) {
    _query.open(result.query, InBookSearchOrigin.inBook);
    _applySearchConfiguration(
      query: result.query,
      settings: InBookSearchSettings.fromDialogResult(result),
      pdfBookBloc: pdfBookBloc,
    );
  }

  /// מחילה את התצורה לפני השאילתה ומריצה חיפוש אחד בלבד.
  void _applySearchConfiguration({
    required String query,
    required InBookSearchSettings settings,
    required PdfBookBloc pdfBookBloc,
  }) {
    final searcher = widget.textSearcher;
    if (searcher is CenteredTextSearchSession) {
      searcher.discardPageHighlightSelection();
    }
    setState(() {
      _settings = settings.forQuery(searchableInBookQuery(query) ?? '');
    });
    _syncSearchOptions(pdfBookBloc);

    // שינוי תוכניתי של ה-controller אינו מפעיל את onChanged של השדה, ולכן
    // החיפוש מורץ כאן ישירות.
    syncSearchControllerQuery(widget.searchController, query);
    _searchTextUpdated();
  }

  void _syncSearchOptions(PdfBookBloc pdfBookBloc) {
    pdfBookBloc.add(
      UpdateSearchOptions(
        searchOptions: _searchOptions,
        alternativeWords: _alternativeWords,
        spacingValues: _spacingValues,
        searchMode: _searchMode,
        searchDistance: _searchDistance,
        matchPolicy: _matchPolicy,
        searchOrigin: _query.origin,
        searchTemplate: _settings.template,
      ),
    );
  }

  Future<void> _searchTextUpdated() async {
    // כל שינוי בשאילתה/במצב החיפוש מבטל תוצאות אסינכרוניות ישנות. בלי מזהה
    // דור, חיפוש איטי קודם יכול להסתיים אחרי החדש ולדרוס תוצאות והדגשות.
    final generation = ++_searchGeneration;
    final rawQuery = widget.searchController.text;
    _navigationQuery = null;
    _engineSearch.cancel();
    _cancelPageScanWait();
    _resultsTruncated = false;
    // הדגל שייך לדור הקודם: כל מסלול יוצא מכאן בסדר השאילתה, והנסיגה
    // תדליק אותו מחדש אם תרוץ.
    _simpleSearchReversed = false;
    final searchable = searchableInBookQuery(rawQuery);
    _settings = _settings.forQuery(searchable ?? '');
    if (searchable == null || !_isSimpleSearch) _simpleResults.reset();
    if (_settings.optionsForEveryWord != null) {
      _syncSearchOptions(context.read<PdfBookBloc>());
    }
    final searcher = widget.textSearcher;
    if (searcher is CenteredTextSearchSession && !_isSimpleSearch) {
      searcher.startPageHighlights(null, query: widget.searchController.text);
    }

    // בלי ההודעה הזו מסלול המנוע במסכת PDF מצורפת מציג "אין תוצאות" גנרי.
    if (searchable != null && !_isSimpleSearch && _isBundledTalmudPdf) {
      _pendingSimpleSearchScrollFor = null;
      _lastAdvancedHighlightPattern = null;
      _schedulePdfHighlight(null);
      if (mounted) {
        setState(() {
          _searchResults = [];
          _isSearching = false;
          _searchErrorMessage =
              PdfMessages.advancedSearchUnavailableInTalmudPdf;
        });
      }
      return;
    }

    if (searchable != null &&
        !_isSimpleSearch &&
        (widget.bookTitle?.trim().isNotEmpty != true ||
            (_needsCatalogueFacet && _bookPath == null))) {
      // _initializeBookPath runs the search again once the path is resolved.
      _pendingSimpleSearchScrollFor = null;
      _lastAdvancedHighlightPattern = null;
      _schedulePdfHighlight(null);
      if (mounted) {
        setState(() {
          _searchResults = [];
          _isSearching = !_bookPathResolved;
          _searchErrorMessage = _bookPathResolved
              ? LibraryMessages.searchError
              : null;
        });
      }
      return;
    }

    if (searchable == null) {
      // איפוס גלילה ממתינה כדי שתוצאות מיושנות לא יגרמו לקפיצה אחרי
      // ניקוי השדה.
      _pendingSimpleSearchScrollFor = null;
      if (mounted) {
        setState(() {
          _searchResults = [];
          _isSearching = false;
          _searchErrorMessage = null;
        });
      }
      _lastAdvancedHighlightPattern = null;
      if (_isSimpleSearch) {
        widget.textSearcher.startTextSearch('', goToFirstMatch: false);
      } else {
        _schedulePdfHighlight(null);
      }
      return;
    }

    final query = searchable;

    // איפוס השגיאה לפני פיצול המסלול — במסלול הפשוט התוצאות מגיעות
    // אסינכרונית, ובלי האיפוס כאן שגיאת מנוע קודמת נשארת מוצגת.
    if (mounted) {
      setState(() {
        _searchErrorMessage = null;
        if (!_isSimpleSearch) _isSearching = true;
      });
    }

    if (_isSimpleSearch) {
      _simpleSearchQuery = rawQuery;
      _pendingSimpleSearchScrollFor = query;
      final userRegex = PdfUserRegexPattern.tryParse(query);
      // תבנית סובלנית-ניקוד מהמנוע, כדי שגם PDF ששכבת הטקסט שלו מנוקדת יודגש.
      final literal = userRegex != null
          ? null
          : PdfBookSearchView.buildSimpleSearchPattern(
              // כמו הדגשת התוצאות: רווח בקצה השדה מעגן התאמה חלקית לגבול מילה.
              widget.searchController.text,
              wholeWord: _query.wholeWord,
            );
      _lastPdfHighlightSource = literal?.source ?? query;
      // שדה החיפוש כבר ממתין להפסקת ההקלדה; השהיית pdfrx הייתה מוסיפה עוד 500ms.
      widget.textSearcher.startTextSearch(
        userRegex ?? literal?.regExp ?? query,
        goToFirstMatch: false,
        searchImmediately: true,
        startPageNumber: widget.textSearcher.controller?.pageNumber,
      );
      _navigationQuery = rawQuery;
      _centerOpenTargetMatch();
      return;
    }

    try {
      final requestId = _engineSearch.next();
      final indexedFilePath = _indexedFilePath;
      final rawResults = await searchBookWithEngine(
        widget.searchRepository,
        query: query,
        bookPath: _bookPath,
        // A PDF without a stable key still uses the older facet-prefix search.
        limit: indexedFilePath.isEmpty ? 5000 : kInBookEngineFetchLimit,
        bookRange: indexedFilePath.isEmpty
            ? null
            : BookLineRange(filePath: indexedFilePath, start: 0),
        settings: _settings,
        cancelRequestId: requestId,
      );

      final sorted =
          rawResults
              .where((r) {
                if (!r.isPdf) return false;
                if (indexedFilePath.isEmpty) return true;
                return r.filePath == indexedFilePath;
              })
              .toList(growable: true)
            ..sort((a, b) {
              final sa = a.segment.toInt();
              final sb = b.segment.toInt();
              if (sa != sb) return sa.compareTo(sb);
              return a.reference.compareTo(b.reference);
            });
      final (shown: results, :truncated) = limitInBookResults(sorted);

      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchResults = results;
        _resultsTruncated = truncated;
        _isSearching = false;
        if (results.isEmpty) {
          _searchErrorMessage = PdfBookSearchView.missingFromIndexNotice(
            indexedFilePath: _indexedFilePath,
            indexInitialized: TantivyDataProvider.instance.isInitialized.value,
            indexedFilePaths: TantivyDataProvider.instance.indexedFilePaths,
            excludedByIndexMode:
                widget.source.isUser &&
                !IndexUpdateMode.readStored().indexesPersonalBooks,
            pdfIndexingOff: !readIndexPdfBooksSetting(),
          );
        }
      });
      final indexPattern = results.isEmpty
          ? null
          : await _preparePageWordHighlights(query, requestId);
      if (!mounted || generation != _searchGeneration) return;
      _updateAdvancedHighlight(results, query, indexPattern: indexPattern);
      _navigationQuery = rawQuery;
      _centerOpenTargetMatch();
      _scheduleScrollToCurrentPage();
    } catch (e, st) {
      debugPrint('[PdfSearch] search failed for "$query": $e\n$st');
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchResults = [];
        _isSearching = false;
        _searchErrorMessage = LibraryMessages.searchError;
      });
      _updateAdvancedHighlight(const [], query);
      UiSnack.showError(LibraryMessages.searchError);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    context.select((LibraryBloc? bloc) => bloc?.state.loadedLibrary);
    final List<Object> items;
    if (identical(_searchResults, _simpleResults)) {
      items = _simpleResults.groupedItems;
    } else {
      if (!identical(_groupedSource, _searchResults)) {
        _groupedSource = _searchResults;
        _groupedItems.clear();
        _groupedCount = 0;
        _lastGroupedPage = null;
      }
      for (var i = _groupedCount; i < _searchResults.length; i++) {
        final result = _searchResults[i];
        final page = _getPdfPageNumber(result);
        if (page != _lastGroupedPage) {
          _groupedItems.add(page);
          _lastGroupedPage = page;
        }
        _groupedItems.add(result);
      }
      _groupedCount = _searchResults.length;
      items = _groupedItems;
    }

    final currentMatch = _currentMatchResult;
    final browsesMatches = _isSimpleSearch && _searchResults.isNotEmpty;
    return SearchPaneBase(
      searchController: widget.searchController,
      searchFieldExtraActions: PluginSearchFieldExtraActions(
        PluginSearchField.inBook,
        place: switch (context.read<PdfBookBloc>().state) {
          PdfBookInitial(:final book) ||
          PdfBookLoading(:final book) ||
          PdfBookError(:final book) ||
          PdfBookLoaded(:final book) => pluginFilterBookOf(book),
        },
      ),
      focusNode: widget.focusNode,
      onSubmitted: _submitSearch,
      onArrowDown: browsesMatches
          ? () => navigateSearchMatch(forward: true)
          : null,
      onArrowUp: browsesMatches
          ? () => navigateSearchMatch(forward: false)
          : null,
      progressWidget: _isSearching
          ? LinearProgressIndicator(
              minHeight: 4,
              // המנוע אינו מדווח התקדמות; החיפוש הפשוט עובר עמוד-עמוד.
              value: _isSimpleSearch
                  ? widget.textSearcher.searchProgress
                  : null,
            )
          : null,
      resultCountString: _resultCountString(),
      resultToolbar: _buildResultToolbar(),
      resultsWidget: NavTreeFocusGroup(
        child: ScrollablePositionedList.builder(
          itemScrollController: _resultsScrollController,
          itemPositionsListener: _resultsPositions,
          padding: kNavTreeListPadding,
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            // הקבוצה נפתחת אחרי כותרת עמוד ונסגרת לפני הכותרת הבאה.
            final isGroupStart = index == 0 || items[index - 1] is int;
            final isGroupEnd =
                index == items.length - 1 || items[index + 1] is int;

            if (item is int) {
              final reference = _pageTitles.putIfAbsent(item, () {
                final lookup = _pageReferenceLookup ??= PdfPageReferenceLookup(
                  widget.outline,
                  widget.bookTitle,
                );
                return lookup.referenceAt(item);
              });
              final text = reference.isEmpty ? 'עמוד $item' : reference;
              return BlocBuilder<SettingsBloc, SettingsState>(
                builder: (context, settingsState) {
                  return NavTreeHeader(
                    title: withHolyNamesSetting(text, settingsState),
                  );
                },
              );
            }

            final result = item as SearchResult;
            return NavTreeGroupCard(
              isGroupStart: isGroupStart,
              isGroupEnd: isGroupEnd,
              child: SearchResultTile(
                key: ValueKey(
                  '${result.segment}_${result.id}_${result.text.hashCode}',
                ),
                result: result,
                isSelected: identical(result, currentMatch),
                onTap: () async {
                  final request = _beginResultNavigation();
                  final generation = _searchGeneration;
                  final searcher = widget.textSearcher;
                  final pageNumber = _getPdfPageNumber(result);
                  final matchIndex = _isSimpleSearch
                      ? _simpleResults.matchIndexOf(result, searcher.matches)
                      : null;
                  if (_isSimpleSearch && matchIndex == null) return;
                  if (matchIndex != null) {
                    // גלילה למקום ההתאמה בעמוד וסימונה כהתאמה הנוכחית.
                    widget.onNavigationStarted?.call(pageNumber);
                    await widget.textSearcher.goToMatchOfIndex(matchIndex);
                  } else {
                    final navigated = _isSimpleSearch
                        ? false
                        : await _goToEngineResultMatch(result, pageNumber);
                    if (navigated == null) return;
                    if (!navigated) {
                      await _revealResultPage(pageNumber);
                    }
                  }

                  if (!mounted ||
                      generation != _searchGeneration ||
                      request != _navigationRequest ||
                      !identical(searcher, widget.textSearcher)) {
                    return;
                  }
                  _schedulePdfHighlight(
                    _isSimpleSearch
                        ? PdfBookSearchView.buildSimpleSearchPattern(
                            widget.searchController.text,
                            wholeWord: _query.wholeWord,
                            reversed: _simpleSearchReversed,
                          )?.regExp
                        : _lastAdvancedHighlightPattern,
                  );
                  widget.onSearchResultNavigated?.call();
                },
                query: widget.searchController.text,
                isSimpleSearch: _isSimpleSearch,
                wholeWord: _query.wholeWord,
              ),
            );
          },
        ),
      ),
      isNoResults:
          searchableInBookQuery(widget.searchController.text) != null &&
          _searchResults.isEmpty &&
          !_isSearching,
      errorMessage: _resultErrorMessage,
      onSearchTextChanged: (_) {
        // value מה-debounce עשוי להקדים שאילתה חיצונית שכבר נכתבה לשדה.
        final query = searchableInBookQuery(widget.searchController.text);
        if (_query.dropCarriedIfEdited(query)) {
          _settings = _paneDefaults;
          _syncSearchOptions(context.read<PdfBookBloc>());
        }
        _searchTextUpdated();
      },
      resetSearchCallback: () {
        _simpleResults.reset();
        _pendingSimpleSearchScrollFor = null;
        _lastAdvancedHighlightPattern = null;
        setState(() {
          _searchResults = [];
          _resultsTruncated = false;
          _searchErrorMessage = null;
          _query.dropCarried();
          _settings = _paneDefaults;
        });
        final searcher = widget.textSearcher;
        if (searcher is CenteredTextSearchSession) {
          searcher.discardPageHighlightSelection();
        }
        _syncSearchOptions(context.read<PdfBookBloc>());
        _schedulePdfHighlight(null);
      },
      searchFieldActions: [
        if (_isSimpleSearch)
          wholeWordSearchAction(
            context: context,
            wholeWord: _query.wholeWord,
            onToggle: _toggleWholeWord,
          ),
      ],
      hintText: 'חפש כאן...',
      onAdvancedSearch: () async {
        final pdfBookBloc = context.read<PdfBookBloc>();
        final result = await showInBookAdvancedSearchDialog(
          context,
          bookTitle: widget.bookTitle,
          book: switch (pdfBookBloc.state) {
            PdfBookLoaded(:final book) => book,
            _ => null,
          },
          query: widget.searchController.text,
          settings: _settings,
        );

        if (!mounted || result == null) {
          return;
        }

        applySearchDialogResult(result, pdfBookBloc);
      },
    );
  }
}

class SearchResultTile extends StatelessWidget {
  const SearchResultTile({
    required this.result,
    required this.onTap,
    required this.query,
    required this.isSimpleSearch,
    required this.wholeWord,
    this.isSelected = false,
    super.key,
  });

  final SearchResult result;

  /// ההתאמה שהמציג עומד עליה.
  final bool isSelected;
  final void Function() onTap;
  final String query;
  final bool isSimpleSearch;
  final bool wholeWord;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settingsState) {
        final text = _createHighlightedText(
          result.text,
          query,
          isSimpleSearch,
          settingsState,
          context,
        );

        return NavTreeContentRow(
          isSelected: isSelected,
          onTap: onTap,
          child: text,
        );
      },
    );
  }

  Widget _createHighlightedText(
    String text,
    String query,
    bool isSimpleSearch,
    SettingsState settingsState,
    BuildContext context,
  ) {
    final style = InBookSnippetStyle(context, settingsState);
    final defaultStyle = style.text;
    final html = withHolyNamesSetting(text, settingsState);

    if (query.isEmpty) {
      final plain = utils.stripHtmlIfNeeded(html);
      return Text(plain, style: AppFonts.taamimSafeStyle(defaultStyle, plain));
    }

    final highlightStyle = style.highlight;

    if (isSimpleSearch) {
      final spans = SnippetBuilder.highlightLiteral(
        plainText: utils.stripHtmlIfNeeded(html),
        query: query,
        defaultStyle: defaultStyle,
        highlightStyle: highlightStyle,
        wholeWord: wholeWord,
      );

      return Text.rich(
        TextSpan(
          children: spans,
          style: defaultStyle,
        ),
      );
    }

    // המנוע מחזיר את ההתאמות מסומנות בתגי הדגשה בתוך ה-HTML.
    final spans = SnippetBuilder.fromHighlightedHtml(
      html: html,
      defaultStyle: defaultStyle,
      highlightStyle: highlightStyle,
    );

    return Text.rich(
      TextSpan(
        children: spans,
        style: defaultStyle,
      ),
    );
  }
}
