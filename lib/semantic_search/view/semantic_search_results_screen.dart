import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

import 'dart:async';

import 'package:otzaria/theme/app_fonts.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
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
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show MergedSibling, SemanticLexicalMode, TextStatus;

part 'semantic_search_result_opening.dart';
part 'semantic_search_results_body.dart';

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
  final FocusNode _resultsFocusNode = FocusNode(skipTraversal: true);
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
  ({int index, SemanticResultItem item})? _previewSelection;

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
    _anchor.dispose();
    _listController.dispose();
    _scrollController.dispose();
    _resultsFocusNode.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients ||
        _scrollController.position.extentAfter > _loadMoreThreshold) {
      return;
    }
    final state = _bloc.state;
    if (state.hasMore && !state.isLoadingMore && state.message == null) {
      _bloc.add(const SemanticMoreResultsRequested());
    }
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
    if (!_platformSupported) {
      return Scaffold(
        body: _emptyState(
          icon: FluentIcons.info_24_regular,
          title: context.settingsText('החיפוש אינו זמין כרגע'),
        ),
      );
    }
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
}
