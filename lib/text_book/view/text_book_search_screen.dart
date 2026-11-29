import 'dart:async';

import 'package:otzaria/plugins/view/plugin_search_field_actions.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/search/view/in_book_snippet_style.dart';
import 'package:otzaria/search/in_book_search_settings.dart';

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/search_results.dart';
import 'package:otzaria/text_book/view/search_title_range_dialog.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/navigation/search_pane_base.dart';
import 'package:otzaria/search/view/whole_word_search_action.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/in_book_range_search.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/utils/index_freshness_warner.dart';
import 'package:otzaria/search/utils/result_text_status.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/search/book_facet.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:otzaria/search/view/in_book_advanced_search_dialog.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/search/utils/search_query_sync.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/utils/text/ref_helper.dart' show tocSectionAt;
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

class _GroupedResultItem {
  final String? header;
  final TextSearchResult? result;
  final int? resultListIndex;
  final int? lastResultListIndex;
  const _GroupedResultItem.header(this.header)
    : result = null,
      resultListIndex = null,
      lastResultListIndex = null;
  const _GroupedResultItem.result(
    this.result,
    this.resultListIndex,
    this.lastResultListIndex,
  ) : header = null;
  bool get isHeader => header != null;
}

class TextBookSearchView extends StatefulWidget {
  /// טוען את תוכן הספר המלא (שורות) לפי דרישה — רק כשחיפוש פשוט רץ בפועל.
  /// כך החיפוש אינו תלוי ב-state.content, שיכול להיות חלקי או משוחרר.
  final Future<List<String>> Function() contentLoader;
  final LineScrollController lines;
  final FocusNode focusNode;

  /// נקרא אחרי מעבר לתוצאה; ההורה סוגר את החלונית רק כשהיא מכסה את התוכן.
  final void Function() closeLeftPaneCallback;
  final String initialQuery;
  final Object? initialQuerySource;
  final Map<String, Map<String, bool>> initialSearchOptions;
  final Map<int, List<String>> initialAlternativeWords;
  final Map<String, String> initialSpacingValues;
  final SearchMode initialSearchMode;
  final int initialSearchDistance;
  final SearchMatchPolicy initialMatchPolicy;
  final InBookSearchOrigin initialSearchOrigin;
  final InBookSearchTemplate? initialSearchTemplate;
  final Future<List<TextSearchResult>> Function(
    List<String> content,
    String query,
  )?
  simpleSearchRunner;

  /// מנוע החיפוש שמריץ את מסלול החיפוש המורכב. מוזרק בבדיקות בלבד.
  final SearchRepository searchRepository;

  const TextBookSearchView({
    super.key,
    required this.contentLoader,
    required this.lines,
    required this.focusNode,
    required this.closeLeftPaneCallback,
    required this.initialQuery,
    this.initialQuerySource,
    this.initialSearchOptions = const {},
    this.initialAlternativeWords = const {},
    this.initialSpacingValues = const {},
    this.initialSearchMode = SearchMode.exact,
    this.initialSearchDistance = 0,
    this.initialMatchPolicy = SearchMatchPolicy.standard,
    this.initialSearchOrigin = InBookSearchOrigin.inBook,
    this.initialSearchTemplate,
    this.simpleSearchRunner,
    this.searchRepository = const SearchRepository(),
  });

  @override
  TextBookSearchViewState createState() => TextBookSearchViewState();
}

class TextBookSearchViewState extends State<TextBookSearchView>
    with AutomaticKeepAliveClientMixin<TextBookSearchView> {
  TextEditingController searchTextController = TextEditingController();
  List<TextSearchResult> searchResults = [];
  final _regexSnippetHighlighter = UserRegexSnippetHighlighter();
  bool _resultsTruncated = false;
  bool _isSearching = false;
  String _searchRequestText = '';

  /// הודעת שגיאה אחרונה בחיפוש (כשל מנוע/FFI). ראו doc ב-[SearchPaneBase].
  String? _searchErrorMessage;
  List<String>? _content;
  Future<List<String>>? _contentFuture;
  String? _bookPath;
  String? _bookTitle;
  Future<void>? _bookPathFuture;
  InBookSearchSettings _settings = const InBookSearchSettings();

  final _query = InBookSearchQueryState();
  bool get _wholeWord => _query.wholeWord;

  /// חיפוש רק בקטע שתחת הכותרת הקרובה למקום הקריאה (issue #1093).
  bool _limitToSection = false;
  SearchTitleRange? _headingRange;
  SearchTitleRange? _activeSection;
  // מעבר בין תוצאות משנה רק את הבחירה; בלי setState שורות התוצאות הגלויות
  // אינן נבנות מחדש בכל לחיצה.
  final ValueNotifier<int?> _selectedResult = ValueNotifier(null);
  int? get _selectedSearchResultIndex => _selectedResult.value;
  set _selectedSearchResultIndex(int? value) => _selectedResult.value = value;
  // מספר השורה בספר של התוצאה הנבחרת — משמש לשמירת הבחירה לפי זהות בין
  // חיפושים. אינדקס סידורי לבדו אינו אמין כי תוכן הרשימה משתנה כשהשאילתה
  // משתנה. ההיסט מבחין בין כמה הופעות באותה שורה.
  int? _selectedResultLine;
  int? _selectedResultOffset;
  int _activeSearchRequestId = 0;
  late final _engineSearch = InBookEngineSearchCancellation(
    widget.searchRepository,
  );
  final ItemScrollController _resultsScrollController = ItemScrollController();
  final ItemPositionsListener _resultsPositionsListener =
      ItemPositionsListener.create();

  Map<String, Map<String, bool>> get _searchOptions => _settings.searchOptions;
  Map<int, List<String>> get _alternativeWords => _settings.alternativeWords;
  Map<String, String> get _spacingValues => _settings.spacingValues;
  SearchMode get _searchMode => _settings.searchMode;
  int get _searchDistance => _settings.distance;
  SearchMatchPolicy get _matchPolicy => _settings.matchPolicy;

  bool get _isSimpleSearch => _settings.isSimpleSearch;

  /// המתג חל רק על הסריקה הליטרלית. במסלול המנוע ההדגשה נגזרת מהתבנית
  /// שהמנוע בנה, ולכן הוא מדווח "מילים שלמות" ללא תלות במתג.
  bool get _effectiveWholeWord => _isSimpleSearch ? _wholeWord : true;

  String? _searchableQuery(String raw) => _effectiveWholeWord
      ? searchableInBookQuery(raw)
      : searchableInBookQueryWithEdges(raw);

  static const int _maxResultSnippetChars = 220;

  bool _searchOptionsEqual(
    Map<String, Map<String, bool>> first,
    Map<String, Map<String, bool>> second,
  ) {
    if (identical(first, second)) return true;
    if (first.length != second.length) return false;

    for (final key in first.keys) {
      final firstValue = first[key];
      final secondValue = second[key];
      if (firstValue == null || secondValue == null) return false;
      if (!mapEquals(firstValue, secondValue)) return false;
    }

    return true;
  }

  bool _alternativeWordsEqual(
    Map<int, List<String>> first,
    Map<int, List<String>> second,
  ) {
    if (identical(first, second)) return true;
    if (first.length != second.length) return false;

    for (final key in first.keys) {
      final firstValue = first[key];
      final secondValue = second[key];
      if (firstValue == null || secondValue == null) return false;
      if (!listEquals(firstValue, secondValue)) return false;
    }

    return true;
  }

  SearchModeScopedParameters get _activeSearchParameters =>
      _settings.activeParameters;

  void _syncSearchConfigurationFromWidget() {
    _query.open(searchTextController.text, widget.initialSearchOrigin);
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
      query: searchableInBookQuery(searchTextController.text),
    ).forQuery(searchableInBookQuery(searchTextController.text) ?? '');
  }

  final _querySource = Object();

  void _syncBlocSearchTextState() {
    final activeParameters = _activeSearchParameters;
    context.read<TextBookBloc>().add(
      UpdateSearchText(
        searchTextController.text,
        textSource: _querySource,
        searchOptions: activeParameters.searchOptions,
        alternativeWords: activeParameters.alternativeWords,
        spacingValues: activeParameters.customSpacing,
        searchMode: _searchMode,
        searchDistance: _searchDistance,
        matchPolicy: _matchPolicy,
        searchOrigin: _query.origin,
        searchTemplate: _settings.template,
        searchWholeWord: _effectiveWholeWord,
      ),
    );
  }

  /// החלפת מצב ההתאמה: מעדכן את ההדגשה בגוף הספר ומריץ את החיפוש מחדש,
  /// אחרת הרשימה נשארת עם תוצאות המצב הקודם.
  void _toggleWholeWord() {
    setState(_query.toggleWholeWord);
    _syncBlocSearchTextState();
    _searchTextUpdated();
  }

  void _toggleLimitToSection() {
    setState(() {
      _limitToSection = !_limitToSection;
      _headingRange = null;
    });
    _searchTextUpdated();
  }

  Future<void> _chooseHeadingRange() async {
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    final identity = _bookIdentity(state);
    final result = await showSearchTitleRangeDialog(
      context,
      bookTitle: state.book.title,
      tableOfContents: state.tableOfContents,
      initialRange: _headingRange ?? _activeSection,
    );
    if (!mounted || result == null) return;
    final current = context.read<TextBookBloc>().state;
    if (_bookIdentity(current) != identity ||
        current is! TextBookLoaded ||
        !identical(current.tableOfContents, state.tableOfContents)) {
      return;
    }
    setState(() {
      _headingRange = result.range;
      _limitToSection = false;
    });
    _searchTextUpdated();
  }

  Object _bookIdentity(TextBookState state) => (
    state.book.source.wireKey,
    state.book.id,
    state.book.filePath,
    state.book.externalLibraryId,
    state.book.title,
    state.book.categoryId,
    state.book.categoryPath,
    state.book.fileType,
    state.book.versionTitle,
  );

  void _resetBookSearchScope(TextBookState state) {
    _activeSearchRequestId++;
    _engineSearch.cancel();
    _releaseContentCache();
    _bookPath = null;
    _bookTitle = null;
    _bookPathFuture = null;
    setState(() {
      _headingRange = null;
      _activeSection = null;
      _limitToSection = false;
      searchResults = [];
      _resultsTruncated = false;
      _isSearching = false;
      _searchErrorMessage = null;
      _selectedSearchResultIndex = null;
      _selectedResultLine = null;
      _selectedResultOffset = null;
    });
    if (state is TextBookLoaded) _searchTextUpdated();
  }

  /// הקטע שתחת הכותרת הקרובה למקום הקריאה הנוכחי, כשההגבלה פעילה.
  SearchTitleRange? _resolveActiveSection() {
    if (_headingRange != null) return _headingRange;
    if (!_limitToSection) return null;
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded || state.visibleIndices.isEmpty) return null;
    return tocSectionAt(state.tableOfContents, state.visibleIndices.first);
  }

  @override
  void initState() {
    super.initState();
    searchTextController.text = widget.initialQuery;
    _syncSearchConfigurationFromWidget();
    if (searchableInBookQuery(widget.initialQuery) == null) {
      _settings = InBookSearchSettings.savedDefaults();
    }
    _syncBlocSearchTextState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (searchTextController.text.isNotEmpty) {
        _searchTextUpdated();
      } else {
        unawaited(_ensureBookPath());
      }
    });
  }

  /// [TickerMode] כבוי מסמן שהטאב עבר לרקע (ראו `TickerMode` ב-`ReadingScreen`).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) {
      _releaseContentCache();
    }
  }

  @override
  void didUpdateWidget(TextBookSearchView oldWidget) {
    super.didUpdateWidget(oldWidget);

    final queryChanged =
        widget.initialQuery != oldWidget.initialQuery ||
        !identical(widget.initialQuerySource, oldWidget.initialQuerySource);
    // כמה עדכוני BLoC יכולים להגיע לפריים אחד, גם עם אותה שאילתה (#5711).
    final needsControllerSync =
        !identical(widget.initialQuerySource, _querySource) &&
        widget.initialQuery != searchTextController.text;
    final normalizedSearchMode = widget.initialSearchMode;
    // ה-bloc מחזיר את המדיניות האפקטיבית, ו"בכל סדר" אינו חל על מילה אחת.
    final widgetQuery = searchableInBookQuery(widget.initialQuery) ?? '';
    final searchConfigurationChanged =
        widget.initialSearchOrigin != _query.origin ||
        (widget.initialSearchTemplate != oldWidget.initialSearchTemplate &&
            widget.initialSearchTemplate != _settings.template) ||
        !_searchOptionsEqual(_searchOptions, widget.initialSearchOptions) ||
        !_alternativeWordsEqual(
          _alternativeWords,
          widget.initialAlternativeWords,
        ) ||
        !mapEquals(_spacingValues, widget.initialSpacingValues) ||
        _searchMode != normalizedSearchMode ||
        _searchDistance != widget.initialSearchDistance ||
        _settings.requestedMatchPolicy.forQuery(widgetQuery) !=
            widget.initialMatchPolicy.forQuery(widgetQuery);

    if (queryChanged && needsControllerSync) {
      syncSearchControllerQuery(searchTextController, widget.initialQuery);
    }

    if ((queryChanged && needsControllerSync) || searchConfigurationChanged) {
      _syncSearchConfigurationFromWidget();
    }

    // הד של ההקלדה כבר טופל ב-onSearchTextChanged; חיפוש חוזר נדרש רק
    // לשאילתה חיצונית או לתצורה חדשה.
    final isExternalQueryChange = queryChanged && needsControllerSync;
    if (isExternalQueryChange || searchConfigurationChanged) {
      _settings = _settings.forQuery(
        searchableInBookQuery(searchTextController.text) ?? '',
      );
      _syncBlocSearchTextState();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchTextUpdated();
        }
      });
    }
  }

  /// מזהה את הספר לחיפוש המנוע פעם אחת ושומר את הזיהוי. זיהוי שלא הצליח —
  /// למשל כשהספר עדיין נטען — אינו נשמר, כדי שהחיפוש הבא ינסה שוב במקום
  /// להיתקע. האיפוס אחרי ה-await ולא ב-[_resolveBookPath], כי כשל לפני
  /// ה-await הראשון קורה עוד לפני שהשדה קיבל את ה-Future.
  Future<void> _ensureBookPath() async {
    final existing = _bookPathFuture;
    if (existing != null) return existing;
    final future = _resolveBookPath();
    _bookPathFuture = future;
    try {
      await future;
    } finally {
      if (identical(_bookPathFuture, future) &&
          (_bookPath == null || _bookTitle == null)) {
        _bookPathFuture = null;
      }
    }
  }

  Future<void> _resolveBookPath() async {
    if (!mounted) return;
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    final identity = _bookIdentity(state);

    final bookTitle = state.book.title;

    final topics = await BookFacet.resolveTopics(
      title: bookTitle,
      initialTopics: state.book.topics,
      type: TextBook,
      categoryPath: state.book.categoryPath,
      externalLibraryId: state.book.externalLibraryId,
      bookId: state.book.id,
      source: state.book.source,
      fileType: state.book.fileType,
      filePath: state.book.filePath,
    );

    if (!mounted ||
        _bookIdentity(context.read<TextBookBloc>().state) != identity) {
      return;
    }

    _bookTitle = bookTitle;
    _bookPath = BookFacet.buildFacetPath(
      title: bookTitle,
      topics: topics,
      bookId: state.book.id,
      source: state.book.source,
      externalLibraryId: state.book.externalLibraryId,
      categoryPath: state.book.categoryPath,
      fileType: state.book.fileType,
      filePath: state.book.filePath,
    );
  }

  /// טוען את תוכן הספר פעם אחת ושומר אותו עד לשחרור. כישלון — או שחרור בזמן
  /// הטעינה — מאפס את ה-Future כדי לאפשר ניסיון חוזר בחיפוש הבא.
  Future<List<String>> _ensureContent() async {
    final existing = _contentFuture;
    if (existing != null) {
      return existing;
    }
    final future = widget.contentLoader();
    _contentFuture = future;
    try {
      final lines = await future;
      if (identical(_contentFuture, future)) {
        _content = lines;
      }
      return lines;
    } catch (_) {
      if (identical(_contentFuture, future)) {
        _contentFuture = null;
      }
      rethrow;
    }
  }

  /// משחרר את עותק שורות הספר שנטען לחיפוש, כך שטאבי רקע אינם מחזיקים עותק כל
  /// אחד. התוצאות שעל המסך נשמרות, והחיפוש הבא יטען מחדש לפי הצורך.
  void _releaseContentCache() {
    _content = null;
    _contentFuture = null;
  }

  void _showSearchFailure(String message) {
    UiSnack.showError(message);
    setState(() {
      searchResults = [];
      _isSearching = false;
      _searchErrorMessage = message;
    });
  }

  /// סריקת המחרוזת המקומית על שורות הספר, והצגת התוצאות.
  Future<void> _scanContent(
    List<String> content,
    String query,
    ({int start, int? end, String title})? section,
    int requestId,
  ) async {
    var truncated = false;
    final List<TextSearchResult> effectiveResults;
    try {
      effectiveResults = widget.simpleSearchRunner != null
          ? await widget.simpleSearchRunner!(content, query)
          : await searchInContent(
              content: content,
              query: query,
              wholeWord: _effectiveWholeWord,
              range: section == null
                  ? null
                  : (start: section.start, end: section.end),
              onTruncated: (t) => truncated = t,
              isCurrent: () => mounted && requestId == _activeSearchRequestId,
            );
    } catch (e) {
      debugPrint('החיפוש בספר נכשל: $e');
      if (mounted && requestId == _activeSearchRequestId) {
        _showSearchFailure(LibraryMessages.searchError);
      }
      return;
    }
    if (mounted && requestId == _activeSearchRequestId) {
      _applySearchResults(effectiveResults, truncated: truncated);
    }
  }

  Future<void> _searchTextUpdated() async {
    final requestId = ++_activeSearchRequestId;
    _engineSearch.cancel();
    _searchRequestText = searchTextController.text;
    final searchable = _searchableQuery(_searchRequestText);
    if (searchable == null) {
      setState(() {
        searchResults = [];
        _isSearching = false;
        _searchErrorMessage = null;
      });
      return;
    }

    final query = searchable;
    final section = _resolveActiveSection();

    setState(() {
      _activeSection = section;
      _isSearching = true;
      _searchErrorMessage = null;
    });

    final userRegex = UserRegexQuery.matcher(query);
    if (userRegex != null || _isSimpleSearch) {
      List<String> content;
      try {
        content = await _ensureContent();
      } catch (e) {
        debugPrint('טעינת תוכן הספר לחיפוש נכשלה: $e');
        if (mounted && requestId == _activeSearchRequestId) {
          _showSearchFailure(TextBookMessages.searchContentLoadFailed);
        }
        return;
      }
      if (!mounted || requestId != _activeSearchRequestId) {
        return;
      }

      if (userRegex != null) {
        final found = await searchUserRegexInContent(
          content: content,
          query: query,
          matcher: userRegex,
          crossesLines:
              UserRegexQuery.plan(query)?.kind == UserRegexKind.wordSequence,
          range: section == null
              ? null
              : (start: section.start, end: section.end),
          isCurrent: () => mounted && requestId == _activeSearchRequestId,
        );
        if (found != null && mounted && requestId == _activeSearchRequestId) {
          _applySearchResults(found.results, truncated: found.truncated);
        }
        return;
      }

      await _scanContent(content, query, section, requestId);
      return;
    }

    try {
      // ממתינים לזיהוי הספר במקום לבדוק אותו מקדימה, ובתוך ה-try — כך חיפוש
      // שנשלח לפני שהזיהוי הסתיים אינו מציג "אין תוצאות" ואינו נתקע ב"מחפש".
      await _ensureBookPath();
      if (!mounted || requestId != _activeSearchRequestId) {
        return;
      }
      if (_bookPath == null || _bookTitle == null) {
        setState(() {
          searchResults = [];
          _isSearching = false;
          _searchErrorMessage = LibraryMessages.searchError;
        });
        return;
      }

      // The facet filter is a prefix filter in the underlying engine, so when a
      // book is a parent facet (e.g. /.../ספר הזהר) it may also match child
      // facets like commentaries. We therefore post-filter by exact title.

      final expectedTitle = _bookTitle!.trim();
      final cancelRequestId = _engineSearch.next();
      final List<SearchResult> rawResults;
      var rangeTruncated = false;
      if (section != null) {
        final found = await searchBookRangeWithEngine(
          widget.searchRepository,
          query: query,
          bookPath: _bookPath!,
          bookTitle: expectedTitle,
          range: (start: section.start, end: section.end),
          settings: _settings,
          cancelRequestId: cancelRequestId,
          isCurrent: () => mounted && requestId == _activeSearchRequestId,
        );
        if (found == null) return;
        rawResults = found.results;
        rangeTruncated = found.truncated;
      } else {
        rawResults = await searchBookWithEngine(
          widget.searchRepository,
          query: query,
          bookPath: _bookPath!,
          limit: kInBookEngineFetchLimit,
          settings: _settings,
          cancelRequestId: cancelRequestId,
        );
      }
      if (!mounted || requestId != _activeSearchRequestId) return;
      final filtered = rawResults
          .where((r) => !r.isPdf && r.title.trim() == expectedTitle)
          .toList(growable: false);

      // In-book search should be presented in reading order (by segment/line),
      // not by relevance.
      final sorted = filtered.toList(growable: true)
        ..sort((a, b) {
          final sa = a.segment.toInt();
          final sb = b.segment.toInt();
          if (sa != sb) return sa.compareTo(sb);

          final ra = a.reference;
          final rb = b.reference;
          final rc = ra.compareTo(rb);
          if (rc != 0) return rc;

          return a.text.compareTo(b.text);
        });

      final (shown: results, :truncated) = limitInBookResults(sorted);

      debugPrint(
        '📚 TextBookSearch: rawResults=${rawResults.length}, '
        'filteredResults=${results.length}, title="$expectedTitle"',
      );

      // בחיפוש בספר התוכן הטעון קובע; בלעדיו נשארת הודעת "אינו זמין".
      if (results.any(isResultTextUnavailable)) {
        try {
          await _ensureContent();
        } catch (e) {
          debugPrint('טעינת תוכן הספר לתוצאות נכשלה: $e');
        }
      }

      // הגיבוי הליטרלי חוצה שורות, ולכן אינו מתאים לדרישה לפסקה אחת.
      if (results.isEmpty &&
          _matchPolicy.proximityScope != SearchScope.sameParagraph &&
          !InBookSearchRouting.hasAlternativeWords(_alternativeWords) &&
          !InBookSearchRouting.hasSpacingValues(_spacingValues)) {
        final content = await _ensureContent().then<List<String>?>(
          (lines) => lines,
          onError: (Object e) => null,
        );
        if (!mounted || requestId != _activeSearchRequestId) return;
        if (content != null) {
          await _scanContent(content, query, section, requestId);
          return;
        }
      }

      if (mounted && requestId == _activeSearchRequestId) {
        _applySearchResults(
          _convertSearchResults(results),
          truncated: truncated || rangeTruncated,
        );
        // מספרי השורות מהמנוע הם הבסיס לגלילה ולהדגשה — דריפט תוכן מחטיא
        // בשקט, ולכן מוצגת אזהרה לא-חוסמת לצד התוצאות.
        final state = context.read<TextBookBloc>().state;
        if (state is TextBookLoaded) {
          unawaited(
            IndexFreshnessWarner.instance.warnIfContentDrifted(
              state.book,
              indexingBloc: context.read<IndexingBloc?>(),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Search error: $e');
      if (mounted && requestId == _activeSearchRequestId) {
        UiSnack.showError(LibraryMessages.searchError);
        setState(() {
          searchResults = [];
          _isSearching = false;
          _selectedSearchResultIndex = null;
          _searchErrorMessage = LibraryMessages.searchError;
        });
      }
    }
  }

  void _applySearchResults(
    List<TextSearchResult> results, {
    bool truncated = false,
  }) {
    // השורות שהתקבלו הן מקור האמת להדגשה במדיניות התאמה שאינה ברירת המחדל:
    // האפליקציה אינה מנחשת מה המנוע היה מחזיר (ראו TextBookLoaded).
    context.read<TextBookBloc>().add(
      UpdateSearchResultLines({
        for (final result in results) ...[
          result.index,
          if (result.continuesToNextLine) result.index + 1,
        ],
      }),
    );

    // שמירת בחירה לפי זהות (שורה בספר), לא לפי אינדקס סידורי.
    // אינדקס סידורי לא יציב כי תוכן הרשימה משתנה בין חיפושים.
    int? selectedIndex;
    final lastSelectedLine = _selectedResultLine;
    if (lastSelectedLine != null) {
      // התאמה מלאה (שורה + היסט הופעה), ואם לא נמצאה — לפי שורה בלבד
      // (השאילתה השתנתה וההיסטים זזו, או תוצאות מנוע ללא היסט).
      var preservedIdx = results.indexWhere(
        (r) =>
            r.index == lastSelectedLine &&
            r.matchOffset == _selectedResultOffset,
      );
      if (preservedIdx == -1) {
        preservedIdx = results.indexWhere((r) => r.index == lastSelectedLine);
      }
      if (preservedIdx != -1) {
        selectedIndex = preservedIdx;
      }
    }

    // יעד הגלילה: אם זוהתה אותה תוצאה — גלול אליה.
    // אחרת — חפש את התוצאה הראשונה מהשורה הנוכחית בספר והלאה;
    // אם כל התוצאות לפני המיקום הנוכחי, גלול לאחרונה (הקרובה ממעל).
    int? scrollIndex;
    if (results.isNotEmpty) {
      if (selectedIndex != null) {
        scrollIndex = selectedIndex;
      } else {
        final state = context.read<TextBookBloc>().state;
        if (state is TextBookLoaded && state.visibleIndices.isNotEmpty) {
          final currentLine = state.visibleIndices.first;
          final idx = results.indexWhere((r) => r.index >= currentLine);
          scrollIndex = idx != -1 ? idx : results.length - 1;
        } else {
          scrollIndex = 0;
        }
        // התאמת הבחירה הראשונית כך שניווט בחצים יתחיל מהתוצאה הקרובה למיקום.
        selectedIndex = scrollIndex;
      }
    }

    setState(() {
      searchResults = results;
      _resultsTruncated = truncated;
      _isSearching = false;
      _selectedSearchResultIndex = selectedIndex;
      _selectedResultLine = selectedIndex != null
          ? results[selectedIndex].index
          : null;
      _selectedResultOffset = selectedIndex != null
          ? results[selectedIndex].matchOffset
          : null;
    });

    if (scrollIndex != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollResultsToIndex(scrollIndex!);
      });
    }
  }

  /// המונה סופר הופעות; כשחלקן חולקות קטע מצוין גם מספר המקומות שברשימה.
  String _resultCountText({required int rows}) {
    final total = searchResults.length;
    if (rows == total) {
      return _resultsTruncated
          ? 'מוצגות $total התוצאות הראשונות'
          : 'נמצאו $total תוצאות';
    }
    final inRows = rows == 1 ? 'במקום אחד' : 'ב־$rows מקומות';
    return _resultsTruncated
        ? 'מוצגות $total ההופעות הראשונות $inRows'
        : 'נמצאו $total הופעות $inRows';
  }

  /// הופעות שחולקות קטע מוצגות בשורה אחת (issue #3083), אך נשארות תוצאות
  /// נפרדות לניווט, למונה ולהדגשה.
  bool _sharesPreviousRow(int i) =>
      i > 0 && searchResults[i].sharesSnippetWith(searchResults[i - 1]);

  int _rowStartOf(int i) {
    while (_sharesPreviousRow(i)) {
      i--;
    }
    return i;
  }

  /// מחזיר את האינדקס הוויזואלי (בתוך הרשימה המקובצת) של תוצאה.
  /// אם התוצאה פותחת קטע חדש, מחזיר את אינדקס הכותרת (כדי שתהיה גלויה).
  int _visualIndexForResultListIndex(int target) {
    target = _rowStartOf(target);
    int idx = 0;
    String? lastAddress;
    for (var i = 0; i < searchResults.length; i++) {
      if (_sharesPreviousRow(i)) continue;
      final r = searchResults[i];
      final isNewSection = r.address != lastAddress;
      if (isNewSection) {
        lastAddress = r.address;
        if (i == target) return idx; // גלול לכותרת
        idx++;
      }
      if (i == target) return idx;
      idx++;
    }
    return 0;
  }

  /// מחזיר את האינדקס הוויזואלי של שורת התוצאה עצמה (בלי הכותרת שלפניה).
  /// משמש לבדיקת נראות בניווט בחצים — נראות הכותרת אינה מבטיחה שהשורה גלויה.
  int _visualIndexForResultRow(int target) {
    target = _rowStartOf(target);
    int idx = 0;
    String? lastAddress;
    for (var i = 0; i < searchResults.length; i++) {
      if (_sharesPreviousRow(i)) continue;
      final r = searchResults[i];
      if (r.address != lastAddress) {
        lastAddress = r.address;
        idx++;
      }
      if (i == target) return idx;
      idx++;
    }
    return 0;
  }

  /// גולל את רשימת התוצאות לאינדקס הוויזואלי המדויק.
  ///
  /// כש‑[onlyIfNotVisible] true, מדלגים על הגלילה אם היעד כבר גלוי לחלוטין —
  /// כדי שניווט בחצים בין תוצאות סמוכות לא יזיז את הרשימה ללא צורך.
  void _scrollResultsToIndex(
    int resultListIndex, {
    bool onlyIfNotVisible = false,
  }) {
    if (!mounted) return;
    if (!_resultsScrollController.isAttached) return;

    if (onlyIfNotVisible) {
      final rowIdx = _visualIndexForResultRow(resultListIndex);
      final positions = _resultsPositionsListener.itemPositions.value;
      for (final p in positions) {
        if (p.index == rowIdx &&
            p.itemLeadingEdge >= 0.0 &&
            p.itemTrailingEdge <= 1.0) {
          return;
        }
      }
    }

    final visualIdx = _visualIndexForResultListIndex(resultListIndex);
    _resultsScrollController.jumpTo(index: visualIdx, alignment: 0.0);
  }

  void _navigateToSearchResult(
    int resultListIndex, {
    bool closePane = false,
  }) {
    if (resultListIndex < 0 || resultListIndex >= searchResults.length) {
      return;
    }

    final result = searchResults[resultListIndex];
    _selectedSearchResultIndex = resultListIndex;
    _selectedResultLine = result.index;
    _selectedResultOffset = result.matchOffset;

    final bloc = context.read<TextBookBloc>();
    bloc.add(SelectSearchResult(result.index));
    bloc.add(HighlightLine(result.index));

    final loadedState = bloc.state;
    if (loadedState is! TextBookLoaded) {
      return;
    }
    final lineText = _lineTextAt(result.index, loadedState);
    final activeParameters = _activeSearchParameters;
    // תוצאת מנוע שנמשכת לשורה הבאה מתחילה בסוף השורה, ולשורה לבדה אין התאמה.
    final intraLineFraction =
        result.continuesToNextLine && result.matchOffset == null
        ? 1.0
        : lineText == null
        ? matchFractionFromLineLength(
            matchOffset: result.matchOffset,
            lineLength: result.lineLength,
          )
        : matchFractionInLine(
            lineText,
            result.query,
            matchOffset: result.matchOffset,
            wholeWord: _effectiveWholeWord,
            searchOptions: activeParameters.searchOptions,
            alternativeWords: activeParameters.alternativeWords,
            spacingValues: activeParameters.customSpacing,
            isFuzzy: _searchMode == SearchMode.fuzzy,
            searchDistance: _searchDistance,
            matchPolicy: _matchPolicy,
          );
    final navigation = widget.lines.scrollToLine(
      result.index,
      duration: const Duration(milliseconds: 250),
      curve: Curves.ease,
      alignment: kSearchResultAnchorAlignment,
      intraLineFraction: intraLineFraction,
    );

    if (closePane) {
      unawaited(
        closePaneAfterNavigation(
          navigation: navigation,
          closePane: () {
            if (mounted) widget.closeLeftPaneCallback();
          },
        ),
      );
    } else {
      unawaited(navigation);
    }
  }

  /// מדפדף בקיצור מקלדת, אחרי שתוצאות השאילתה שבשדה מוכנות.
  void moveBetweenResults(int offset) {
    if (_isSearching || _searchRequestText != searchTextController.text) {
      return;
    }
    _moveBetweenResults(offset);
  }

  void _moveBetweenResults(int offset) {
    if (searchResults.isEmpty) {
      return;
    }

    final currentIndex =
        _selectedSearchResultIndex ?? (offset >= 0 ? -1 : searchResults.length);
    final nextIndex = (currentIndex + offset).clamp(
      0,
      searchResults.length - 1,
    );
    if (nextIndex == currentIndex) {
      return;
    }

    _navigateToSearchResult(nextIndex);
    _scrollResultsToIndex(nextIndex, onlyIfNotVisible: true);
  }

  /// טקסט השורה לצורך דיוק גלילה אל המילה: קודם התוכן שנטען לחיפוש, ואם אינו
  /// זמין — התוכן שב-state. null כשהשורה אינה זמינה.
  ///
  /// שורה שתוכנה שוחרר מוחזרת מה-state כ-placeholder ריק, ולכן ריק נחשב כאן
  /// כלא-זמין — אחרת החישוב היה נותן שבר 0 ומאבד את הגלילה אל ההופעה.
  String? _lineTextAt(int index, TextBookLoaded loadedState) {
    if (index < 0) {
      return null;
    }
    final content = _content;
    if (content != null && index < content.length) {
      return content[index].isEmpty ? null : content[index];
    }
    if (index < loadedState.content.length) {
      final line = loadedState.content[index];
      return line.isEmpty ? null : line;
    }
    return null;
  }

  /// השורה מהתוכן הטעון, כקטע מוברח כמו טקסט המנוע (בלי הדגשה — היא
  /// מחושבת בתצוגה). null כשהשורה אינה טעונה.
  String? _loadedLineSnippet(int index, TextBookState state) {
    final line = state is TextBookLoaded ? _lineTextAt(index, state) : null;
    if (line == null) return null;
    final query = searchTextController.text;
    // מרווחים ווריאנטים של המנוע אינם בתבנית הליטרלית; מעגנים כמו ההדגשה.
    int? firstHighlight(String text) {
      final ranges = utils.computeHighlightRanges(
        text,
        query,
        searchOptions: _searchOptions,
        alternativeWords: _alternativeWords,
        spacingValues: _spacingValues,
        isFuzzy: _searchMode == SearchMode.fuzzy,
        searchDistance: _searchDistance,
        matchPolicy: _matchPolicy,
        isSearchResultLine: true,
      );
      return ranges.isEmpty ? null : ranges.first.first;
    }

    final excerpt = SnippetBuilder.buildExcerptText(
      fullText: SnippetBuilder.htmlToPlainText(line),
      query: query,
      maxChars: _maxResultSnippetChars,
      wholeWord: _wholeWord,
      anchorOf: firstHighlight,
    );
    return const HtmlEscape(HtmlEscapeMode.element).convert(excerpt);
  }

  /// הדגשת `/…/` בקטע של [result] מתוך השורה המלאה; null לשאילתה אחרת.
  List<List<int>>? _userRegexSnippetRanges(
    TextSearchResult result,
    SettingsState settingsState,
  ) {
    final state = context.read<TextBookBloc>().state;
    final offset = result.matchOffset;
    if (offset == null || !UserRegexQuery.isValid(result.query)) return null;
    final line = state is TextBookLoaded
        ? _lineTextAt(result.index, state)
        : null;
    if (line == null) return null;
    return _regexSnippetHighlighter.rangesFor(
      line: line,
      snippet: result.snippet,
      matchOffset: offset,
      query: result.query,
      holyNameStyle: settingsState.replaceHolyNames
          ? settingsState.holyNameStyle
          : null,
    );
  }

  List<TextSearchResult> _convertSearchResults(List<SearchResult> results) {
    // רק עותק השורות המלא תוחם את מספרי השורות. `state.content` יכול להיות
    // חלון חלקי סביב מקום הקריאה, ולפיו היו נזרקות תוצאות מנוע תקפות.
    final int? contentLength = _content?.length;
    final state = context.read<TextBookBloc>().state;
    final List<TextSearchResult> converted = [];
    for (final result in results) {
      try {
        final lineNumber = result.segment.toInt();
        if (lineNumber >= 0 &&
            (contentLength == null || lineNumber < contentLength)) {
          converted.add(
            TextSearchResult(
              index: lineNumber,
              snippet: isResultTextUnavailable(result)
                  ? _loadedLineSnippet(lineNumber, state) ??
                        unavailableResultText
                  : result.text,
              address: result.reference,
              query: searchTextController.text,
              continuesToNextLine: result.continuesToNextLine,
            ),
          );
        }
      } catch (e) {
        debugPrint('Error converting result: $e');
      }
    }
    return converted;
  }

  @override
  void dispose() {
    _engineSearch.cancel();
    searchTextController.dispose();
    _selectedResult.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final hasHeadings = context.select((TextBookBloc bloc) {
      final state = bloc.state;
      return state is TextBookLoaded && state.tableOfContents.isNotEmpty;
    });
    final headingRangeLabel = context.settingsText('בטווח הכותרות');
    final hiddenMarks = context.select((TextBookBloc bloc) {
      final state = bloc.state;
      final profile = state is TextBookLoaded ? state.bodyDisplayProfile : null;
      return (
        nikud: profile?.removeNikud ?? false,
        teamim: profile?.removeTeamim ?? false,
      );
    });

    // יצירת רשימה מקובצת - כותרת מופיעה רק כשהיא משתנה
    final List<_GroupedResultItem> items = [];
    String? lastAddress;
    for (
      var resultListIndex = 0;
      resultListIndex < searchResults.length;
      resultListIndex++
    ) {
      final r = searchResults[resultListIndex];
      if (_sharesPreviousRow(resultListIndex)) {
        final row = items.removeLast();
        items.add(
          _GroupedResultItem.result(
            row.result,
            row.resultListIndex,
            resultListIndex,
          ),
        );
        continue;
      }
      if (lastAddress != r.address) {
        items.add(_GroupedResultItem.header(r.address));
        lastAddress = r.address;
      }
      items.add(
        _GroupedResultItem.result(r, resultListIndex, resultListIndex),
      );
    }

    final pane = SearchPaneBase(
      searchController: searchTextController,
      searchFieldExtraActions: const PluginSearchFieldExtraActions(
        PluginSearchField.inBook,
      ),
      focusNode: widget.focusNode,
      progressWidget: _isSearching
          ? const LinearProgressIndicator(minHeight: 4)
          : null,
      resultToolbar: searchResults.isNotEmpty
          ? _buildSearchResultNavigationBar()
          : null,
      resultCountString: searchResults.isNotEmpty
          ? _resultCountText(
                  rows: items.where((item) => !item.isHeader).length,
                ) +
                (_headingRange != null
                    ? ' $headingRangeLabel'
                    : (_activeSection != null ? ' בקטע הנוכחי' : ''))
          : null,
      // כשתבנית ההדגשה מבוססת-האינדקס מגיעה (אסינכרונית), ה-snippets מחושבים
      // מחדש כדי לכלול את הווריאנטים שה-fallback החמיץ.
      resultsWidget: ListenableBuilder(
        listenable: utils.highlightPatternRevision,
        builder: (context, _) => NavTreeFocusGroup(
          child: ScrollablePositionedList.builder(
            itemScrollController: _resultsScrollController,
            itemPositionsListener: _resultsPositionsListener,
            padding: kNavTreeListPadding,
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              // הקבוצה נפתחת אחרי כותרת קבוצה ונסגרת לפני הכותרת הבאה.
              final isGroupStart = index == 0 || items[index - 1].isHeader;
              final isGroupEnd =
                  index == items.length - 1 || items[index + 1].isHeader;

              // אם זו כותרת קבוצה
              if (item.isHeader) {
                return BlocBuilder<SettingsBloc, SettingsState>(
                  builder: (context, settingsState) {
                    return NavTreeHeader(
                      title: withHolyNamesSetting(item.header!, settingsState),
                    );
                  },
                );
              }

              // אם זו תוצאה רגילה
              final result = item.result!;
              final resultListIndex = item.resultListIndex!;
              final lastResultListIndex = item.lastResultListIndex!;
              return BlocBuilder<SettingsBloc, SettingsState>(
                builder: (context, settingsState) {
                  final snippet = withHolyNamesSetting(
                    utils.removeMarks(
                      result.snippet,
                      nikud: hiddenMarks.nikud,
                      teamim: hiddenMarks.teamim,
                    ),
                    settingsState,
                  );
                  final style = InBookSnippetStyle(context, settingsState);
                  final defaultStyle = style.text;
                  final highlightStyle = style.highlight;

                  // רג׳קס מודגש לפי טווחי ההתאמה גם כשההגדרות מאפשרות חיפוש פשוט.
                  // רק חיפוש ליטרלי חותך ומדגיש את השאילתה כמחרוזת.
                  final List<InlineSpan> highlightedSnippet;
                  if (_isSimpleSearch &&
                      !UserRegexQuery.isValid(result.query)) {
                    final excerpt = SnippetBuilder.buildExcerptText(
                      fullText: snippet,
                      query: result.query,
                      maxChars: _maxResultSnippetChars,
                      wholeWord: _wholeWord,
                    );
                    highlightedSnippet = SnippetBuilder.highlightLiteral(
                      plainText: excerpt,
                      query: result.query,
                      defaultStyle: defaultStyle,
                      highlightStyle: highlightStyle,
                      wholeWord: _wholeWord,
                    );
                  } else {
                    // מדגישים את ההתאמה המדויקת כמו בפאנל הקריאה; בהיעדר טווחים
                    // משמרים הדגשות HTML שהגיעו מהמנוע.
                    final plain = SnippetBuilder.htmlToPlainText(snippet);
                    final ranges =
                        _userRegexSnippetRanges(result, settingsState) ??
                        utils.computeHighlightRanges(
                          plain,
                          result.query,
                          searchOptions: _searchOptions,
                          alternativeWords: _alternativeWords,
                          spacingValues: _spacingValues,
                          isFuzzy: _searchMode == SearchMode.fuzzy,
                          searchDistance: _searchDistance,
                          matchPolicy: _matchPolicy,
                          isSearchResultLine: true,
                        );
                    highlightedSnippet = ranges.isEmpty
                        ? SnippetBuilder.fromHighlightedHtml(
                            html: snippet,
                            defaultStyle: defaultStyle,
                            highlightStyle: highlightStyle,
                          )
                        : SnippetBuilder.spansFromRanges(
                            plainText: plain,
                            ranges: ranges,
                            defaultStyle: defaultStyle,
                            highlightStyle: highlightStyle,
                            sourceHtml: snippet,
                          );
                  }

                  // המעבר בין תוצאות בונה מחדש רק את השורה שיצאה מהבחירה ואת
                  // זו שנכנסה אליה; לשאר השורות חוזר אותו widget.
                  NavTreeContentRow? row;
                  return NavTreeGroupCard(
                    isGroupStart: isGroupStart,
                    isGroupEnd: isGroupEnd,
                    child: ValueListenableBuilder<int?>(
                      valueListenable: _selectedResult,
                      builder: (context, selected, child) {
                        final isSelected =
                            selected != null &&
                            selected >= resultListIndex &&
                            selected <= lastResultListIndex;
                        if (row?.isSelected == isSelected) return row!;
                        return row = NavTreeContentRow(
                          isSelected: isSelected,
                          onTap: () => _navigateToSearchResult(
                            resultListIndex,
                            closePane: true,
                          ),
                          child: child!,
                        );
                      },
                      child: RichText(
                        textScaler: MediaQuery.textScalerOf(context),
                        textAlign: TextAlign.justify,
                        text: TextSpan(
                          style: defaultStyle,
                          children: highlightedSnippet,
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
      isNoResults:
          searchResults.isEmpty &&
          searchableInBookQuery(searchTextController.text) != null &&
          !_isSearching,
      errorMessage: _searchErrorMessage,
      onSearchTextChanged: (_) {
        // value מה-debounce עשוי להקדים שאילתה חיצונית שכבר נכתבה לשדה.
        final query = searchableInBookQuery(searchTextController.text);
        if (_query.dropCarriedIfEdited(query)) {
          _settings = InBookSearchSettings.savedDefaults();
        }
        _settings = _settings.forQuery(query ?? '');
        final activeParameters = _activeSearchParameters;
        context.read<TextBookBloc>().add(
          UpdateSearchText(
            _searchableQuery(searchTextController.text) ?? '',
            textSource: _querySource,
            searchOptions: activeParameters.searchOptions,
            alternativeWords: activeParameters.alternativeWords,
            spacingValues: activeParameters.customSpacing,
            searchMode: _searchMode,
            searchDistance: _searchDistance,
            matchPolicy: _matchPolicy,
            searchOrigin: _query.origin,
            searchTemplate: _settings.template,
            searchWholeWord: _effectiveWholeWord,
          ),
        );
        _searchTextUpdated();
      },
      resetSearchCallback: () {
        setState(() {
          searchResults = [];
          _searchErrorMessage = null;
          _selectedSearchResultIndex = null;
          _selectedResultLine = null;
          _selectedResultOffset = null;
          _query.dropCarried();
          _settings = InBookSearchSettings.savedDefaults();
        });
        context.read<TextBookBloc>().add(
          UpdateSearchText(
            '',
            textSource: _querySource,
            searchOptions: const {},
            alternativeWords: const {},
            spacingValues: const {},
            searchMode: _searchMode,
            searchDistance: _searchDistance,
            matchPolicy: _matchPolicy,
            searchOrigin: _query.origin,
            searchTemplate: _settings.template,
            searchWholeWord: _wholeWord,
          ),
        );
      },
      searchFieldActions: [
        if (_isSimpleSearch)
          wholeWordSearchAction(
            context: context,
            wholeWord: _wholeWord,
            onToggle: _toggleWholeWord,
          ),
        OtzariaSearchAction.icon(
          // חוברת ריקה = החיפוש כבר מצומצם לקטע; חוברת עם תוכן = כל הספר.
          iconData: _limitToSection
              ? OtzariaIcons.booklet_empty_24_regular
              : OtzariaIcons.booklet_24_regular,
          onPressed: _toggleLimitToSection,
          tooltip: _limitToSection
              ? (_activeSection != null
                    ? 'מחפש רק תחת "${_activeSection!.title}" — לחץ לכל הספר'
                    : 'מחפש רק בקטע הנוכחי — לחץ לכל הספר')
              : 'חפש רק בקטע הנוכחי',
          color: _limitToSection ? Theme.of(context).colorScheme.primary : null,
        ),
        if (hasHeadings)
          OtzariaSearchAction.icon(
            iconData: OtzariaIcons.text_bullet_list_24_regular,
            onPressed: _chooseHeadingRange,
            tooltip: _headingRange == null
                ? context.settingsText('בחירת טווח כותרות')
                : context.settingsText(
                    'טווח כותרות: {range}',
                    args: {'range': _headingRange!.title},
                  ),
            color: _headingRange != null
                ? Theme.of(context).colorScheme.primary
                : null,
          ),
      ],
      hintText: 'חפש כאן...',
      onSubmitted: () => _moveBetweenResults(1),
      onArrowDown: () => _moveBetweenResults(1),
      onArrowUp: () => _moveBetweenResults(-1),
      onAdvancedSearch: () async {
        final book =
            (context.read<TextBookBloc>().state as TextBookLoaded).book;

        final result = await showInBookAdvancedSearchDialog(
          context,
          bookTitle: book.title,
          book: book,
          query: searchTextController.text,
          settings: _settings,
        );

        if (!mounted || result == null) {
          return;
        }

        final settings = InBookSearchSettings.fromDialogResult(result);
        // הניתוב החדש נקבע לפני ה-setState, כדי שההדגשה שנשלחת ל-bloc תתאים
        // למסלול שירוץ בפועל ולא למסלול הקודם.
        final willRunSimpleSearch = settings.isSimpleSearch;
        applyInBookSearchQuery(
          controller: searchTextController,
          query: result.query,
          onQueryChanged: (value) {
            context.read<TextBookBloc>().add(
              UpdateSearchText(
                value,
                textSource: _querySource,
                searchOptions: settings.searchOptions,
                alternativeWords: settings.alternativeWords,
                spacingValues: settings.spacingValues,
                searchMode: settings.searchMode,
                searchDistance: settings.distance,
                matchPolicy: settings.matchPolicy,
                searchOrigin: InBookSearchOrigin.inBook,
                searchTemplate: settings.template,
                searchWholeWord: willRunSimpleSearch ? _wholeWord : true,
              ),
            );
          },
        );
        setState(() {
          _settings = settings;
          _query.dropCarried();
        });
        _searchTextUpdated();
      },
    );
    return BlocListener<TextBookBloc, TextBookState>(
      listenWhen: (previous, current) =>
          _bookIdentity(previous) != _bookIdentity(current) ||
          (previous is TextBookLoaded &&
              current is TextBookLoaded &&
              !identical(previous.tableOfContents, current.tableOfContents)),
      listener: (_, state) => _resetBookSearchScope(state),
      child: pane,
    );
  }

  Widget _buildSearchResultNavigationBar() => ValueListenableBuilder<int?>(
    valueListenable: _selectedResult,
    builder: (context, selected, _) {
      final isAtFirstResult = (selected ?? 0) <= 0 || searchResults.isEmpty;
      final isAtLastResult =
          searchResults.isEmpty || (selected ?? 0) >= searchResults.length - 1;
      return _buildNavigationButtons(selected, isAtFirstResult, isAtLastResult);
    },
  );

  Widget _buildNavigationButtons(
    int? selected,
    bool isAtFirstResult,
    bool isAtLastResult,
  ) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 12, end: 12, bottom: 2),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: SearchResultNavigator(
          current: selected == null ? null : selected + 1,
          total: searchResults.length,
          previousTooltip: 'התוצאה הקודמת',
          nextTooltip: 'התוצאה הבאה',
          onPrevious: isAtFirstResult ? null : () => _moveBetweenResults(-1),
          onNext: isAtLastResult ? null : () => _moveBetweenResults(1),
        ),
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
