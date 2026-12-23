import 'package:otzaria/core/windowing/app_window_keys.dart';

import 'dart:async';

import 'package:otzaria/search/view/search_result_rank_badge.dart';
import 'package:otzaria/search/search_paint_trace.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show ListController, SuperSliverList;
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/view/book_preview_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_preview_target.dart';
import 'package:otzaria/search/services/search_result_parasha_resolver.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_snippet_density.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/search/utils/cross_line_result.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/result_text_status.dart';
import 'package:otzaria/search/utils/search_result_copy.dart';
import 'package:otzaria/search/utils/index_freshness_warner.dart';
import 'package:otzaria/search/models/external_search_status.dart';
import 'package:otzaria/search/utils/search_result_book_display.dart';
import 'package:otzaria/search/utils/search_result_opener.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/search/utils/title_break_opportunities.dart';
import 'package:otzaria/search/view/external_search_results_section.dart';
import 'package:otzaria/search/view/personal_notes_results_section.dart';
import 'package:otzaria/search/view/search_result_source_tag.dart';
import 'package:otzaria/search/view/selected_result_anchor.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/utils/ui/context_menu_utils.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/search/view/plugin_search_results_actions.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/copy_feedback.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/middle_click_open.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show MergedSibling, SearchResult, TextStatus;

/// אזור התוצאות של טאב החיפוש — רשימת גלילה אחת לשני המקורות: תוצאות
/// המנוע המובנה, ואיתן (כשספק חיצוני של תוסף פעיל) בלוק התוצאות החיצוניות
/// כ-sliver באותה רשימה ([ExternalSearchResultsSection]) — בלי חלוקת המסך
/// לשני מדורים נפרדים. גם מצבי הריק/טעינה/שגיאה של המנוע מרונדרים כאן,
/// כדי שהבלוק החיצוני יישאר חי ונראה גם כשלמנוע אין מה להציג.
class TantivySearchResults extends StatefulWidget {
  final SearchingTab tab;
  final VoidCallback? onEditSearch;

  @visibleForTesting
  final SearchResultParashaResolver? parashaResolver;

  /// האם לצרף חלונית תצוגה מקדימה לצד הרשימה (רק בפריסה הרחבה). כשפעילה
  /// (יחד עם ההגדרה), לחיצה אחת על תוצאה פותחת/סוגרת תצוגה מקדימה ולחיצה
  /// כפולה פותחת בעיון; אחרת לחיצה אחת פותחת בעיון כרגיל.
  final bool showPreviewPane;

  const TantivySearchResults({
    super.key,
    required this.tab,
    this.onEditSearch,
    this.showPreviewPane = false,
    this.parashaResolver,
  });

  @override
  State<TantivySearchResults> createState() => TantivySearchResultsState();
}

typedef _ResultCard = ({int index, SearchResult result});
typedef _PreviewSelection = ({
  SelectedResultCard card,
  SearchPreviewTarget target,
  _ResultCard? engineCard,
});

class TantivySearchResultsState extends State<TantivySearchResults> {
  static const int _maxUnbrokenWordLength = 12;
  static const double _loadMoreThreshold = 200;
  static const int _snippetCacheCapacity = 300;
  final ScrollController _scrollController = ScrollController();
  final ListController _engineListController = ListController();
  final _snippetCache =
      <
        ({
          String html,
          bool removeNikud,
          bool removeTeamim,
          utils.HolyNameStyle? holyNameStyle,
          TextStyle defaultStyle,
          TextStyle highlightStyle,
          int? focusChars,
        }),
        ({
          String displayHtml,
          List<InlineSpan> spans,
          List<InlineSpan>? focusedSpans,
        })
      >{};

  /// כרטיסים שהורחבו בתצוגת הגזירים (לפי נתיב ומזהה); מתאפס בחיפוש חדש.
  final Set<(String, Object?)> _expandedResults = {};
  final Map<String, SearchResultBookDisplay> _bookDisplays = {};
  final Set<String> _bookDisplayLoads = {};
  bool _isAutoLoadInFlight = false;
  late SearchResultParashaResolver _parashaResolver;
  StreamSubscription<LibraryState>? _parashaCatalogSubscription;
  List<SearchResult>? _pendingParashaResults;
  bool _loadingParashaLabels = false;

  /// חתימת החיפוש האחרון, להבחנה בין חיפוש חדש לטעינת המשך ששומרת גלילה.
  String? _lastSearchSignature;
  String? _lastFacets;
  late SearchState _previewResultsState;

  int _previewRequestId = 0;

  /// רוחב חי של חלונית התצוגה המקדימה בזמן גרירה (לא נשמר בין הפעלות).
  double? _previewPaneWidthOverride;

  /// מוקד לניווט חיצים בין תוצאות כשהתצוגה המקדימה פתוחה.
  final FocusNode _arrowNavFocusNode = FocusNode(
    skipTraversal: true,
    debugLabel: 'searchResultsArrowNav',
  );

  /// מפתחות לכרטיסי התוצאות — לגלילת התוצאה שנבחרה בחיצים אל תחום הנראה.
  final Map<int, GlobalKey> _resultCardKeys = {};

  /// התוצאה שנבחרה נשארת במקומה כשהתצוגה המקדימה נפתחת או נסגרת.
  late final SelectedResultAnchor _anchor;
  _PreviewSelection? _previewSelection;

  /// הגדרות התצוגה של ספר התוצאה; עד שנטענו — הכלליות.
  SearchResultBookDisplay _bookDisplayFor(
    SearchResult result, {
    required bool perBookSettingsEnabled,
  }) {
    final key = '$perBookSettingsEnabled|${result.filePath}';
    final display = _bookDisplays[key];
    if (display != null) return display;
    if (_bookDisplayLoads.add(key)) {
      unawaited(_loadBookDisplay(key, result, perBookSettingsEnabled));
    }
    return SearchResultBookDisplay.general;
  }

  Future<void> _loadBookDisplay(
    String key,
    SearchResult result,
    bool perBookSettingsEnabled,
  ) async {
    SearchResultBookDisplay display;
    try {
      final book = (await widget.tab.searchBloc.resolveBookForIndexedPath(
        result.filePath,
        indexedTitle: result.title,
      )).book;
      display = book == null
          ? SearchResultBookDisplay.general
          : await SearchResultBookDisplay.load(
              book,
              perBookSettingsEnabled: perBookSettingsEnabled,
            );
    } catch (error) {
      debugPrint('Search result display settings: $error');
      display = SearchResultBookDisplay.general;
    }
    if (!mounted) return;
    setState(() => _bookDisplays[key] = display);
  }

  Widget _buildSlowSearchNotice(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const LoadingIndicator(
        message:
            'החיפוש נמשך זמן רב. הגדרות הרחבה רבות, ובמיוחד קידומות, כתיב '
            'מלא/חסר ומרחק גדול, מאריכות אותו.',
      ),
      const SizedBox(height: AppTokens.spaceMD),
      ActionButton.neutral(
        text: 'עצור חיפוש',
        icon: FluentIcons.dismiss_24_regular,
        onPressed: () => context.read<SearchBloc>().add(const StopSearch()),
      ),
    ],
  );

  Widget _buildInformativeEmptyState({
    required IconData icon,
    required String title,
    required String message,
    bool showEditButton = false,
    bool showPluginActions = false,
  }) {
    final editButton = (showEditButton && widget.onEditSearch != null)
        ? ActionButton.recommended(
            text: 'ערוך חיפוש',
            onPressed: widget.onEditSearch!,
            icon: FluentIcons.edit_24_regular,
          )
        : null;
    // OtzariaEmptyState מוסיף רווח לכל action שאינו null, גם כשהוא מרנדר
    // כלום: בלי כפתור עריכה, הווידג'ט מצורף רק כשיש כפתור תוסף להציג.
    final hasPluginActions =
        showPluginActions &&
        editButton == null &&
        PluginSearchResultsActions.hasActions(
          PluginSearchDialogRegistry.instance,
          widget.tab.searchBloc.state,
        );
    // scrollable: false — הרכיב מוצג בתוך sliver (SliverFillRemaining או
    // SliverToBoxAdapter ב-CustomScrollView), ושם הגלילה מנוהלת מבחוץ. עטיפה
    // ב-SingleChildScrollView/LayoutBuilder הייתה שוברת חישוב intrinsics.
    return OtzariaEmptyState(
      scrollable: false,
      icon: icon,
      title: title,
      message: message,
      action: showPluginActions && (editButton != null || hasPluginActions)
          ? PluginSearchResultsActions(
              tab: widget.tab,
              layout: PluginSearchResultsActionsLayout.inline,
              leading: [?editButton],
            )
          : editButton,
    );
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    _anchor = SelectedResultAnchor(_scrollController);
    // אתחול החתימה מה-state הנוכחי כדי שהשינוי הראשון (למשל טעינת המשך בטאב
    // חיפוש משוחזר) לא ייחשב בטעות ל"חיפוש חדש" ויאפס את הגלילה.
    final searchState = context.read<SearchBloc>().state;
    _previewResultsState = searchState;
    _lastSearchSignature = _searchSignature(searchState);
    _lastFacets = searchState.currentFacets.join('|');
    _initializeParashaResolver();
    final libraryBloc = context.read<LibraryBloc?>();
    if (libraryBloc != null) {
      var previous = libraryBloc.state;
      _parashaCatalogSubscription = libraryBloc.stream.listen((state) {
        final completed =
            LibraryState.reloadCompleted(previous, state) ||
            !identical(previous.library, state.library);
        previous = state;
        if (!mounted ||
            !completed ||
            state.isLoading ||
            state.error != null ||
            state.library == null ||
            _parashaResolver.isCatalogCurrent) {
          return;
        }
        setState(() {});
        _queueParashaLabels(context.read<SearchBloc>().state.results);
      });
    }
    _queueParashaLabels(searchState.results);
  }

  void _initializeParashaResolver() {
    _parashaResolver =
        widget.parashaResolver ??
        SearchResultParashaResolver(
          resolveBook: (path, {required indexedTitle}) => widget.tab.searchBloc
              .resolveBookForIndexedPath(path, indexedTitle: indexedTitle),
        );
  }

  @override
  void didUpdateWidget(covariant TantivySearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    // בקשת תצוגה שעוד ממתינה לפתרון הספר שייכת למצב התצוגה שבו נלחצה: מעבר
    // סף התצוגה (גם הלוך וחזור) מבטל אותה, והתצוגה נפתחת רק מלחיצה במצב הנוכחי.
    if (oldWidget.showPreviewPane != widget.showPreviewPane) {
      _previewRequestId++;
    }
    if (oldWidget.tab != widget.tab ||
        oldWidget.parashaResolver != widget.parashaResolver) {
      _parashaResolver.dispose();
      _initializeParashaResolver();
      _queueParashaLabels(context.read<SearchBloc>().state.results);
    }
  }

  void _queueParashaLabels(List<SearchResult> results) {
    _pendingParashaResults = results;
    _parashaResolver.cancelPending();
    if (!_loadingParashaLabels) unawaited(_loadParashaLabels());
  }

  Future<void> _loadParashaLabels() async {
    _loadingParashaLabels = true;
    try {
      while (mounted && _pendingParashaResults != null) {
        final results = _pendingParashaResults!;
        _pendingParashaResults = null;
        final changed = await _parashaResolver.load(results);
        if (!mounted) return;
        if (!_parashaResolver.isCatalogCurrent) {
          _pendingParashaResults ??= context.read<SearchBloc>().state.results;
        }
        if (changed) setState(() {});
      }
    } finally {
      _loadingParashaLabels = false;
    }
  }

  /// חתימת חיפוש: זהה בין chunks של אותו חיפוש ובטעינת המשך, ומשתנה בכל
  /// הגדרה שמריצה חיפוש מחדש. הסינון בעץ אינו חלק ממנה ונבדק בנפרד.
  String _searchSignature(SearchState state) {
    final config = state.configuration;
    return '${state.searchQuery} ${config.sortBy} ${config.searchMode} '
        '${config.distance} ${config.resultGrouping}';
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) {
      return;
    }

    if (_scrollController.position.extentAfter > _loadMoreThreshold) {
      return;
    }

    _maybeLoadMore();
  }

  void _maybeLoadMore() {
    if (!mounted || _isAutoLoadInFlight) {
      return;
    }

    final state = context.read<SearchBloc>().state;
    // במצב איחוד הרשימה נספרת בקבוצות — displayTotal מחזיר totalGroups.
    final hasMoreResults = state.hasMoreEngineResults;

    if (state.isLoading || !hasMoreResults) {
      return;
    }

    _isAutoLoadInFlight = true;
    context.read<SearchBloc>().add(
      LoadMoreResults(
        customSpacing: widget.tab.spacingValues,
        alternativeWords: widget.tab.alternativeWords,
        searchOptions: widget.tab.effectiveSearchOptions(
          query: context.read<SearchBloc>().state.searchQuery,
        ),
        negativeCustomSpacing: widget.tab.negativeSpacingValues,
        negativeAlternativeWords: widget.tab.negativeAlternativeWords,
        negativeSearchOptions: widget.tab.effectiveNegativeSearchOptions(
          query: context.read<SearchBloc>().state.negativeQuery,
        ),
      ),
    );
  }

  String _formatTitleForWrapping(String title) {
    return title.split(' ').map(_insertBreakOpportunities).join(' ');
  }

  String _insertBreakOpportunities(String word) =>
      insertGraphemeBreakOpportunities(word, _maxUnbrokenWordLength);

  @override
  void dispose() {
    unawaited(_parashaCatalogSubscription?.cancel());
    _pendingParashaResults = null;
    _parashaResolver.dispose();
    _scrollController.removeListener(_handleScroll);
    _anchor.dispose();
    _engineListController.dispose();
    _scrollController.dispose();
    _arrowNavFocusNode.dispose();
    super.dispose();
  }

  /// Enter ללא מקשי עזר (גם ב-numpad).
  static bool _isPlainEnter(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    return (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
        !keyboard.isControlPressed &&
        !keyboard.isShiftPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed;
  }

  /// התוצאה שמוצגת עכשיו בתצוגה המקדימה; null כשאין תצוגה מקדימה, או
  /// כשהסינון הסתיר את התוצאה והחלונית מבקשת לבחור (אין מה לפתוח).
  SearchPreviewTarget? _shownPreviewTarget() {
    if (!widget.showPreviewPane ||
        !context.read<SettingsBloc>().state.searchShowPreview) {
      return null;
    }
    final target = widget.tab.previewTarget.value;
    if (target == null ||
        identical(target, widget.tab.filteredOutPreview.value)) {
      return null;
    }
    return target;
  }

  /// פותח בעיון את התוצאה שבתצוגה המקדימה: הכפתור "פתח" שבחלונית, וגם Enter
  /// פעם שנייה על תוצאה שכבר מוצגת.
  void _openPreviewTarget() {
    final openTarget = widget.tab.previewTarget.value;
    if (openTarget == null) return;
    final external = openTarget.openInReader;
    if (external != null) {
      external();
      return;
    }
    _openResultLocation(
      title: openTarget.title,
      reference: openTarget.reference,
      segment: openTarget.segment,
      isPdf: openTarget.isPdf,
      filePath: openTarget.filePath,
      effectiveOptions: widget.tab.effectiveSearchOptions(
        query: widget.tab.searchBloc.state.searchQuery,
      ),
      continuesToNextLine: openTarget.continuesToNextLine,
    );
  }

  /// Enter על הכרטיס שכבר מוצג פותח את הספר. Enter על פקד בכרטיס מפעיל את הפקד.
  KeyEventResult _handleCardKey(
    FocusNode node,
    KeyEvent event,
    SearchResult result,
    int index,
  ) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (!_isPlainEnter(event)) {
      return _handleArrowNavKey(node, event, cardIndex: index);
    }
    final target = _shownPreviewTarget();
    if (target == null ||
        !node.children.any((child) => child.hasPrimaryFocus) ||
        !target.matchesResult(
          filePath: result.filePath,
          segment: result.segment.toInt(),
          isPdf: result.isPdf,
        )) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _openPreviewTarget();
    return KeyEventResult.handled;
  }

  /// כשהתצוגה פתוחה הרשימה מנווטת לפיה, ובמצב סגור הכרטיס הממוקד קובע את המיקום.
  KeyEventResult _handleArrowNavKey(
    FocusNode node,
    KeyEvent event, {
    int? cardIndex,
  }) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (_isPlainEnter(event)) {
      if (!node.hasPrimaryFocus || _shownPreviewTarget() == null) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) _openPreviewTarget();
      return KeyEventResult.handled;
    }
    final isDown = event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!isDown && event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final target = widget.tab.previewTarget.value;
    final isPreviewing =
        target != null &&
        widget.showPreviewPane &&
        context.read<SettingsBloc>().state.searchShowPreview;
    if (isPreviewing ? cardIndex != null : cardIndex == null) {
      return KeyEventResult.ignored;
    }
    final results = widget.tab.searchBloc.state.results;
    // תוצאה חיצונית (או sibling מאוחד) אינה ברשימה הראשית — אין ממנה ניווט.
    final currentIndex = isPreviewing
        ? results.indexWhere(
            (r) => target.matchesResult(
              filePath: r.filePath,
              segment: r.segment.toInt(),
              isPdf: r.isPdf,
            ),
          )
        : cardIndex!;
    if (currentIndex < 0) return KeyEventResult.ignored;
    final nextIndex = currentIndex + (isDown ? 1 : -1);
    // בלי תצוגה מקדימה חץ מעלה מהתוצאה הראשונה יוצא מהרשימה כמו קודם.
    if (nextIndex < 0) {
      return isPreviewing ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (nextIndex >= results.length) {
      _maybeLoadMore();
      return KeyEventResult.handled;
    }
    if (!isPreviewing) {
      _ensureResultVisible(
        nextIndex,
        forward: isDown,
        focusResult: results[nextIndex],
      );
      return KeyEventResult.handled;
    }
    final next = results[nextIndex];
    _togglePreview(
      card: (index: nextIndex, result: next),
      title: next.title,
      reference: next.reference,
      segment: next.segment.toInt(),
      isPdf: next.isPdf,
      filePath: next.filePath,
      continuesToNextLine: next.continuesToNextLine,
    );
    _ensureResultVisible(nextIndex, forward: isDown);
    return KeyEventResult.handled;
  }

  /// PageDown/PageUp — גלילת הרשימה במסך: ה-`ScrollAction` של Flutter מחפש
  /// Scrollable מעל הפוקוס, והפוקוס כאן יושב מעל הרשימה (issue #4966).
  KeyEventResult _handleResultsKey(FocusNode node, KeyEvent event) {
    final isPageDown = event.logicalKey == LogicalKeyboardKey.pageDown;
    if (!isPageDown && event.logicalKey != LogicalKeyboardKey.pageUp) {
      return _handleArrowNavKey(node, event);
    }
    final keyboard = HardwareKeyboard.instance;
    // צירופים (Ctrl+PageDown וכו') שמורים לקיצורים.
    if (event is KeyUpEvent ||
        keyboard.isControlPressed ||
        keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        !_scrollController.hasClients) {
      return KeyEventResult.ignored;
    }
    _anchor.clear();
    animatePageScroll(_scrollController.position, forward: isPageDown);
    return KeyEventResult.handled;
  }

  /// מסגרת הכרטיס ([ResultCardFrame]) שמעל [cardContext]; null כשלא נבנה.
  static RenderObject? _cardFrameRenderObject(BuildContext? cardContext) {
    BuildContext? frameContext;
    cardContext?.visitAncestorElements((ancestor) {
      if (ancestor.widget is! ResultCardFrame) return true;
      frameContext = ancestor;
      return false;
    });
    return frameContext?.findRenderObject();
  }

  static bool _containsCard(SearchState state, _ResultCard card) =>
      card.index < state.results.length &&
      identical(state.results[card.index], card.result);

  SelectedResultCard _engineAnchorCard(_ResultCard card) {
    final bloc = widget.tab.searchBloc;
    final query = bloc.state.executedQuery;
    return (
      list: _engineListController,
      index: card.index,
      findRenderObject: () =>
          _cardFrameRenderObject(_resultCardKeys[card.index]?.currentContext),
      isCurrent: () =>
          identical(widget.tab.searchBloc, bloc) &&
          identical(bloc.state.executedQuery, query) &&
          _containsCard(bloc.state, card),
    );
  }

  void _anchorResult(
    SelectedResultCard card,
    SearchPreviewTarget? expectedTarget,
  ) {
    _anchor.keep(
      card,
      isCurrent: () =>
          identical(widget.tab.previewTarget.value, expectedTarget),
    );
  }

  /// סוגר את התצוגה המקדימה ושומר את מיקום הכרטיס אם הוא גלוי.
  void closePreview() {
    final selection = _previewSelection;
    final target = widget.tab.previewTarget.value;
    _clearPreview();
    if (selection != null && identical(selection.target, target)) {
      _anchorResult(selection.card, null);
    }
  }

  void _showPreview(
    SearchPreviewTarget target,
    SelectedResultCard card, {
    _ResultCard? engineCard,
  }) {
    if (widget.tab.previewTarget.value == null) {
      _anchorResult(card, target);
    } else {
      _anchor.clear();
    }
    _previewSelection = (card: card, target: target, engineCard: engineCard);
    widget.tab.previewTarget.value = target;
  }

  /// גולל את הכרטיס שנבחר אל תחום הנראה: גלילה מינימלית, ובלבד שראש
  /// הכרטיס (הכותרת) נראה גם כשהכרטיס גבוה מהחלון.
  void _ensureResultVisible(
    int index, {
    required bool forward,
    int retriesLeft = 3,
    SearchResult? focusResult,
  }) {
    if (!_scrollController.hasClients) return;
    if (focusResult != null) {
      final results = widget.tab.searchBloc.state.results;
      if (index >= results.length || !identical(results[index], focusResult)) {
        return;
      }
    }
    final position = _scrollController.position;
    final cardContext = _resultCardKeys[index]?.currentContext;
    final renderObject = _cardFrameRenderObject(cardContext);
    final viewport = renderObject == null
        ? null
        : RenderAbstractViewport.maybeOf(renderObject);
    if (renderObject == null || viewport == null) {
      if (retriesLeft <= 0) return;
      // הכרטיס טרם נבנה (מחוץ ל-cacheExtent) — צעד גלילה לכיוונו בונה אותו.
      final step = position.viewportDimension * 0.8;
      final target = (position.pixels + (forward ? step : -step)).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (target == position.pixels) return;
      _scrollController.jumpTo(target);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _ensureResultVisible(
            index,
            forward: forward,
            retriesLeft: retriesLeft - 1,
            focusResult: focusResult,
          );
        }
      });
      return;
    }
    if (focusResult != null) {
      Focus.of(cardContext!, createDependency: false).requestFocus();
    }
    final revealTop = viewport.getOffsetToReveal(renderObject, 0.0).offset;
    final revealBottom = viewport.getOffsetToReveal(renderObject, 1.0).offset;
    final double target;
    if (revealBottom > revealTop || position.pixels > revealTop) {
      // כרטיס גבוה מהחלון, או כרטיס שמעל החלון — מיישרים את ראשו לראש החלון.
      target = revealTop;
    } else if (position.pixels < revealBottom) {
      target = revealBottom;
    } else {
      return;
    }
    AppMotion.scrollPosition(
      position,
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      AppTokens.animFast,
    );
  }

  /// לחיצה אחת על תוצאה: כשהתצוגה המקדימה פעילה — טוגל שלה (לחיצה חוזרת
  /// על אותה תוצאה סוגרת); אחרת — פתיחה בעיון כמו לחיצה כפולה.
  void _handleResultTap({
    required bool previewEnabled,
    required _ResultCard card,
    required String title,
    required String reference,
    required int segment,
    required bool isPdf,
    required String filePath,
    required Map<String, Map<String, bool>> effectiveOptions,
    bool continuesToNextLine = false,
  }) {
    if (previewEnabled) {
      _togglePreview(
        card: card,
        title: title,
        reference: reference,
        segment: segment,
        isPdf: isPdf,
        filePath: filePath,
        continuesToNextLine: continuesToNextLine,
      );
      return;
    }
    _openResultLocation(
      title: title,
      reference: reference,
      segment: segment,
      isPdf: isPdf,
      filePath: filePath,
      effectiveOptions: effectiveOptions,
      continuesToNextLine: continuesToNextLine,
    );
  }

  /// תוצאת התצוגה המקדימה שאינה ברשימה המסוננת מסומנת ב-
  /// [SearchingTab.filteredOutPreview]. תוצאה חיצונית נבדקת במדור שלה.
  void _syncFilteredOutPreview(SearchState state) {
    final target = widget.tab.previewTarget.value;
    if (target == null || target.openInReader != null || state.isLoading) {
      return;
    }
    widget.tab.filteredOutPreview.value = _inFilteredResults(state, target)
        ? null
        : target;
  }

  /// התוצאה ברשימה (גם בתוך קבוצה מאוחדת), או בספר שבתוך הסינון כשנותרו
  /// תוצאות לטעינה.
  bool _inFilteredResults(SearchState state, SearchPreviewTarget target) {
    final selection = _previewSelection;
    final engineCard = selection?.engineCard;
    if ((engineCard != null &&
            identical(selection?.target, target) &&
            _containsCard(state, engineCard)) ||
        _hasLoadedResult(
          state,
          filePath: target.filePath,
          segment: target.segment,
          isPdf: target.isPdf,
        )) {
      return true;
    }
    if (!state.isCounting && !state.hasMoreEngineResults) {
      return false;
    }
    for (final prefix in const ['/author/', '/era/', '/base']) {
      final selected = state.currentFacets
          .where(
            (facet) =>
                FacetHelper.isDimensionFacet(facet) && facet.startsWith(prefix),
          )
          .toSet();
      final matched = target.matchedDimensionFacets.where(
        (facet) => facet.startsWith(prefix),
      );
      // OR בתוך ממד: רק הסרת הממד או הרחבת בחירתו מוכיחות שהספר עדיין מתאים.
      if (selected.isNotEmpty &&
          (matched.isEmpty || !matched.every(selected.contains))) {
        return false;
      }
    }
    final bookFacet = FacetHelper.buildBookFacet(
      FacetHelper.resolveCategoryPath(target.book),
      target.book,
    );
    final categories = FacetHelper.categoryFacetsOf(state.currentFacets);
    return categories.isEmpty ||
        categories.any((facet) => SearchBloc.facetContains(facet, bookFacet));
  }

  bool _hasLoadedResult(
    SearchState state, {
    required String filePath,
    required int segment,
    required bool isPdf,
  }) {
    bool matches(String path, BigInt index, bool pdf) =>
        path == filePath && index.toInt() == segment && pdf == isPdf;
    return state.results.any(
      (result) =>
          matches(result.filePath, result.segment, result.isPdf) ||
          result.merged.any((s) => matches(s.filePath, s.segment, s.isPdf)),
    );
  }

  void _clearPreview() {
    _previewRequestId++;
    _previewSelection = null;
    _anchor.clear();
    widget.tab.previewTarget.value = null;
  }

  Future<void> _togglePreview({
    required _ResultCard card,
    required String title,
    required String reference,
    required int segment,
    required bool isPdf,
    required String filePath,
    bool continuesToNextLine = false,
  }) async {
    final requestId = ++_previewRequestId;
    final bloc = widget.tab.searchBloc;
    final current = widget.tab.previewTarget.value;
    if (current != null &&
        current.matchesResult(
          filePath: filePath,
          segment: segment,
          isPdf: isPdf,
        )) {
      closePreview();
      return;
    }

    final dimensions =
        _containsCard(_previewResultsState, card) ||
            _hasLoadedResult(
              _previewResultsState,
              filePath: filePath,
              segment: segment,
              isPdf: isPdf,
            )
        ? List<String>.unmodifiable(
            FacetHelper.dimensionFacetsOf(_previewResultsState.currentFacets),
          )
        : const <String>[];
    // אותו אימות זהות כמו בפתיחה בעיון — אינדקס לא מסונכרן לא מציג ספר שגוי.
    final resolution = await bloc.resolveBookForIndexedPath(
      filePath,
      indexedTitle: title,
    );
    if (!mounted ||
        requestId != _previewRequestId ||
        !identical(bloc, widget.tab.searchBloc) ||
        !identical(widget.tab.previewTarget.value, current) ||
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
      matchedDimensionFacets: dimensions,
      continuesToNextLine: continuesToNextLine,
    );
    _showPreview(target, _engineAnchorCard(card), engineCard: card);
    _syncFilteredOutPreview(widget.tab.searchBloc.state);
    // לחיצה אינה מעבירה פוקוס ב-Flutter — בלי זה החיצים לא מגיעים לאזור.
    _arrowNavFocusNode.requestFocus();
  }

  /// פתיחת מיקום של תוצאה (או של תוצאה מאוחדת) בטאב קריאה — נתיב קוד
  /// משותף ללחיצה על כרטיס ראשי וללחיצה על שורת sibling בקבוצה מאוחדת.
  Future<void> _openResultLocation({
    required String title,
    required String reference,
    required int segment,
    required bool isPdf,
    required String filePath,
    required Map<String, Map<String, bool>> effectiveOptions,
    bool inBackground = false,
    bool continuesToNextLine = false,
  }) async {
    // המפתח משמר את זהות הספר (ספר אישי מול רשמי בעל אותה כותרת), והכותרת
    // מאמתת אותו: אינדקס שאינו מסונכרן ממפה את המפתח לספר אחר לגמרי.
    final resolution = await widget.tab.searchBloc.resolveBookForIndexedPath(
      filePath,
      indexedTitle: title,
    );
    if (!mounted) return;
    if (resolution.isStale) {
      UiSnack.showError(LibraryMessages.searchResultIndexOutOfDate);
      return;
    }
    final resolvedBook = resolution.book;

    // השאילתה שבוצעה בפועל — לא הטקסט שבתיבה, שהמשתמש עשוי היה לערוך בלי
    // לחפש; searchText שגוי היה גורר הדגשה של מחרוזת שהתוצאה לא נמצאה בה.
    final appliedQuery = widget.tab.searchBloc.state.searchQuery;
    final rawQuery = appliedQuery.trim().isNotEmpty
        ? appliedQuery
        : widget.tab.queryController.text;
    await openSearchResultInReader(
      context,
      resolvedBook: resolvedBook,
      title: title,
      reference: reference,
      segment: segment,
      isPdf: isPdf,
      filePath: filePath,
      searchText: rawQuery,
      searchOptions: effectiveOptions,
      alternativeWords: widget.tab.alternativeWords,
      spacingValues: widget.tab.spacingValues,
      inBook: _inBookParameters(rawQuery, effectiveOptions),
      inBackground: inBackground,
      continuesToNextLine: continuesToNextLine,
    );
  }

  /// פרמטרי החיפוש בספר לתוצאה של [query] — אותם בפתיחה בעיון ובתצוגה
  /// המקדימה, כדי ששתיהן יזהו את אותן התאמות (issue #1147).
  InBookSearchParameters _inBookParameters(
    String query,
    Map<String, Map<String, bool>> searchOptions,
  ) {
    final configuration = widget.tab.searchBloc.state.configuration;
    // אין זיהוי "שאילתת רגקס": המנוע מנקה מטא-תווים ב-sanitize_query, ולכן
    // שאילתה בלי אפשרויות מיוחדות תמיד ליטרלית וניתנת לחיפוש פשוט בספר.
    return InBookSearchRouting.resolveForReadingTab(
      searchMode: configuration.searchMode,
      distance: configuration.distance,
      searchOptions: searchOptions,
      alternativeWords: widget.tab.alternativeWords,
      spacingValues: widget.tab.spacingValues,
      matchPolicy: configuration.matchPolicyWithSpacing(
        widget.tab.spacingValues,
        query: query,
      ),
    );
  }

  /// ספר שהמנוע מצא בו שורה שהשתנתה מאז האינדוקס עובר לבדיקת הטריות. בזה
  /// אחר זה: כל בדיקה טוענת ספר שלם, והמטמון של הבודק חוסך את החוזרות.
  Future<void> _warnForStaleResults(List<SearchResult> results) async {
    final staleBooks = <String, String>{
      for (final result in results)
        if (result.textStatus == TextStatus.stale && !result.isPdf)
          result.filePath: result.title,
    };
    for (final MapEntry(key: filePath, value: title) in staleBooks.entries) {
      final resolution = await widget.tab.searchBloc.resolveBookForIndexedPath(
        filePath,
        indexedTitle: title,
      );
      if (!mounted) return;
      final book = resolution.book;
      if (book is TextBook) {
        await IndexFreshnessWarner.instance.warnIfContentDrifted(
          book,
          indexingBloc: context.read<IndexingBloc?>(),
          window: AppWindowKeys.of(context),
        );
      }
    }
  }

  /// עוטף את אזור התוצאות בחלונית התצוגה המקדימה (בפריסה הרחבה בלבד).
  Widget _wrapWithPreviewPane(Widget mainContent, BoxConstraints constraints) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) => p.searchShowPreview != c.searchShowPreview,
      builder: (context, settings) {
        return ListenableBuilder(
          listenable: Listenable.merge([
            widget.tab.previewTarget,
            widget.tab.filteredOutPreview,
          ]),
          builder: (context, _) {
            final target = widget.tab.previewTarget.value;
            // תוצאה שהסינון הסתיר: החלונית נשארת, ובמקום התוכן בקשה לבחור.
            final shown = identical(target, widget.tab.filteredOutPreview.value)
                ? null
                : target;
            final previewQuery = widget.tab.searchBloc.state.searchQuery;
            final previewOptions = widget.tab.effectiveSearchOptions(
              query: previewQuery,
            );
            final previewParameters = _inBookParameters(
              previewQuery,
              previewOptions,
            );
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
                book: shown?.book,
                onClose: closePreview,
                initialTextIndex: shown != null && !shown.isPdf
                    ? shown.segment
                    : null,
                initialTextContinuesToNextLine:
                    shown?.continuesToNextLine ?? false,
                initialPdfPage: shown != null && shown.isPdf
                    ? shown.segment + 1
                    : null,
                emptyMessage: context.settingsText('בחר תוצאה לתצוגה מקדימה'),
                searchText: widget.tab.searchBloc.state.searchQuery,
                searchOptions: previewOptions,
                alternativeWords: widget.tab.alternativeWords,
                spacingValues: widget.tab.spacingValues,
                searchMode: previewParameters.searchMode,
                searchDistance: previewParameters.distance,
                matchPolicy: previewParameters.matchPolicy,
                onOpenInReader: (_, {bool? forcePdf}) => _openPreviewTarget(),
              ),
              paneWidth: paneWidth,
              minPaneWidth: minWidth,
              maxPaneWidth: maxWidth,
              minMainContentWidth:
                  SidePaneSpecs.searchPreview.minMainContentWidth,
              isResizable: true,
              autoHandleResponsiveVisibility: false,
              onPaneWidthChanged: (w) => _previewPaneWidthOverride = w,
              onClose: closePreview,
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constrains) {
        // רק סביב הרשימה: חץ שנלחץ בתוך התצוגה המקדימה גולל אותה (issue #5145).
        // לחיצה אינה מעבירה פוקוס ב-Flutter — בלי זה המקשים לא מגיעים לאזור.
        final resultsArea = Listener(
          onPointerDown: (_) {
            _anchor.clear();
            if (!_arrowNavFocusNode.hasFocus) _arrowNavFocusNode.requestFocus();
          },
          onPointerSignal: (_) => _anchor.clear(),
          onPointerPanZoomStart: (_) => _anchor.clear(),
          child: Focus(
            focusNode: _arrowNavFocusNode,
            onKeyEvent: _handleResultsKey,
            child: _buildListenerArea(),
          ),
        );
        if (!widget.showPreviewPane) return resultsArea;
        return _wrapWithPreviewPane(resultsArea, constrains);
      },
    );
  }

  Widget _buildListenerArea() {
    return LayoutBuilder(
      builder: (context, constrains) {
        _anchor.onWidth(constrains.maxWidth);
        return BlocListener<SearchBloc, SearchState>(
          listenWhen: (previous, current) =>
              previous.isLoading != current.isLoading ||
              previous.isCounting != current.isCounting ||
              !identical(previous.results, current.results) ||
              previous.totalResults != current.totalResults ||
              previous.totalGroups != current.totalGroups ||
              previous.searchQuery != current.searchQuery ||
              previous.currentFacets.join('|') !=
                  current.currentFacets.join('|'),
          listener: (context, state) {
            _queueParashaLabels(state.results);
            // שינוי הגדרות עשוי להקדים את החלפת התוצאות; הוא אינו מוכיח התאמה.
            if (!identical(state.results, _previewResultsState.results)) {
              _previewResultsState = state;
            }
            if (!state.isLoading) {
              _isAutoLoadInFlight = false;
            }

            // רק חיפוש חדש או סינון אחר מאפסים גלילה; מקטעים ועמודי המשך
            // שומרים מיקום.
            final signature = _searchSignature(state);
            final facets = state.currentFacets.join('|');
            if (signature != _lastSearchSignature) {
              // חיפוש חדש מחליף את התוצאות ולכן סוגר את התצוגה המקדימה; בסינון
              // בעץ החלונית נשארת (ראו _syncFilteredOutPreview).
              _clearPreview();
            }
            if (signature != _lastSearchSignature || facets != _lastFacets) {
              _anchor.clear();
              _expandedResults.clear();
              _lastSearchSignature = signature;
              _lastFacets = facets;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _scrollController.hasClients) {
                  _scrollController.jumpTo(0);
                }
              });
            }

            _syncFilteredOutPreview(state);

            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _handleScroll();
              }
            });
            unawaited(_warnForStaleResults(state.results));
          },
          child: BlocBuilder<SearchBloc, SearchState>(
            // השדות שהרשימה מציגה; "איתור ספר" וספירות העץ אינם ביניהם.
            buildWhen: (previous, current) =>
                !identical(previous.results, current.results) ||
                !identical(previous.configuration, current.configuration) ||
                previous.isLoading != current.isLoading ||
                previous.isSlowSearch != current.isSlowSearch ||
                previous.searchStopped != current.searchStopped ||
                previous.searchQuery != current.searchQuery ||
                previous.negativeQuery != current.negativeQuery ||
                previous.totalResults != current.totalResults ||
                previous.totalGroups != current.totalGroups ||
                previous.errorMessage != current.errorMessage ||
                !identical(previous.executedQuery, current.executedQuery) ||
                previous.resultsTruncated != current.resultsTruncated,
            builder: (context, state) {
              return _buildResultsContent(state, constrains);
            },
          ),
        );
      },
    );
  }

  Widget _buildResultsContent(SearchState state, BoxConstraints constrains) {
    if (!_parashaResolver.isCatalogCurrent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_parashaResolver.isCatalogCurrent) {
          _queueParashaLabels(context.read<SearchBloc>().state.results);
        }
      });
    }
    // רשימת גלילה אחת לשני המקורות: הבלוק החיצוני הוא sliver באותו
    // CustomScrollView, ולכן כל מצבי המנוע (כולל ריק/טעינה/שגיאה) מרונדרים
    // אף הם כ-slivers — אחרת הבלוק החיצוני היה יורד מהעץ יחד עם הרשימה.
    return ValueListenableBuilder<ExternalSearchStatus?>(
      valueListenable: widget.tab.externalSearchStatus,
      builder: (context, externalStatus, _) {
        return BlocBuilder<SettingsBloc, SettingsState>(
          buildWhen: (p, c) => p.externalResultsFirst != c.externalResultsFirst,
          builder: (context, settings) {
            // ה-key שומר את ה-State כשהמדור נודד בין ראש הרשימה לסופה
            // ("קודמות/מאוחרות"): בלעדיו המדור נבנה מחדש ויורה חיפוש חיצוני.
            final externalSliver = ExternalSearchResultsSection(
              key: const ValueKey('external-results-sliver'),
              tab: widget.tab,
              showPreviewPane: widget.showPreviewPane,
              onShowPreview: _showPreview,
              onClosePreview: closePreview,
            );
            final showNotes =
                state.executedQuery?.query.trim().isNotEmpty ?? false;
            final engineSlivers = _buildEngineSlivers(
              state,
              hasExternal: externalStatus != null || showNotes,
            );
            final notesSlivers = [
              if (showNotes)
                PersonalNotesResultsSection(
                  key: const ValueKey('personal-notes-results-sliver'),
                  snapshot: state.executedQuery,
                  onCountChanged: widget.tab.publishPersonalNotesCount,
                ),
            ];
            final scrollView = CustomScrollView(
              key: PageStorageKey(widget.tab),
              controller: _scrollController,
              // מיקום הבלוק החיצוני נשלט בהגדרה "קודמות/מאוחרות"
              // (ExternalResultsPositionControl): כברירת מחדל אחרי תוצאות
              // המנוע — כמו הקטגוריה "עוד מ<מקור>" בסוף עץ הקטגוריות.
              slivers: settings.externalResultsFirst
                  ? [externalSliver, ...notesSlivers, ...engineSlivers]
                  : [...notesSlivers, ...engineSlivers, externalSliver],
            );
            if (!state.resultsTruncated || state.results.isEmpty) {
              return scrollView;
            }
            // תוצאות חלקיות: מציגים באנר קבוע מעל הרשימה.
            return Column(
              children: [
                _buildTruncatedBanner(),
                Expanded(child: scrollView),
              ],
            );
          },
        );
      },
    );
  }

  /// מצב-מנוע שממלא את שארית המסך כשאין מקור חיצוני (המראה המקורי), ונשאר
  /// קומפקטי כשיש — אחרת הוא היה דוחק את הבלוק החיצוני אל מחוץ למסך.
  Widget _engineStateSliver(Widget child, {required bool hasExternal}) =>
      hasExternal
      ? SliverToBoxAdapter(child: child)
      : SliverFillRemaining(hasScrollBody: false, child: child);

  List<Widget> _buildEngineSlivers(
    SearchState state, {
    required bool hasExternal,
  }) {
    if (state.isLoading && state.results.isEmpty) {
      return [
        _engineStateSliver(
          Padding(
            padding: const EdgeInsets.all(AppTokens.spaceLG),
            child: state.isSlowSearch
                ? _buildSlowSearchNotice(context)
                : const LoadingIndicator(),
          ),
          hasExternal: hasExternal,
        ),
      ];
    }
    if (state.searchQuery.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _buildInformativeEmptyState(
            icon: OtzariaIcons.search_24_regular,
            title: 'לא בוצע חיפוש',
            message: 'הקלד מילות חיפוש ולחץ על כפתור "חפש" כדי להתחיל.',
          ),
        ),
      ];
    }
    if (state.hasNoSelectedFacets) {
      return [
        _engineStateSliver(
          _buildInformativeEmptyState(
            icon: FluentIcons.filter_dismiss_24_regular,
            title: 'לא נבחרו קטגוריות',
            message: 'בחר קטגוריה אחת לפחות כדי לבצע חיפוש.',
          ),
          hasExternal: hasExternal,
        ),
      ];
    }
    if (state.results.isEmpty) {
      // הבחנה בין חיפוש ריק לגיטימי לבין כשל בחיפוש: אם errorMessage קיים,
      // תקלת מנוע (או FFI) הסתיימה בלי תוצאות — מציגים את ההודעה בצבע שגיאה
      // במקום "אין תוצאות" המטעה.
      if (state.errorMessage != null) {
        return [
          _engineStateSliver(
            OtzariaErrorState(
              scrollable: false,
              title: state.errorMessage!,
              actions: [
                if (widget.onEditSearch != null)
                  ActionButton.recommended(
                    text: 'ערוך חיפוש',
                    onPressed: widget.onEditSearch!,
                    icon: FluentIcons.edit_24_regular,
                  ),
              ],
            ),
            hasExternal: hasExternal,
          ),
        ];
      }
      if (state.searchStopped) {
        return [
          _engineStateSliver(
            _buildInformativeEmptyState(
              icon: FluentIcons.warning_24_regular,
              title: 'החיפוש הופסק',
              message:
                  'כדי שיסתיים מהר יותר, אפשר להוריד הגדרות הרחבה (קידומות, '
                  'סיומות, כתיב מלא/חסר, שגיאות כתיב), להקטין את המרחק בין '
                  'המילים או לצמצם את הקטגוריות.',
              showEditButton: true,
            ),
            hasExternal: hasExternal,
          ),
        ];
      }
      // חריגה מתקציב ההרחבות במנוע שהצטמצמה לאפס תוצאות: "אין תוצאות" מטעה
      // כאן, כי החיפוש לא נבדק במלואו.
      if (state.resultsTruncated) {
        return [
          _engineStateSliver(
            _buildInformativeEmptyState(
              icon: FluentIcons.warning_24_regular,
              title: 'הגעת למגבלת אפשרויות החיפוש',
              message:
                  'שילוב הגדרות ההרחבה (קידומות, סיומות, שגיאות כתיב וכד׳) יצר '
                  'יותר מדי אפשרויות עבור המנוע. נסה להוריד חלק מהגדרות החיפוש '
                  'או לצמצם את מילות החיפוש.',
              showEditButton: true,
            ),
            hasExternal: hasExternal,
          ),
        ];
      }
      return [
        _engineStateSliver(
          _buildInformativeEmptyState(
            icon: OtzariaIcons.search_not_found_24_regular,
            title: 'אין תוצאות',
            message: 'נסה להרחיב קטגוריות, לשנות מצב חיפוש או לעדכן את מילות החיפוש.',
            showEditButton: true,
            showPluginActions: true,
          ),
          hasExternal: hasExternal,
        ),
      ];
    }
    return [
      _buildEngineListSliver(state),
      // אחרי התוצאות האחרונות: המשך החיפוש בתוסף שהצהיר resultsAction.
      if (!state.hasMoreEngineResults)
        SliverToBoxAdapter(
          child: PluginSearchResultsActions(
            tab: widget.tab,
            layout: PluginSearchResultsActionsLayout.inline,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          ),
        ),
    ];
  }

  Widget _buildEngineListSliver(SearchState state) {
    // (במצב איחוד הספירה היא בקבוצות — displayTotal).
    final hasMoreResults = state.hasMoreEngineResults;
    final showInlineLoadingIndicator =
        state.isLoading && state.results.isNotEmpty && !hasMoreResults;
    final showLoadMoreButton = hasMoreResults;

    // אפשרויות אפקטיביות זהות לכל איטם ב-build הנוכחי -
    // מחשבים פעם אחת מחוץ ל-itemBuilder כדי לחסוך עבודה
    final effectiveOptions = widget.tab.effectiveSearchOptions(
      query: state.searchQuery,
    );

    final trace = widget.tab.searchBloc.paintTrace;
    return SliverPadding(
      // צדדים צרים: המרווח בין התוצאות לחלונית הניווט ולתצוגה המקדימה כבר כולל
      // את מרווח החלונית עצמה.
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceSM,
        vertical: 16,
      ),
      // SliverList בונה בקפיצה בפס הגלילה כל כרטיס שבדרך (#4766).
      sliver: SuperSliverList.builder(
        listController: _engineListController,
        itemCount:
            state.results.length +
            ((showInlineLoadingIndicator || showLoadMoreButton) ? 1 : 0),
        itemBuilder: (context, index) {
          // האיטם האחרון מציג אינדיקטור טעינה בזמן הזרמה,
          // או כפתור pagination כשיש עוד תוצאות בשרת.
          if (index == state.results.length) {
            // כשהבלוק החיצוני יושב אחרי תוצאות המנוע, "מרחק מתחתית הגלילה"
            // כבר אינו מודד את סוף תוצאות המנוע — לכן עצם הופעת האיטם האחרון
            // בטווח הבנייה מפעילה טעינת-המשך (בנוסף ל-listener של הגלילה).
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _maybeLoadMore();
            });
            if (showInlineLoadingIndicator) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16.0),
                child: Center(
                  child: Column(
                    children: [
                      LoadingIndicator(),
                      SizedBox(height: 8),
                      Text('טוען תוצאות...'),
                    ],
                  ),
                ),
              );
            }

            final remainingText =
                'טען תוצאות נוספות (${state.pageableTotal - state.results.length})';
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16.0),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: ActionButton.neutral(
                    text: state.isLoading ? 'טוען...' : remainingText,
                    onPressed: () {
                      context.read<SearchBloc>().add(
                        LoadMoreResults(
                          customSpacing: widget.tab.spacingValues,
                          alternativeWords: widget.tab.alternativeWords,
                          searchOptions: effectiveOptions,
                          negativeCustomSpacing:
                              widget.tab.negativeSpacingValues,
                          negativeAlternativeWords:
                              widget.tab.negativeAlternativeWords,
                          negativeSearchOptions: widget.tab
                              .effectiveNegativeSearchOptions(
                                query: state.negativeQuery,
                              ),
                        ),
                      );
                    },
                    isLoading: state.isLoading,
                    icon: state.isLoading
                        ? null
                        : FluentIcons.arrow_download_24_regular,
                  ),
                ),
              ),
            );
          }
          final result = state.results[index];
          final card = BlocBuilder<SettingsBloc, SettingsState>(
            builder: (context, settingsState) {
              final colorScheme = Theme.of(context).colorScheme;
              final previewEnabled =
                  widget.showPreviewPane && settingsState.searchShowPreview;
              final copyTitleText = settingsState.replaceHolyNames
                  ? utils.replaceHolyNames(
                      result.reference,
                      style: settingsState.holyNameStyle,
                    )
                  : result.reference;
              String titleText = _parashaResolver.referenceFor(
                path: result.filePath,
                title: result.title,
                segment: result.segment.toInt(),
                reference: result.reference,
                textStatus: result.textStatus,
                isPdf: result.isPdf,
              );
              if (settingsState.replaceHolyNames) {
                titleText = utils.replaceHolyNames(
                  titleText,
                  style: settingsState.holyNameStyle,
                );
              }
              // ניקוד, טעמים ושמות קודש כמו בספר; הסרת פיסוק אינה חלה על ה-HTML של המנוע.
              final profile = _bookDisplayFor(
                result,
                perBookSettingsEnabled: settingsState.enablePerBookSettings,
              ).profile(settingsState.textDisplayPolicy);
              final fontFamily = AppFonts.renderFontFamily(
                settingsState.fontFamily,
              );
              final density = settingsState.searchSnippetDensity;
              final snippetLines = density == SearchSnippetDensity.singleLine
                  ? 1
                  : settingsState.searchSnippetLines;
              final snippetKey = (
                html: result.text,
                removeNikud: profile.removeNikud,
                removeTeamim: profile.removeTeamim,
                holyNameStyle: profile.replaceHolyNames
                    ? profile.holyNameStyle
                    : null,
                defaultStyle: TextStyle(
                  fontSize: settingsState.searchResultsFontSize,
                  fontFamily: fontFamily,
                  color: colorScheme.onSurface,
                  height: 1.5,
                ),
                highlightStyle: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: settingsState.searchResultsFontSize,
                  fontFamily: fontFamily,
                  color: colorScheme.error,
                ),
                // כמה תווים יישארו לפני ההתאמה הראשונה בגזיר המקוצר.
                focusChars: density.isCompact
                    ? (snippetLines == 1 ? 30 : 60)
                    : null,
              );
              final snippet = _snippetCache.putIfAbsent(snippetKey, () {
                var displayHtml = utils.removeMarks(
                  snippetKey.html,
                  nikud: snippetKey.removeNikud,
                  teamim: snippetKey.removeTeamim,
                );
                final holyNameStyle = snippetKey.holyNameStyle;
                if (holyNameStyle != null) {
                  displayHtml = utils.replaceHolyNames(
                    displayHtml,
                    style: holyNameStyle,
                  );
                }
                final spans = SnippetBuilder.fromHighlightedHtml(
                  html: displayHtml,
                  defaultStyle: snippetKey.defaultStyle,
                  highlightStyle: snippetKey.highlightStyle,
                );
                final focusChars = snippetKey.focusChars;
                return (
                  displayHtml: displayHtml,
                  spans: spans,
                  focusedSpans: focusChars == null
                      ? null
                      : SnippetBuilder.focusOnFirstHighlight(
                          spans,
                          isHighlight: (style) =>
                              style?.color == snippetKey.highlightStyle.color,
                          leadingChars: focusChars,
                        ),
                );
              });
              final expandKey = (result.filePath, result.id);
              if (_snippetCache.length > _snippetCacheCapacity) {
                _snippetCache.remove(_snippetCache.keys.first);
              }
              final wrappedTitleText = _formatTitleForWrapping(titleText);

              return ValueListenableBuilder<SearchPreviewTarget?>(
                valueListenable: widget.tab.previewTarget,
                builder: (context, previewTarget, child) {
                  final isPreviewed =
                      previewEnabled &&
                      previewTarget != null &&
                      previewTarget.matchesResult(
                        filePath: result.filePath,
                        segment: result.segment.toInt(),
                        isPdf: result.isPdf,
                      );
                  return ResultCardFrame(
                    isPreviewed: isPreviewed,
                    compact: density.isCompact,
                    child: child!,
                  );
                },
                child: SearchResultOpenInNewTabRegion(
                  onOpenInBackground: () => _openResultLocation(
                    title: result.title,
                    reference: result.reference,
                    segment: result.segment.toInt(),
                    isPdf: result.isPdf,
                    filePath: result.filePath,
                    effectiveOptions: effectiveOptions,
                    inBackground: true,
                    continuesToNextLine: result.continuesToNextLine,
                  ),
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (node, event) =>
                        _handleCardKey(node, event, result, index),
                    child: InkWell(
                      onTap: () => _handleResultTap(
                        previewEnabled: previewEnabled,
                        card: (index: index, result: result),
                        title: result.title,
                        reference: result.reference,
                        segment: result.segment.toInt(),
                        isPdf: result.isPdf,
                        filePath: result.filePath,
                        effectiveOptions: effectiveOptions,
                        continuesToNextLine: result.continuesToNextLine,
                      ),
                      onDoubleTap: previewEnabled
                          ? () => _openResultLocation(
                              title: result.title,
                              reference: result.reference,
                              segment: result.segment.toInt(),
                              isPdf: result.isPdf,
                              filePath: result.filePath,
                              effectiveOptions: effectiveOptions,
                              continuesToNextLine: result.continuesToNextLine,
                            )
                          : null,
                      borderRadius: AppTokens.borderRadiusAll,
                      child: EngineResultCard(
                        key: _resultCardKeys.putIfAbsent(index, GlobalKey.new),
                        result: result,
                        rank: index + 1,
                        titleText: titleText,
                        wrappedTitleText: wrappedTitleText,
                        snippetSpans: snippet.spans,
                        focusedSnippetSpans: snippet.focusedSpans,
                        density: density,
                        snippetLines: snippetLines,
                        expanded: _expandedResults.contains(expandKey),
                        onToggleExpanded: () => setState(() {
                          if (!_expandedResults.remove(expandKey)) {
                            _expandedResults.add(expandKey);
                          }
                        }),
                        externalSearchStatus: widget.tab.externalSearchStatus,
                        groupingMode: state.resultGrouping,
                        onCopy: !hasCopyableResultText(result)
                            ? null
                            : () => copySearchResultText(
                                result: result,
                                rawHtml: snippet.displayHtml,
                                titleText: copyTitleText,
                                settingsState: settingsState,
                              ),
                        referenceForSibling: (sibling) {
                          final reference = _parashaResolver.referenceFor(
                            path: sibling.filePath,
                            title: sibling.title,
                            segment: sibling.segment.toInt(),
                            reference: sibling.reference,
                            textStatus: null,
                            isPdf: sibling.isPdf,
                          );
                          return settingsState.replaceHolyNames
                              ? utils.replaceHolyNames(
                                  reference,
                                  style: settingsState.holyNameStyle,
                                )
                              : reference;
                        },
                        onOpenSibling: (sibling) => _openResultLocation(
                          title: sibling.title,
                          reference: sibling.reference,
                          segment: sibling.segment.toInt(),
                          isPdf: sibling.isPdf,
                          filePath: sibling.filePath,
                          effectiveOptions: effectiveOptions,
                        ),
                        onOpenSiblingInBackground: (sibling) =>
                            _openResultLocation(
                              title: sibling.title,
                              reference: sibling.reference,
                              segment: sibling.segment.toInt(),
                              isPdf: sibling.isPdf,
                              filePath: sibling.filePath,
                              effectiveOptions: effectiveOptions,
                              inBackground: true,
                            ),
                        onPreviewSibling: previewEnabled
                            ? (sibling) => _togglePreview(
                                card: (index: index, result: result),
                                title: sibling.title,
                                reference: sibling.reference,
                                segment: sibling.segment.toInt(),
                                isPdf: sibling.isPdf,
                                filePath: sibling.filePath,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              );
            },
          );
          return index == 0 && trace != null
              ? SearchResultPaintProbe(trace: trace, child: card)
              : card;
        },
      ),
    );
  }

  Widget _buildTruncatedBanner() {
    return const Padding(
      padding: EdgeInsets.fromLTRB(
        AppTokens.spaceSM,
        AppTokens.spaceSM,
        AppTokens.spaceSM,
        0,
      ),
      child: AppInfoBanner(
        tone: AppInfoBannerTone.warning,
        message:
            'ייתכן שהתוצאות חלקיות: החיפוש הגיע למגבלת העיבוד. '
            'נסו לכבות הרחבות מילים או לפשט את החיפוש.',
      ),
    );
  }
}

/// תוצאת חיפוש שנפתחת בכרטיסייה חדשה ברקע מתפריט ההקשר או בלחיצת גלגל.
class SearchResultOpenInNewTabRegion extends StatelessWidget {
  const SearchResultOpenInNewTabRegion({
    super.key,
    required this.onOpenInBackground,
    required this.child,
  });

  final VoidCallback onOpenInBackground;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AppContextMenuRegion(
      menuBuilder: (_, _) => [
        AppContextMenuEntry(
          label: kOpenInNewTabLabel,
          icon: FluentIcons.tab_add_24_regular,
          onTap: onOpenInBackground,
        ),
      ],
      child: MiddleClickOpen(onMiddleClick: onOpenInBackground, child: child),
    );
  }
}

String _mergedCountText(ResultGroupingMode mode, int count) => switch (mode) {
  ResultGroupingMode.sameSection => 'נמצאו $count תוצאות בטווח זה',
  ResultGroupingMode.identicalText => 'מופיע ב-$count מקומות',
  ResultGroupingMode.none => 'נמצאו $count תוצאות',
};

/// חיווי "תוצאות מאוחדות" בתחתית כרטיס: מונה שנפתח לשאר חברות הקבוצה,
/// ולחיצה על שורה פותחת את המיקום כמו תוצאה ראשית.
class MergedSiblingsSection extends StatefulWidget {
  const MergedSiblingsSection({
    super.key,
    required this.mergedCount,
    required this.siblings,
    required this.groupingMode,
    required this.onOpenSibling,
    required this.onOpenSiblingInBackground,
    this.onPreviewSibling,
    this.referenceForSibling,
  });

  /// גודל הקבוצה כולה (כולל הנציג המוצג בכרטיס).
  final int mergedCount;

  /// שאר חברות הקבוצה (עד התקרה במנוע — ייתכן ש-mergedCount גדול יותר).
  final List<MergedSibling> siblings;

  final ResultGroupingMode groupingMode;
  final ValueChanged<MergedSibling> onOpenSibling;

  /// "פתח בכרטיסייה חדשה" (תפריט הקשר / לחיצת גלגל) על שורת sibling.
  final ValueChanged<MergedSibling> onOpenSiblingInBackground;

  /// כשהתצוגה המקדימה פעילה: לחיצה אחת על שורה עוברת לכאן (טוגל תצוגה)
  /// ולחיצה כפולה פותחת בעיון; null = לחיצה אחת פותחת בעיון כרגיל.
  final ValueChanged<MergedSibling>? onPreviewSibling;
  final String Function(MergedSibling)? referenceForSibling;

  @override
  State<MergedSiblingsSection> createState() => _MergedSiblingsSectionState();
}

class _MergedSiblingsSectionState extends State<MergedSiblingsSection> {
  bool _expanded = false;

  String get _badgeText =>
      _mergedCountText(widget.groupingMode, widget.mergedCount);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // כמה חברות קבוצה נחתכו בתקרת המנוע ואינן זמינות כקישורים.
    final hiddenCount = widget.mergedCount - widget.siblings.length - 1;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: AppTokens.borderRadiusAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 4.0,
                vertical: 2.0,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    FluentIcons.layer_24_regular,
                    size: 16,
                    color: colorScheme.secondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _badgeText,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.secondary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded
                        ? FluentIcons.chevron_up_16_regular
                        : FluentIcons.chevron_down_16_regular,
                    size: 16,
                    color: colorScheme.secondary,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final sibling in widget.siblings)
                    SearchResultOpenInNewTabRegion(
                      onOpenInBackground: () =>
                          widget.onOpenSiblingInBackground(sibling),
                      child: InkWell(
                        onTap: () =>
                            (widget.onPreviewSibling ?? widget.onOpenSibling)
                                .call(sibling),
                        onDoubleTap: widget.onPreviewSibling != null
                            ? () => widget.onOpenSibling(sibling)
                            : null,
                        borderRadius: AppTokens.borderRadiusAll,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4.0,
                            vertical: 4.0,
                          ),
                          child: Text(
                            '${sibling.title} — '
                            '${widget.referenceForSibling?.call(sibling) ?? sibling.reference}',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.primary,
                            ),
                            textAlign: TextAlign.start,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  if (hiddenCount > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4.0,
                        vertical: 4.0,
                      ),
                      child: Text(
                        'ועוד $hiddenCount תוצאות…',
                        style: TextStyle(
                          fontSize: 13,
                          fontStyle: FontStyle.italic,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// כרטיס תוצאה של המנוע: דירוג, כותרת (עם תגית מקור והעתקה), קטע מודגש,
/// והתוצאות שאוחדו אליו. הלחיצה והתצוגה המקדימה אצל הרשימה.
class EngineResultCard extends StatelessWidget {
  const EngineResultCard({
    super.key,
    required this.result,
    required this.rank,
    required this.titleText,
    required this.wrappedTitleText,
    required this.snippetSpans,
    required this.externalSearchStatus,
    required this.groupingMode,
    required this.onCopy,
    required this.onOpenSibling,
    required this.onOpenSiblingInBackground,
    required this.onPreviewSibling,
    this.referenceForSibling,
    this.focusedSnippetSpans,
    this.density = SearchSnippetDensity.regular,
    this.snippetLines = defaultSearchSnippetLines,
    this.expanded = false,
    this.onToggleExpanded,
  });

  final SearchResult result;
  final int rank;

  /// הכותרת אחרי החלפת שמות קודש.
  final String titleText;
  final String wrappedTitleText;
  final List<InlineSpan> snippetSpans;

  /// הגזיר המקוצר סביב ההתאמה הראשונה, לתצוגת הגזירים;
  /// null — [snippetSpans] כמו שהם.
  final List<InlineSpan>? focusedSnippetSpans;

  /// צפיפות הכרטיס; בתצוגה רגילה הכרטיס מוצג במלואו.
  final SearchSnippetDensity density;

  /// כמה שורות הגזיר תופס כשהכרטיס מכווץ.
  final int snippetLines;

  /// כרטיס מורחב בתצוגת הגזירים מציג את כל הטקסט ואת התוצאות שאוחדו אליו.
  final bool expanded;
  final VoidCallback? onToggleExpanded;
  final ValueListenable<ExternalSearchStatus?> externalSearchStatus;

  /// ריפוד מצומצם לכרטיס בתצוגת הגזירים ובשורה האחת.
  static const EdgeInsets _compactPadding = EdgeInsets.symmetric(
    horizontal: AppTokens.spaceSM,
    vertical: AppTokens.spaceXS,
  );
  final ResultGroupingMode groupingMode;

  /// null: אין טקסט להעתקה, והכפתור מושבת.
  final Future<bool> Function()? onCopy;
  final ValueChanged<MergedSibling> onOpenSibling;
  final ValueChanged<MergedSibling> onOpenSiblingInBackground;
  final ValueChanged<MergedSibling>? onPreviewSibling;
  final String Function(MergedSibling)? referenceForSibling;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final secondaryLineStyle = TextStyle(
      fontSize: 13,
      color: colorScheme.onSurfaceVariant,
    );
    final compact = density.isCompact;
    final collapsed = compact && !expanded;
    final textUnavailable = isResultTextUnavailable(result);
    final expandButton = compact && onToggleExpanded != null
        ? _CardIconButton(
            icon: expanded
                ? FluentIcons.chevron_up_24_regular
                : FluentIcons.chevron_down_24_regular,
            tooltip: expanded ? 'צמצם גזיר' : 'הרחב גזיר',
            onPressed: onToggleExpanded,
          )
        : null;
    final copyButton = CopyFeedbackBuilder(
      copyIdentity: (result.filePath, result.id),
      onCopy: onCopy,
      builder: (context, icon, onPressed) => _CardIconButton(
        icon: icon,
        animated: true,
        tooltip: 'העתק טקסט',
        onPressed: onPressed,
      ),
    );
    // כרטיס מכווץ מסתיר את רשימת המאוחדים, ולכן מציג את מספרם.
    final mergedButton = collapsed && result.mergedCount > 1
        ? ActionButton.ghost(
            text: '${result.mergedCount}',
            icon: FluentIcons.layer_24_regular,
            tooltip: _mergedCountText(groupingMode, result.mergedCount),
            onPressed: onToggleExpanded,
          )
        : null;
    final maxSnippetLines = density == SearchSnippetDensity.singleLine
        ? 1
        : snippetLines;
    final snippetText = textUnavailable
        ? Text(
            unavailableResultText,
            style: secondaryLineStyle,
            maxLines: collapsed ? maxSnippetLines : null,
            overflow: collapsed ? TextOverflow.ellipsis : null,
          )
        : _SnippetRichText(
            // בשורה אחת צרה ההקשר שלפני ההתאמה מתקצר, כדי שלא תיחתך.
            refocus: collapsed && maxSnippetLines == 1
                ? (leadingChars) => SnippetBuilder.focusOnFirstHighlight(
                    snippetSpans,
                    isHighlight: (style) => style?.color == colorScheme.error,
                    leadingChars: leadingChars,
                  )
                : null,
            textAlign: collapsed ? TextAlign.start : TextAlign.justify,
            maxLines: collapsed ? maxSnippetLines : null,
            overflow: collapsed ? TextOverflow.ellipsis : TextOverflow.clip,
            text: TextSpan(
              style: TextStyle(
                fontSize: 16,
                color: colorScheme.onSurface,
                height: 1.5,
              ),
              children: collapsed
                  ? (focusedSnippetSpans ?? snippetSpans)
                  : snippetSpans,
            ),
          );

    // שורה אחת צפופה: שם הספר והמיקום, ואחריהם הגזיר עד סוף השורה.
    if (collapsed && density == SearchSnippetDensity.singleLine) {
      return Padding(
        padding: _compactPadding,
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              SearchResultRankBadge(rank: rank),
              const SizedBox(width: AppTokens.spaceSM),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.3,
                ),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: result.title,
                        style: TextStyle(
                          fontSize: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.fontSize,
                          fontWeight: FontWeight.bold,
                          color: colorScheme.primary,
                        ),
                      ),
                      if (wrappedTitleText.isNotEmpty)
                        TextSpan(
                          text: ' · $wrappedTitleText',
                          style: secondaryLineStyle,
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppTokens.spaceSM),
              Expanded(child: snippetText),
              ?mergedButton,
              ?expandButton,
              copyButton,
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: compact ? _compactPadding : AppTokens.cardPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // מספר התוצאה בראש שורת הכותרת, ולא בעמודה משלו: הכותרת
              // המשנית והקטע מתחתיו נפרשים לכל רוחב הכרטיס.
              SearchResultRankBadge(rank: rank),
              const SizedBox(width: AppTokens.spaceSM),
              if (result.isPdf)
                Padding(
                  // תוכן התוצאות תמיד RTL: end הוא הצד שבין האייקון לכותרת.
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Icon(
                    OtzariaIcons.book_pdf_24_regular,
                    size: AppTokens.iconSM,
                    color: Theme.of(
                      context,
                    ).colorScheme.primary,
                  ),
                ),
              Expanded(
                child: Text(
                  result.title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(
                      context,
                    ).colorScheme.primary,
                  ),
                  textAlign: TextAlign.start,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // תגית מקור מול ספק חיצוני; בלי מדור
              // חיצוני היא רק גוזלת רוחב משם הספר.
              ValueListenableBuilder<ExternalSearchStatus?>(
                valueListenable: externalSearchStatus,
                builder: (context, status, _) => status == null
                    ? const SizedBox(width: 4)
                    : const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(width: 8),
                          SearchResultSourceTag(
                            label: 'אוצריא',
                          ),
                          SizedBox(width: 4),
                        ],
                      ),
              ),
              ?mergedButton,
              ?expandButton,
              copyButton,
            ],
          ),
          if (wrappedTitleText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                wrappedTitleText,
                style: secondaryLineStyle,
                textAlign: TextAlign.start,
                softWrap: true,
                maxLines: compact ? 1 : 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          SizedBox(height: compact ? AppTokens.spaceXS : 8),
          // הטקסט שנמצא
          snippetText,
          if (result.continuesToNextLine && !textUnavailable && !collapsed)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                crossLineResultNote,
                style: secondaryLineStyle,
              ),
            ),
          // תוצאות שאוחדו לכרטיס זה (במצב איחוד תוצאות)
          if (result.mergedCount > 1 && !collapsed)
            MergedSiblingsSection(
              mergedCount: result.mergedCount,
              siblings: result.merged,
              groupingMode: groupingMode,
              onOpenSibling: onOpenSibling,
              onOpenSiblingInBackground: onOpenSiblingInBackground,
              onPreviewSibling: onPreviewSibling,
              referenceForSibling: referenceForSibling,
            ),
        ],
      ),
    );
  }
}

/// טקסט הגזיר. עם [refocus] מספר התווים שלפני ההתאמה נגזר מהרוחב הפנוי.
class _SnippetRichText extends StatelessWidget {
  const _SnippetRichText({
    required this.text,
    required this.textAlign,
    required this.maxLines,
    required this.overflow,
    this.refocus,
  });

  final TextSpan text;
  final TextAlign textAlign;
  final int? maxLines;
  final TextOverflow overflow;
  final List<InlineSpan> Function(int leadingChars)? refocus;

  Widget _build(BuildContext context, TextSpan span) => RichText(
    textScaler: MediaQuery.textScalerOf(context),
    textAlign: textAlign,
    maxLines: maxLines,
    overflow: overflow,
    text: span,
  );

  @override
  Widget build(BuildContext context) {
    final refocus = this.refocus;
    if (refocus == null) return _build(context, text);
    return LayoutBuilder(
      builder: (context, constraints) {
        // כשליש מהשורה לפני ההתאמה, ולכל היותר 30 תווים.
        final charWidth = MediaQuery.textScalerOf(context).scale(24);
        final leading = (constraints.maxWidth / charWidth).floor().clamp(0, 30);
        return _build(
          context,
          TextSpan(style: text.style, children: refocus(leading)),
        );
      },
    );
  }
}

/// כפתור אייקון קטן בשורת הכותרת של כרטיס תוצאה (העתקה, הרחבה).
class _CardIconButton extends StatelessWidget {
  const _CardIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.animated = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// אייקון שמתחלף באנימציה (משוב ההעתקה).
  final bool animated;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: animated
          ? AnimatedSwapIcon(icon, size: AppTokens.iconSM)
          : Icon(icon, size: AppTokens.iconSM),
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      onPressed: onPressed,
    );
  }
}
