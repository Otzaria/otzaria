import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/side_panels/content_covered.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

import 'dart:async';

import 'package:otzaria/theme/app_fonts.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show ListController, SuperListView;
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/messages/semantic_search_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_preview_target.dart';
import 'package:otzaria/search/search_paint_trace.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/search/utils/index_freshness_warner.dart';
import 'package:otzaria/search/utils/search_result_opener.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_results_layout.dart';
import 'package:otzaria/search/view/selected_result_anchor.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_bloc.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_mode_gate.dart';
import 'package:otzaria/semantic_search/repository/semantic_platform_support.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/services/semantic_dwell_binding.dart';
import 'package:otzaria/semantic_search/view/semantic_mode_panel.dart';
import 'package:otzaria/semantic_search/view/widgets/semantic_facet_filtering.dart';
import 'package:otzaria/semantic_search/view/widgets/semantic_result_card.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/lists/reveal_list_item.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart'
    show animatePageScroll;
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show MergedSibling, SemanticLexicalMode, TextStatus;

/// האם לבנות מחדש את מסגרת המסך (סרגל, מסננים, תצוגה מקדימה). סימון קטע
/// והצבעה משנים רק כרטיסים, והרשימה הפנימית מאזינה ל-bloc בעצמה.
@visibleForTesting
bool semanticLayoutNeedsRebuild(
  SemanticResultsState previous,
  SemanticResultsState current,
) =>
    previous.copyWith(
      votes: current.votes,
      passageHighlights: current.passageHighlights,
    ) !=
    current;

/// מסך כרטיסיית התוצאות של החיפוש הסמנטי.
class SemanticSearchResultsScreen extends StatefulWidget {
  const SemanticSearchResultsScreen({
    super.key,
    required this.tab,
    this.platformSupported,
    this.semanticRepository,
  });

  final SemanticSearchTab tab;
  final bool? platformSupported;

  /// ברירת המחדל: [SemanticSearchRepository.instance] (לבדיקות).
  final SemanticSearchRepository? semanticRepository;

  @override
  State<SemanticSearchResultsScreen> createState() =>
      _SemanticSearchResultsScreenState();
}

class _SemanticSearchResultsScreenState
    extends State<SemanticSearchResultsScreen>
    with AutomaticKeepAliveClientMixin {
  static const double _loadMoreThreshold = 200;

  final ScrollController _scrollController = ScrollController();
  final ListController _listController = ListController();
  final FocusNode _resultsFocusNode = FocusNode(
    skipTraversal: true,
    debugLabel: 'semanticResults',
  );

  /// מאגר הפוקוס של החלון; נשמר כאן כי ב-dispose אסור לחפש ב-context.
  late final FocusRepository _focus;
  final Map<String, List<InlineSpan>> _snippetCache = {};
  double? _previewPaneWidthOverride;

  Map<String, int> _facetCountsCache = const {};
  List<SemanticResultItem>? _facetCountsItems;
  Library? _facetCountsLibrary;
  Future<void> _freshnessChecks = Future.value();
  int _freshnessResultCount = 0;
  int _previewRequestId = 0;
  bool? _previewAvailable;

  /// צמצום שממתין לספרים המכוסים מוחלף בצמצום שאחריו.
  int _narrowRequestId = 0;

  /// התוצאה שבתצוגה המקדימה; קובע אם להדגיש מילים בספר.
  ({int index, SemanticResultItem item, MergedSibling? sibling})?
  _previewSelection;

  /// מפתחות לתוכן הכרטיסים, למיקוד הכרטיס שהחיצים עברו אליו.
  final Map<int, GlobalKey> _cardKeys = {};

  /// התוצאה שהמקלדת עמדה עליה, כשהפוקוס חזר לרשימה עצמה.
  int? _currentIndex;

  /// התוצאה שנבחרה נשארת במקומה כשהתצוגה המקדימה נפתחת או נסגרת.
  late final SelectedResultAnchor _anchor;

  SemanticResultsBloc get _bloc => widget.tab.resultsBloc;

  bool get _platformSupported =>
      widget.platformSupported ?? isSemanticSearchPlatformSupported();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _focus = FocusRepository.of(context);
    _focus.registerTabContentFocusRequester(widget.tab, _focusResults);
    _requestContentFocus();
    final options = widget.tab.options;
    _scrollController.addListener(_handleScroll);
    _anchor = SelectedResultAnchor(_scrollController);
    if (widget.tab.runOnFirstShow &&
        _platformSupported &&
        _bloc.state.status == SemanticResultsStatus.initial &&
        options.query.trim().isNotEmpty) {
      _bloc.add(SemanticSearchSubmitted(options));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // בקשת תצוגה שעוד ממתינה לפתרון הספר שייכת למצב התצוגה שבו נלחצה: מעבר
    // סף התצוגה (גם הלוך וחזור) מבטל אותה, והתצוגה נפתחת רק מלחיצה במצב הנוכחי.
    final previewAvailable = searchPreviewAvailable(context);
    if (_previewAvailable != null && _previewAvailable != previewAvailable) {
      _previewRequestId++;
    }
    _previewAvailable = previewAvailable;
  }

  @override
  void dispose() {
    _focus.unregisterTabContentFocusRequester(widget.tab);
    _anchor.dispose();
    _listController.dispose();
    _scrollController.dispose();
    _resultsFocusNode.dispose();
    super.dispose();
  }

  /// האם המשתמש עובד בכרטיסייה זו: היא החלונית הפעילה, ומסך הקריאה מוצג.
  bool get _isTabDisplayed {
    final tabs = context.read<TabsBloc>().state;
    final screen = context.read<NavigationBloc>().state.currentScreen;
    return identical(tabs.activePane, widget.tab) &&
        (screen == Screen.reading || screen == Screen.search);
  }

  void _focusResults() {
    if (!mounted || isContentCovered(context)) return;
    // פוקוס שכבר במסך (עץ הסינון, התצוגה המקדימה) נשאר במקומו.
    final focused = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<_SemanticSearchResultsScreenState>();
    if (!identical(focused, this)) _resultsFocusNode.requestFocus();
  }

  /// בכל מצב של המסך יש יעד למקלדת, גם בלי לחיצה: אחרת היא נשארת אצל תוסף
  /// שעזבו, וקיצורי הכרטיסיות מתים (issue #8257).
  void _requestContentFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isTabDisplayed) return;
      if (AppWindowKeys.isActiveWindow(context)) {
        _focus.requestTabContentFocus(widget.tab);
      }
      _focus.setScreenRestorer(
        restore: _focusResults,
        canRestore: () => mounted && _isTabDisplayed,
      );
    });
  }

  void _handleScroll() {
    if (!_scrollController.hasClients ||
        _scrollController.position.extentAfter > _loadMoreThreshold) {
      return;
    }
    _maybeLoadMore();
  }

  void _maybeLoadMore() {
    final state = _bloc.state;
    if (state.hasMore && !state.isLoadingMore && state.message == null) {
      _bloc.add(const SemanticMoreResultsRequested());
    }
  }

  bool get _isPreviewing =>
      _previewSelection != null &&
      widget.tab.previewTarget.value != null &&
      searchPreviewAvailable(context) &&
      context.read<SettingsBloc>().state.searchShowPreview;

  static bool _isEnter(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.enter ||
      event.logicalKey == LogicalKeyboardKey.numpadEnter;

  /// כמו בחיפוש הרגיל: Enter מציג את התוצאה, וכשהיא מוצגת (או כשאין תצוגה
  /// מקדימה) פותח את הספר. Enter על פקד בכרטיס מפעיל את הפקד.
  KeyEventResult _handleCardKey(
    FocusNode node,
    KeyEvent event,
    int index,
    SemanticResultItem item, {
    required bool showsPreview,
  }) {
    _currentIndex = index;
    if (event is KeyUpEvent ||
        !_isEnter(event) ||
        !ShortcutHelper.hasNoModifiers ||
        !node.children.any((child) => child.hasPrimaryFocus)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      if (showsPreview) {
        _togglePreviewOf(index, item);
      } else {
        _openItem(index, SearchFeedbackOpenVia.keyboard);
      }
    }
    return KeyEventResult.handled;
  }

  /// ניווט ברשימה: כשהתצוגה המקדימה פתוחה המקשים מחליפים את התוצאה שבה,
  /// ובלעדיה הם מעבירים את הפוקוס בין הכרטיסים.
  KeyEventResult _handleResultsKey(FocusNode node, KeyEvent event) {
    final items = _bloc.state.items;
    if (event is KeyUpEvent ||
        !ShortcutHelper.hasNoModifiers ||
        items.isEmpty ||
        !_scrollController.hasClients ||
        !_listController.isAttached) {
      return KeyEventResult.ignored;
    }
    final previewed = _isPreviewing ? _previewSelection : null;
    if (_isEnter(event)) {
      if (previewed == null || !node.hasPrimaryFocus) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) {
        _openItem(
          previewed.index,
          SearchFeedbackOpenVia.keyboard,
          sibling: previewed.sibling,
        );
      }
      return KeyEventResult.handled;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.pageUp) {
      _anchor.clear();
      animatePageScroll(
        _scrollController.position,
        forward: key == LogicalKeyboardKey.pageDown,
      );
      return KeyEventResult.handled;
    }
    final current = previewed?.index ?? _currentIndex;
    final int? next = switch (key) {
      LogicalKeyboardKey.arrowDown =>
        current == null ? _listController.visibleRange?.first : current + 1,
      LogicalKeyboardKey.arrowUp => current == null ? null : current - 1,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => items.length - 1,
      _ => null,
    };
    // בלי תצוגה מקדימה חץ מעלה מהתוצאה הראשונה יוצא מהרשימה.
    if (next == null || next < 0 && previewed == null) {
      return KeyEventResult.ignored;
    }
    if (next >= items.length) {
      _maybeLoadMore();
    } else if (next >= 0) {
      if (previewed != null && next != previewed.index) {
        _togglePreviewOf(next, items[next]);
      }
      _showCard(next, focus: previewed == null);
    }
    return KeyEventResult.handled;
  }

  /// גלילה מינימלית שמציגה את הכרטיס כולו, וראשו גם כשהוא גבוה מהחלון.
  void _showCard(int index, {required bool focus, bool retry = true}) {
    if (!mounted ||
        !_scrollController.hasClients ||
        !_listController.isAttached ||
        index >= _bloc.state.items.length) {
      return;
    }
    _currentIndex = index;
    final cardContext = _cardKeys[index]?.currentContext;
    if (cardContext == null) {
      if (!retry) return;
      // הכרטיס טרם נבנה: קפיצה אליו בונה אותו.
      final before = index < (_listController.visibleRange?.first ?? 0);
      _listController.jumpToItem(
        index: index,
        scrollController: _scrollController,
        alignment: before ? 0 : 1,
      );
      WidgetsBinding.instance
        ..addPostFrameCallback(
          (_) => _showCard(index, focus: focus, retry: false),
        )
        ..ensureVisualUpdate();
      return;
    }
    if (focus) {
      Focus.of(cardContext, createDependency: false).requestFocus();
    }
    revealListItem(_listController, _scrollController, index);
  }

  /// מריץ שוב את החיפוש האחרון (כולל צמצום פעיל).
  void _rerun() {
    final options = _bloc.state.options ?? widget.tab.options;
    if (options.query.trim().isEmpty) {
      UiSnack.show(LibraryMessages.emptySearchQuery);
      return;
    }
    _narrowRequestId++;
    _clearPreview();
    // הלחצן שהפעיל נעלם עם הטעינה, והפוקוס היה הולך לאיבוד.
    _resultsFocusNode.requestFocus();
    _bloc.add(SemanticSearchSubmitted(options));
  }

  void _openEditDialog() {
    _narrowRequestId++;
    SidePanelsController.of(
      context,
    ).openSearch(SearchPanelRequest(editTab: widget.tab));
  }

  List<String> get _currentFacets =>
      _bloc.state.options?.facets ?? widget.tab.options.facets;

  Future<void> _narrow(List<String> categories, List<String> dimensions) async {
    final tab = widget.tab;
    final original = tab.options;
    final bookFacet = tab.lockedBookFacet;
    final scope = FacetHelper.categoryFacetsOf(original.facets);
    final selection = [
      if (bookFacet != null)
        bookFacet
      else
        ...(categories.isEmpty ? scope : categories),
      ...dimensions,
    ];
    final request = ++_narrowRequestId;
    if (bookFacet == null &&
        !original.includeLexical &&
        needsSemanticScopeCoverage(selection)) {
      final repository =
          widget.semanticRepository ?? SemanticSearchRepository.instance;
      final covered = await repository.loadCoveredBookFilePaths();
      if (!mounted ||
          request != _narrowRequestId ||
          !identical(widget.tab, tab) ||
          !identical(tab.options, original)) {
        return;
      }
      final library = context.read<LibraryBloc>().state.library;
      final isOfficialCategory = officialCategoryFilter(library);
      final isCoveredFacet = coveredFacetFilter(library, covered);
      if (!selection.every(
        (facet) => isSemanticScopeFacetSupported(
          facet,
          isOfficialCategory: isOfficialCategory,
          isCoveredFacet: isCoveredFacet,
        ),
      )) {
        UiSnack.showError(SemanticSearchMessages.unsupportedScope);
        return;
      }
    }
    final facets = semanticScopeFacets(selection);
    if (listEquals(_currentFacets, facets)) return;
    _clearPreview();
    tab.narrow(facets);
  }

  void _setFacet(String facet) {
    final dimensions = FacetHelper.dimensionFacetsOf(_currentFacets);
    unawaited(_narrow(facet == '/' ? const [] : [facet], dimensions));
  }

  void _toggleFacet(String facet) {
    final categories = FacetHelper.categoryFacetsOf(_currentFacets)
      ..remove('/');
    if (!categories.remove(facet)) categories.add(facet);
    unawaited(
      _narrow(categories, FacetHelper.dimensionFacetsOf(_currentFacets)),
    );
  }

  void _toggleDimension(String facet) {
    final dimensions = FacetHelper.dimensionFacetsOf(_currentFacets);
    if (!dimensions.remove(facet)) dimensions.add(facet);
    unawaited(
      _narrow(FacetHelper.categoryFacetsOf(_currentFacets), dimensions..sort()),
    );
  }

  /// ספירה לפי קטגוריה של התוצאות שמוצגות כעת.
  Map<String, int> _facetCounts(
    List<SemanticResultItem> items,
    Library? library,
  ) {
    if (identical(items, _facetCountsItems) &&
        identical(library, _facetCountsLibrary)) {
      return _facetCountsCache;
    }
    _facetCountsItems = items;
    _facetCountsLibrary = library;
    return _facetCountsCache = library == null || items.isEmpty
        ? const {}
        : FacetHelper.buildFacetCountsFromResultPaths(
            items.map((item) => item.filePath),
            widget.tab.searchBloc.booksByIndexedFilePath(library),
          );
  }

  /// מאמת רק תוצאות חדשות, בתור סדרתי שאינו מעכב את הצגתן.
  void _warnForStaleResults(SemanticResultsState state) {
    IndexFreshnessWarner.instance.warnIfBooksLeftOut(
      indexingBloc: context.read<IndexingBloc?>(),
      window: AppWindowKeys.of(context),
    );
    final staleBooks = <String, String>{
      for (final item in state.items.skip(_freshnessResultCount))
        if (item.textStatus == TextStatus.stale && !item.isPdf)
          item.filePath: item.title,
    };
    _freshnessResultCount = state.items.length;
    if (staleBooks.isEmpty) return;
    final searchId = state.searchId;
    _freshnessChecks = _freshnessChecks
        .then((_) async {
          for (final MapEntry(key: filePath, value: title)
              in staleBooks.entries) {
            if (!mounted || searchId != _bloc.state.searchId) return;
            final resolution = await widget.tab.searchBloc
                .resolveBookForIndexedPath(
                  filePath,
                  indexedTitle: title,
                );
            if (!mounted || searchId != _bloc.state.searchId) return;
            final book = resolution.book;
            if (book is TextBook) {
              await IndexFreshnessWarner.instance.warnIfContentDrifted(
                book,
                indexingBloc: context.read<IndexingBloc?>(),
                window: AppWindowKeys.of(context),
              );
            }
          }
        })
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint('[SemanticResults] freshness: $error\n$stackTrace');
        });
  }

  /// הכרטיס של התוצאה [index] ברשימה, כשהוא בנוי.
  RenderObject? _cardRenderObject(int index) {
    if (!_scrollController.hasClients) return null;
    return findMountedResultCard(
      _scrollController.position.context.notificationContext,
      ValueKey('semantic-result-$index'),
    );
  }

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
    final focusBefore = FocusManager.instance.primaryFocus;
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
    _previewSelection = (index: index, item: item, sibling: recordSibling);
    _currentIndex = index;
    widget.tab.previewTarget.value = target;
    // מהכרטיס או מפקד שבו הפוקוס עובר לרשימה, שמנווטת לפי התצוגה המקדימה. לא
    // אם המשתמש עבר בינתיים למקום אחר.
    if (_isTabDisplayed &&
        !isContentCovered(context) &&
        identical(FocusManager.instance.primaryFocus, focusBefore)) {
      _resultsFocusNode.requestFocus();
    }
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

  Future<bool> _copy(
    SemanticResultItem item,
    String snippetHtml,
    SettingsState settings,
    String ref,
  ) {
    final plainText = CopyUtils.applyCopyPreferences(
      text:
          SnippetBuilder.annotatedPlainText(snippetHtml) ??
          utils.stripHtmlIfNeeded(snippetHtml),
      replaceHolyNames: settings.replaceHolyNames,
      holyNameStyle: settings.holyNameStyle,
    );
    final bookName = settings.replaceHolyNames
        ? utils.replaceHolyNames(item.title, style: settings.holyNameStyle)
        : item.title;
    return CopyUtils.copyPlainTextToClipboard(
      CopyUtils.formatTextWithHeaders(
        originalText: plainText,
        copyWithHeaders: settings.copyWithHeaders,
        copyHeaderFormat: settings.copyHeaderFormat,
        bookName: bookName,
        currentPath: CopyUtils.referencePath(
          bookName: bookName,
          reference: ref,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return BlocListener<NavigationBloc, NavigationState>(
      listenWhen: (previous, current) =>
          previous.currentScreen != current.currentScreen,
      listener: (_, _) => _requestContentFocus(),
      child: _platformSupported
          ? _buildScreen(context)
          : Scaffold(
              body: Focus(
                focusNode: _resultsFocusNode,
                child: _emptyState(
                  icon: FluentIcons.info_24_regular,
                  title: context.settingsText('החיפוש אינו זמין כרגע'),
                ),
              ),
            ),
    );
  }

  Widget _buildScreen(BuildContext context) {
    return Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider.value(value: _bloc),
          // מילות החיפוש בסרגל (SearchTermsDisplay) נקראות מ-SearchBloc.
          BlocProvider.value(value: widget.tab.searchBloc),
        ],
        child: BlocConsumer<SemanticResultsBloc, SemanticResultsState>(
          listenWhen: (previous, current) =>
              previous.searchId != current.searchId ||
              !identical(previous.items, current.items),
          listener: (context, state) {
            if (state.status == SemanticResultsStatus.loading) {
              _freshnessResultCount = 0;
              _currentIndex = null;
              _clearPreview();
              if (_scrollController.hasClients) _scrollController.jumpTo(0);
            }
            _warnForStaleResults(state);
          },
          buildWhen: semanticLayoutNeedsRebuild,
          builder: (context, state) {
            final library = context.select<LibraryBloc, Library?>(
              (bloc) => bloc.state.library,
            );
            final loading = state.status == SemanticResultsStatus.loading;
            return SearchResultsLayout(
              tab: widget.tab,
              label: context.settingsText(kSemanticSearchModeLabel),
              hasQuery: widget.tab.options.query.trim().isNotEmpty,
              query: widget.tab.options.query.trim(),
              onEditSearch: _openEditDialog,
              onClosePreview: _closePreview,
              countsBuilder: (context, collapsed) =>
                  _buildResultCounts(context, state, collapsed: collapsed),
              banners: [
                if (state.isDebugPreview) const SemanticDebugPreviewBanner(),
                if (state.onlyLexical) const _OnlyLexicalBanner(),
                if (state.candidateWindowTruncated)
                  _SemanticResultsBanner(
                    key: const ValueKey('semantic-candidate-limit-banner'),
                    message: context.settingsText(
                      'החיפוש הגיע לתקרת 10,000 המועמדים. ייתכנו התאמות נוספות שלא נכללות בתוצאות ובמיון. נסו לצמצם את היקף החיפוש.',
                    ),
                  ),
                if (isWholeLibraryScope(_currentFacets))
                  const _NarrowScopeBanner(),
              ],
              results: LayoutBuilder(
                builder: (context, constraints) {
                  // לחיצה אינה מעבירה פוקוס ב-Flutter; בלעדיו Escape אינו מגיע
                  // לחלונית הצפה וסוגר אותה (כמו בתוצאות החיפוש הרגיל).
                  final body = Listener(
                    onPointerDown: (_) {
                      if (!_resultsFocusNode.hasFocus) {
                        _resultsFocusNode.requestFocus();
                      }
                    },
                    child: Focus(
                      focusNode: _resultsFocusNode,
                      onKeyEvent: _handleResultsKey,
                      child: _buildBody(),
                    ),
                  );
                  if (!searchPreviewAvailable(context)) return body;
                  return _wrapWithPreviewPane(body, constraints);
                },
              ),
              facetPane: SemanticFacetFiltering(
                facetCounts: _facetCounts(state.items, library),
                selectedFacets: _currentFacets,
                scopeFacets: widget.tab.options.facets,
                isLoading: loading,
                hasResults: state.items.isNotEmpty,
                onSetFacet: _setFacet,
                onToggleFacet: _toggleFacet,
                onClearAll: () => unawaited(_narrow(const ['/'], const [])),
                onToggleDimension: _toggleDimension,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildResultCounts(
    BuildContext context,
    SemanticResultsState state, {
    required bool collapsed,
  }) {
    final count = state.items.length;
    final line = context.settingsText(
      'מוצגות כעת {count} תוצאות',
      args: {'count': '$count'},
    );
    final text = Text(
      collapsed ? '$count' : line,
      key: const ValueKey('semantic-results-count'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    return collapsed ? Tooltip(message: line, child: text) : text;
  }

  /// הודעת הכשל של המצב, מתורגמת ועם שם המצב.
  String? _message(String? template) => template == null
      ? null
      : context.settingsText(
          template,
          args: {'name': context.settingsText(kSemanticSearchModeName)},
        );

  Widget _emptyState({
    required IconData icon,
    required String title,
    String? message,
    Widget? action,
  }) {
    return OtzariaEmptyState(
      icon: icon,
      title: title,
      message: message,
      action: action,
    );
  }

  Widget _buildBody() {
    return BlocBuilder<SemanticResultsBloc, SemanticResultsState>(
      builder: (context, state) {
        switch (state.status) {
          case SemanticResultsStatus.initial:
            if (widget.tab.options.query.trim().isNotEmpty) {
              return _emptyState(
                icon: OtzariaIcons.search_in_library_24_regular,
                title: context.settingsText('החיפוש לא הורץ מחדש'),
                message: context.settingsText(
                  'כרטיסייה ששוחזרה או שוכפלה אינה מחפשת מעצמה. לחצו כדי לחפש שוב.',
                ),
                action: ActionButton.recommended(
                  key: const ValueKey('semantic-results-rerun'),
                  text: context.settingsText('לחץ לחיפוש מחדש'),
                  icon: FluentIcons.search_24_regular,
                  onPressed: _rerun,
                ),
              );
            }
            return _emptyState(
              icon: OtzariaIcons.search_in_library_24_regular,
              title: context.settingsText('לא בוצע חיפוש'),
              message: context.settingsText(
                'תארו את העניין שאתם מחפשים ולחצו על "חפש".',
              ),
            );
          case SemanticResultsStatus.loading:
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LoadingIndicator(
                    key: const ValueKey('semantic-results-stage'),
                    message: context.settingsText(switch (state.stage) {
                      SemanticSearchStage.preparing => 'מכין את החיפוש...',
                      SemanticSearchStage.searching => 'מחפש בספרייה...',
                    }),
                  ),
                  ActionButton.neutral(
                    key: const ValueKey('semantic-results-cancel'),
                    text: context.settingsText('עצור'),
                    icon: FluentIcons.dismiss_24_regular,
                    onPressed: () {
                      _resultsFocusNode.requestFocus();
                      _bloc.add(const SemanticSearchCancelRequested());
                    },
                  ),
                ],
              ),
            );
          case SemanticResultsStatus.cancelled:
            return _emptyState(
              icon: FluentIcons.dismiss_circle_24_regular,
              title: context.settingsText('החיפוש הופסק'),
              action: ActionButton.recommended(
                text: context.settingsText('חפש שוב'),
                icon: FluentIcons.arrow_clockwise_24_regular,
                onPressed: _rerun,
              ),
            );
          case SemanticResultsStatus.failed:
            return _emptyState(
              icon: FluentIcons.warning_24_regular,
              title: context.settingsText('החיפוש נכשל'),
              message: _message(state.message),
              action: ActionButton.recommended(
                text: context.settingsText('נסה שוב'),
                icon: FluentIcons.arrow_clockwise_24_regular,
                onPressed: _rerun,
              ),
            );
          case SemanticResultsStatus.unavailable:
            return _emptyState(
              icon: FluentIcons.info_24_regular,
              title: context.settingsText('החיפוש אינו זמין כרגע'),
              message: _message(state.message),
            );
          case SemanticResultsStatus.loaded:
            if (state.items.isEmpty) {
              return _emptyState(
                icon: OtzariaIcons.search_not_found_24_regular,
                title: context.settingsText('אין תוצאות'),
                message: context.settingsText(
                  'נסו לתאר את העניין במילים אחרות או להרחיב את היקף החיפוש.',
                ),
              );
            }
            return _buildList(state);
        }
      },
    );
  }

  void _onPointerScroll() {
    _anchor.clear();
    // החץ הבא מתחיל ממה שהעכבר הביא לתצוגה.
    _currentIndex = null;
  }

  Widget _buildList(SemanticResultsState state) {
    final itemCount = state.items.length + (state.hasMore ? 1 : 0);
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settings) {
        final previewEnabled =
            searchPreviewAvailable(context) && settings.searchShowPreview;
        return ValueListenableBuilder<SearchPreviewTarget?>(
          valueListenable: widget.tab.previewTarget,
          builder: (context, previewTarget, _) => LayoutBuilder(
            builder: (context, listConstraints) {
              _anchor.onWidth(listConstraints.maxWidth);
              return Listener(
                onPointerDown: (_) => _onPointerScroll(),
                onPointerSignal: (_) => _onPointerScroll(),
                onPointerPanZoomStart: (_) => _onPointerScroll(),
                child: SuperListView.builder(
                  controller: _scrollController,
                  listController: _listController,
                  padding: const EdgeInsets.all(16),
                  itemCount: itemCount,
                  itemBuilder: (context, index) {
                    if (index == state.items.length) {
                      return _buildLoadMore(state);
                    }
                    final card = _buildCard(
                      state,
                      index,
                      settings,
                      previewEnabled: previewEnabled,
                      previewTarget: previewTarget,
                    );
                    final trace = _bloc.paintTrace;
                    return trace != null && trace.searchId == state.searchId
                        ? SearchResultPaintProbe(trace: trace, child: card)
                        : card;
                  },
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildLoadMore(SemanticResultsState state) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Column(
            children: [
              if (state.message != null) ...[
                Text(
                  _message(state.message)!,
                  key: const ValueKey('semantic-results-page-error'),
                ),
                const SizedBox(height: 8),
              ],
              ActionButton.neutral(
                key: const ValueKey('semantic-results-more'),
                text: state.message != null
                    ? context.settingsText('נסה שוב')
                    : state.isLoadingMore
                    ? context.settingsText('טוען...')
                    : context.settingsText('טען תוצאות נוספות'),
                isLoading: state.isLoadingMore,
                icon: state.isLoadingMore
                    ? null
                    : FluentIcons.arrow_download_24_regular,
                onPressed: () =>
                    _bloc.add(const SemanticMoreResultsRequested()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCard(
    SemanticResultsState state,
    int index,
    SettingsState settings, {
    required bool previewEnabled,
    required SearchPreviewTarget? previewTarget,
  }) {
    final item = state.items[index];
    final colorScheme = Theme.of(context).colorScheme;
    var reference = item.reference;
    final shownHtml = state.passageHighlights[index] ?? item.snippetHtml;
    var html = shownHtml;
    if (settings.replaceHolyNames) {
      reference = utils.replaceHolyNames(
        reference,
        style: settings.holyNameStyle,
      );
      html = utils.replaceHolyNames(html, style: settings.holyNameStyle);
    }
    final cacheKey = [
      item.id,
      item.segment,
      html.hashCode,
      settings.searchResultsFontSize,
      settings.fontFamily,
      colorScheme.onSurface.toARGB32(),
    ].join('|');
    final spans = _snippetCache.putIfAbsent(cacheKey, () {
      if (_snippetCache.length > 300) _snippetCache.clear();
      final defaultStyle = TextStyle(
        fontSize: settings.searchResultsFontSize,
        fontFamily: AppFonts.renderFontFamily(settings.fontFamily),
        color: colorScheme.onSurface,
        height: 1.5,
      );
      return SnippetBuilder.fromHighlightedHtml(
        html: html,
        defaultStyle: defaultStyle,
        highlightStyle: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: settings.searchResultsFontSize + 2,
          fontFamily: AppFonts.renderFontFamily(settings.fontFamily),
          color: colorScheme.error,
        ),
        markStyle: defaultStyle.copyWith(
          backgroundColor: AppSurfaces.semanticPassageHighlight(colorScheme),
        ),
      );
    });
    final isPreviewed =
        previewEnabled &&
        previewTarget != null &&
        previewTarget.matchesResult(
          filePath: item.filePath,
          segment: item.segment,
          isPdf: item.isPdf,
        );
    return SemanticResultCard(
      key: ValueKey('semantic-result-$index'),
      item: item,
      rank: index + 1,
      titleText: reference,
      snippetSpans: spans,
      vote: state.votes[index],
      isPreviewed: isPreviewed,
      groupIdenticalText: state.options?.groupIdenticalText ?? true,
      showSource: state.options?.includeLexical ?? true,
      onTap: previewEnabled
          ? () => _togglePreviewOf(index, item)
          : () => _openItem(index, SearchFeedbackOpenVia.click),
      onDoubleTap: previewEnabled
          ? () => _openItem(index, SearchFeedbackOpenVia.click)
          : null,
      contentKey: _cardKeys.putIfAbsent(index, GlobalKey.new),
      onKeyEvent: (node, event) => _handleCardKey(
        node,
        event,
        index,
        item,
        showsPreview: previewEnabled && !isPreviewed,
      ),
      onOpenInBackground: () => _openItem(
        index,
        SearchFeedbackOpenVia.background,
        inBackground: true,
      ),
      onVote: (vote) => _bloc.add(
        SemanticVoteToggled(index, vote, searchId: state.searchId),
      ),
      onCopy: () => _copy(item, shownHtml, settings, reference),
      onOpenSibling: (sibling) =>
          _openItem(index, SearchFeedbackOpenVia.click, sibling: sibling),
      onOpenSiblingInBackground: (sibling) => _openItem(
        index,
        SearchFeedbackOpenVia.background,
        inBackground: true,
        sibling: sibling,
      ),
      onPreviewSibling: previewEnabled
          ? (sibling) => unawaited(
              _togglePreview(
                index: index,
                item: item,
                title: sibling.title,
                reference: sibling.reference,
                segment: sibling.segment.toInt(),
                isPdf: sibling.isPdf,
                filePath: sibling.filePath,
                recordSibling: sibling,
              ),
            )
          : null,
    );
  }

  Widget _wrapWithPreviewPane(Widget mainContent, BoxConstraints constraints) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) => p.searchShowPreview != c.searchShowPreview,
      builder: (context, settings) {
        return ValueListenableBuilder<SearchPreviewTarget?>(
          valueListenable: widget.tab.previewTarget,
          builder: (context, target, _) {
            final inBook = _inBookParameters;
            final available = constraints.maxWidth;
            const spec = SidePaneSpecs.searchPreview;
            final minWidth = available < spec.minPaneWidth
                ? available
                : spec.minPaneWidth;
            final maxWidth = (available - spec.dragLeavesForMain!).clamp(
              minWidth,
              available,
            );
            final paneWidth =
                (_previewPaneWidthOverride ??
                        available * spec.defaultPaneFraction!)
                    .clamp(minWidth, maxWidth);
            final isOpen = settings.searchShowPreview && target != null;
            return AdaptiveSidePane(
              isOpen: isOpen,
              alignment: AlignmentDirectional.centerStart,
              mainContent: mainContent,
              paneContent: BookPreviewPanel(
                isOpen: isOpen,
                book: target?.book,
                onClose: _closePreview,
                initialTextIndex: target != null && !target.isPdf
                    ? target.segment
                    : null,
                initialPdfPage: target != null && target.isPdf
                    ? target.segment + 1
                    : null,
                initialTextIsSearchResult: _marksResultLine(
                  _previewSelection?.item,
                ),
                searchText: widget.tab.options.query,
                searchMode: inBook.searchMode,
                searchDistance: inBook.distance,
                matchPolicy: inBook.matchPolicy,
                onOpenInReader: (_, {bool? forcePdf}) {
                  final openTarget = widget.tab.previewTarget.value;
                  if (openTarget == null) return;
                  unawaited(
                    _openLocation(
                      title: openTarget.title,
                      reference: openTarget.reference,
                      segment: openTarget.segment,
                      isPdf: openTarget.isPdf,
                      filePath: openTarget.filePath,
                      marksResultLine: _marksResultLine(
                        _previewSelection?.item,
                      ),
                    ),
                  );
                },
              ),
              paneWidth: paneWidth,
              minPaneWidth: minWidth,
              maxPaneWidth: maxWidth,
              minMainContentWidth:
                  SidePaneSpecs.searchPreview.minMainContentWidth,
              isResizable: true,
              autoHandleResponsiveVisibility: false,
              onPaneWidthChanged: (w) => _previewPaneWidthOverride = w,
              onClose: _closePreview,
            );
          },
        );
      },
    );
  }
}

/// המלצה לצמצם את ההיקף, כשהחיפוש רץ על כל הספרייה.
class _NarrowScopeBanner extends StatelessWidget {
  const _NarrowScopeBanner();

  @override
  Widget build(BuildContext context) => _SemanticResultsBanner(
    key: const ValueKey('semantic-narrow-scope-banner'),
    message: context.settingsText(
      'החיפוש מדויק יותר כשמצמצמים אותו לספרים או לקטגוריות מסוימות.',
    ),
  );
}

/// החלק הסמנטי נכשל, והתוצאות הן התאמות מילוליות בלבד.
class _OnlyLexicalBanner extends StatelessWidget {
  const _OnlyLexicalBanner();

  @override
  Widget build(BuildContext context) => _SemanticResultsBanner(
    key: const ValueKey('semantic-only-lexical-banner'),
    tone: AppInfoBannerTone.error,
    message: context.settingsText(SemanticSearchMessages.onlyLexicalShown),
  );
}

/// באנר מעל התוצאות, עם מרווח מהקצוות כמו כרטיסי התוצאות.
class _SemanticResultsBanner extends StatelessWidget {
  const _SemanticResultsBanner({
    super.key,
    required this.message,
    this.tone = AppInfoBannerTone.info,
  });

  final String message;
  final AppInfoBannerTone tone;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppTokens.spaceSM,
      AppTokens.spaceSM,
      AppTokens.spaceSM,
      0,
    ),
    child: AppInfoBanner(tone: tone, message: message),
  );
}
