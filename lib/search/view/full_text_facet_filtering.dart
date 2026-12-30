import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/external_search_summary.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/theme/app_tokens.dart';

class SearchFacetFiltering extends StatefulWidget {
  final SearchingTab tab;

  /// לחיצה על קטגוריה או ספר שכבר בתוך הסינון גוללת אליהם את התוצאות במקום
  /// לסנן מחדש (#7625).
  final ValueChanged<String>? onScrollToFacet;

  const SearchFacetFiltering({
    super.key,
    required this.tab,
    this.onScrollToFacet,
  });

  @override
  State<SearchFacetFiltering> createState() => _SearchFacetFilteringState();
}

class _SearchFacetFilteringState extends State<SearchFacetFiltering>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final TextEditingController _filterQuery = TextEditingController();
  final Map<String, bool> _expansionState = {};
  String _treeFilterQuery = '';

  @override
  void dispose() {
    _filterQuery.dispose();
    super.dispose();
  }

  void _clearFilter() {
    _filterQuery.clear();
    context.read<SearchBloc>().add(ClearFilter());
  }

  @override
  void initState() {
    _filterQuery.text = context.read<SearchBloc>().state.filterQuery ?? '';
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restorePersistedDimensions();
    });
  }

  /// שחזור הבחירה הממדית השמורה לטאב "נקי" בלבד: אם כבר רץ חיפוש (או שה-state
  /// כבר נושא ממדים) לא דורסים את ההיקף שנקבע לו.
  void _restorePersistedDimensions() {
    if (!mounted) return;
    final persisted = SearchScopePreferences.loadDimensionFacets();
    if (persisted.isEmpty) return;

    final searchBloc = context.read<SearchBloc>();
    final state = searchBloc.state;
    if (state.searchQuery.isNotEmpty || state.isLoading) return;
    if (FacetHelper.dimensionFacetsOf(state.currentFacets).isNotEmpty) return;

    final categories = FacetHelper.categoryFacetsOf(state.currentFacets);
    final effectiveCategories = categories.isEmpty ? const ['/'] : categories;
    final sortedDimensions = persisted.toList()..sort();
    searchBloc.add(
      SetFacetsWithoutSearch([...effectiveCategories, ...sortedDimensions]),
    );
  }

  /// כל שינוי בשדה מפורסם ל-bloc, גם מחיקה לתו בודד: העץ נבנה מחדש רק
  /// בתגובה ל-emit, ולכן דילוג על אורך שאינו מסנן היה משאיר אותו מסונן
  /// לפי הטקסט הקודם.
  void _onQueryChanged(String query) {
    context.read<SearchBloc>().add(UpdateFilterQuery(query));
  }

  void _handleFacetToggle(BuildContext context, String facet) {
    final searchBloc = context.read<SearchBloc>();
    final state = searchBloc.state;
    final dimensionFacets = FacetHelper.dimensionFacetsOf(state.currentFacets);
    if (dimensionFacets.isEmpty) {
      if (state.currentFacets.contains(facet)) {
        searchBloc.add(RemoveFacet(facet));
      } else {
        searchBloc.add(AddFacet(facet));
      }
      return;
    }

    // סינון מקומי לפי קטגוריות אינו מכיר את סמנטיקת ה-AND של הממדים;
    // לכן בחירה ממדית נשלחת למנוע.
    final categories = FacetHelper.categoryFacetsOf(state.currentFacets);
    final selectedFacets = SearchBloc.intersectFacetWithScope(
      facet,
      FacetHelper.categoryFacetsOf(state.searchScopeFacets),
    );
    if (selectedFacets.every(categories.contains)) {
      categories.removeWhere(selectedFacets.contains);
    } else {
      // כמו AddFacet: הקטגוריה מחליפה את השורש או את ההורה שנבחר (#7625).
      categories
        ..removeWhere(
          (c) => selectedFacets.any((f) => SearchBloc.facetContains(c, f)),
        )
        ..addAll(selectedFacets);
    }
    if (categories.isEmpty) {
      categories.addAll(FacetHelper.categoryFacetsOf(state.searchScopeFacets));
    }
    _dispatchCategoriesWithDimensions(
      searchBloc,
      categories,
      dimensionFacets,
      keepScope: true,
    );
  }

  void _setFacet(BuildContext context, String facet) {
    final searchBloc = context.read<SearchBloc>();
    final state = searchBloc.state;
    // מחוץ לסינון הנוכחי אין לאן לגלול. קטגוריות סינתטיות (הערות, ספק
    // חיצוני) אינן בספירות המנוע ואינן ברשימת התוצאות.
    final scrollToFacet = widget.onScrollToFacet;
    if (scrollToFacet != null &&
        facet != '/' &&
        (state.facetCounts[facet] ?? 0) > 0 &&
        FacetHelper.categoryFacetsOf(
          state.currentFacets,
        ).any((selected) => SearchBloc.facetContains(selected, facet))) {
      setState(() => _expansionState[facet] = true);
      scrollToFacet(facet);
      return;
    }
    final normalizedParameters = SearchQueryBuilder.normalizeParametersForMode(
      state.configuration.searchMode,
      customSpacing: widget.tab.spacingValues,
      alternativeWords: widget.tab.alternativeWords,
      searchOptions: widget.tab.effectiveSearchOptions(
        query: state.searchQuery,
      ),
    );

    final dimensionFacets = FacetHelper.dimensionFacetsOf(state.currentFacets);
    if (dimensionFacets.isEmpty) {
      searchBloc.add(
        SetFacet(
          facet,
          customSpacing: normalizedParameters.customSpacing,
          alternativeWords: normalizedParameters.alternativeWords,
          searchOptions: normalizedParameters.searchOptions,
        ),
      );
      return;
    }

    // גם בחירת אב של ספר נשארת בתוך ההיקף שעליו מחושבים מנייני העץ.
    final categories = SearchBloc.intersectFacetWithScope(
      facet,
      FacetHelper.categoryFacetsOf(state.searchScopeFacets),
    );
    _dispatchCategoriesWithDimensions(
      searchBloc,
      categories,
      dimensionFacets,
      keepScope: true,
    );
  }

  /// שולח קטגוריות יחד עם הממדים הפעילים ומריץ מחדש דרך המנוע: סינון מקומי
  /// לפי קטגוריות היה מתעלם מהממדים.
  void _dispatchCategoriesWithDimensions(
    SearchBloc searchBloc,
    List<String> categories,
    List<String> dimensionFacets, {
    bool keepScope = false,
  }) {
    final effectiveCategories = categories.isEmpty ? const ['/'] : categories;
    searchBloc.add(
      SetFacetsWithoutSearch([
        ...effectiveCategories,
        ...dimensionFacets,
      ], keepScope: keepScope),
    );
    searchBloc.add(const RerunSearch());
  }

  /// מוסיף/מסיר facet ממדי (ספרי יסוד/תקופה), שומר בהעדפות ומריץ חיפוש מחדש
  /// דרך המנוע יחד עם הקטגוריות הפעילות.
  void _toggleDimension(BuildContext context, String dimFacet) {
    final searchBloc = context.read<SearchBloc>();
    final state = searchBloc.state;
    final categories = FacetHelper.categoryFacetsOf(state.currentFacets);
    final dimensions = FacetHelper.dimensionFacetsOf(
      state.currentFacets,
    ).toSet();
    if (dimensions.contains(dimFacet)) {
      dimensions.remove(dimFacet);
    } else {
      dimensions.add(dimFacet);
    }
    SearchScopePreferences.saveDimensionFacets(dimensions);

    _dispatchCategoriesWithDimensions(
      searchBloc,
      categories,
      dimensions.toList()..sort(),
    );
  }

  /// מנקה את כל הסינון (קטגוריות + ממדים) — חזרה ל"כל הספרים".
  void _clearAllScope(BuildContext context) {
    final searchBloc = context.read<SearchBloc>();
    SearchScopePreferences.saveDimensionFacets(const {});
    _dispatchCategoriesWithDimensions(
      searchBloc,
      const ['/'],
      const [],
    );
  }

  /// שדה "איתור ספר" של החלונית.
  NavPanelSearchDelegate _searchDelegate() => NavPanelSearchDelegate(
    controller: _filterQuery,
    hintText: 'איתור ספר…',
    onChanged: _onQueryChanged,
    onClear: _clearFilter,
  );

  Widget _buildDimensionFilterButton() {
    return BlocBuilder<SearchBloc, SearchState>(
      buildWhen: (p, c) => p.currentFacets != c.currentFacets,
      builder: (context, state) => SearchDimensionFilterButton(
        selectedFacets: state.currentFacets,
        onToggle: (facet) => _toggleDimension(context, facet),
      ),
    );
  }

  ExternalSearchSummary? _extraRootsSource;
  List<SearchTreeExtraCategory> _extraRoots = const [];

  /// שורות הדלי החיצוני, נבנות מחדש רק כשהסיכום עצמו מתחלף. הדלי עשוי לשאת
  /// אלפי ספרים, וה-builder שמסביב רץ בכל פעימת חיפוש ובכל תו שמוקלד בשדה
  /// האיתור — שאז העץ כלל אינו מרונדר.
  List<SearchTreeExtraCategory> _extraRootsFor(ExternalSearchSummary summary) {
    if (identical(summary, _extraRootsSource)) return _extraRoots;
    _extraRootsSource = summary;
    _extraRoots = [
      SearchTreeExtraCategory(
        title: summary.otherCategoryTitle,
        facet: summary.otherCategoryFacet,
        count: summary.otherBooks,
        // ספרי הדלי מגיעים מהספק (רק כשצירף שמות לאינדקס); בלעדיהם הדלי
        // נשאר שורה שאי אפשר לפתוח.
        books: [
          for (final book in summary.namedOtherBooks)
            SearchTreeExtraBook(
              title: book.title,
              facet: summary.bookFacetOf(book.id),
              hits: book.hits,
            ),
        ],
      ),
    ];
    return _extraRoots;
  }

  /// תיקיית "הערות אישיות" בעץ. נשארת גלויה גם בספירה 0 כשהיא הסינון
  /// הפעיל — אחרת אין דרך לבטל אותו מהעץ.
  List<SearchTreeExtraCategory>? _personalNotesCategory(
    BuildContext context,
    SearchState search,
    PersonalNotesSearchCount? count,
  ) {
    final selected = search.currentFacets.contains(
      FacetHelper.personalNotesFacet,
    );
    final total =
        count != null && identical(count.snapshot, search.executedQuery)
        ? count.total
        : 0;
    if (total == 0 && !selected) return null;
    return [
      SearchTreeExtraCategory(
        title: context.settingsText('הערות אישיות'),
        facet: FacetHelper.personalNotesFacet,
        count: total,
      ),
    ];
  }

  Widget _buildFacetTree() {
    return BlocBuilder<LibraryBloc, LibraryState>(
      buildWhen: LibraryState.catalogChanged,
      builder: (context, libraryState) {
        if (libraryState.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }

        if (libraryState.error != null) {
          return OtzariaErrorState(
            title: CommonMessages.loadFailed,
            details: libraryState.error,
          );
        }

        return BlocBuilder<SearchBloc, SearchState>(
          // רק השדות שהעץ מציג; העץ קורא את isLoading רק יחד עם "אין תוצאות".
          // טקסט האיתור נקרא מה-controller — filterQuery מתאפס בכל copyWith.
          buildWhen: (p, c) =>
              p.facetCounts != c.facetCounts ||
              p.currentFacets != c.currentFacets ||
              p.isCounting != c.isCounting ||
              p.facetCountsPending != c.facetCountsPending ||
              !identical(p.executedQuery, c.executedQuery) ||
              (p.isLoading && p.results.isEmpty) !=
                  (c.isLoading && c.results.isEmpty) ||
              _filterQuery.text != _treeFilterQuery,
          builder: (context, searchState) {
            _treeFilterQuery = _filterQuery.text;
            final library = libraryState.library;
            if (library == null) {
              return const OtzariaErrorState(
                title: CommonMessages.noLibraryData,
                icon: OtzariaIcons.library_exclamation_24_regular,
              );
            }

            // ספירות ספק חיצוני (תוסף) מתמזגות לספירות העץ, ודלי
            // "עוד מ<מקור>" מוצג כקטגוריה סינתטית אחרי הקטגוריות.
            return ValueListenableBuilder<ExternalSearchSummary?>(
              valueListenable: widget.tab.externalSearchSummary,
              builder: (context, summary, _) {
                var counts = searchState.facetCounts;
                var extraRoots = const <SearchTreeExtraCategory>[];
                if (summary != null) {
                  counts = Map.of(counts);
                  summary.categoryBookCounts.forEach(
                    (path, bookCount) =>
                        FacetHelper.incrementFacetWithAncestors(
                          counts,
                          path,
                          bookCount,
                        ),
                  );
                  // הדלי מוצג גם בספירה 0 כשהוא (או ספר שתחתיו) הסינון
                  // הפעיל — אחרת אין דרך לבטל אותו מהעץ. הבחירה שורדת חיפוש
                  // חדש, וסיווג שונה עלול לרוקן את הדלי בדיוק אז.
                  final bucketFiltered = searchState.currentFacets.any(
                    (facet) =>
                        facet == summary.otherCategoryFacet ||
                        summary.bookIdOfFacet(facet) != null,
                  );
                  if (summary.otherBooks > 0 || bucketFiltered) {
                    FacetHelper.incrementFacet(counts, '/', summary.otherBooks);
                    extraRoots = _extraRootsFor(summary);
                  }
                }
                if ((searchState.isCounting ||
                        searchState.facetCountsPending) &&
                    counts.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }
                // הגדרת "תוצאות מ<מקור> קודמות/מאוחרות" קובעת גם את מיקום
                // הדלי החיצוני בעץ — בראשו או בסופו (ברירת המחדל).
                return BlocBuilder<SettingsBloc, SettingsState>(
                  buildWhen: (p, c) =>
                      p.externalResultsFirst != c.externalResultsFirst,
                  builder: (context, settingsState) {
                    return ValueListenableBuilder<PersonalNotesSearchCount?>(
                      valueListenable: widget.tab.personalNotesCount,
                      builder: (context, notesCount, _) {
                        final notes = _personalNotesCategory(
                          context,
                          searchState,
                          notesCount,
                        );
                        return SearchNavigationTree(
                          library: library,
                          facetCounts: counts,
                          selectedFacets: searchState.currentFacets,
                          expansion: _expansionState,
                          filterQuery: _filterQuery.text,
                          isLoading: searchState.isLoading,
                          hasResults: searchState.results.isNotEmpty,
                          onSetFacet: (facet) => _setFacet(context, facet),
                          onToggleFacet: (facet) =>
                              _handleFacetToggle(context, facet),
                          onToggleExpand: (path, isExpanded) => setState(() {
                            _expansionState[path] = !isExpanded;
                          }),
                          onClearAll: () => _clearAllScope(context),
                          extraRootCategories: [...?notes, ...extraRoots],
                          extraCategoriesFirst:
                              settingsState.externalResultsFirst,
                          rootHeaderAction: _buildDimensionFilterButton(),
                          scopeFacets: searchState.searchScopeFacets,
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final delegate = _searchDelegate();
    return NavPanelCollapsibleSearch(
      presentation: NavPanelSearchPresentation.persistent,
      delegate: delegate,
      child: _buildFacetTree(),
    );
  }
}

/// כפתור סינון בכותרת השורש — תפריט שטוח של מאפייני הספר (ספרי יסוד
/// ותקופות). סימון מרובה נשמר פתוח (closeOnActivate: false).
class SearchDimensionFilterButton extends StatelessWidget {
  const SearchDimensionFilterButton({
    super.key,
    required this.selectedFacets,
    required this.onToggle,
  });

  final Iterable<String> selectedFacets;
  final ValueChanged<String> onToggle;

  /// התקופות המוצעות לסינון. 'שאר מפרשים' לעולם לא מוטבעת, ו'תורה שבכתב'
  /// אינה תקופת פרשנות רלוונטית לסינון.
  static final List<String> _eraNames = [
    for (final era in CommentaryEra.values)
      if (era != CommentaryEra.other && era != CommentaryEra.torahShebichtav)
        era.hebrewName,
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dims = FacetHelper.dimensionFacetsOf(selectedFacets).toSet();
    final activeCount = dims.length;

    Widget checkItem(String label, String facet, {bool autofocus = false}) {
      final selected = dims.contains(facet);
      return MenuItemButton(
        autofocus: autofocus,
        closeOnActivate: false,
        leadingIcon: Icon(
          selected
              ? FluentIcons.checkbox_checked_24_filled
              : FluentIcons.checkbox_unchecked_24_regular,
          size: AppTokens.iconSM,
          color: selected ? cs.primary : cs.onSurfaceVariant,
        ),
        onPressed: () => onToggle(facet),
        child: Text(label),
      );
    }

    return MenuAnchor(
      menuChildren: [
        // פוקוס בתפריט כדי ש-Escape יסגור אותו (הלחיצה על הכפתור אינה מזיזה פוקוס).
        checkItem(
          'ספרי יסוד',
          FacetHelper.baseDimensionFacet,
          autofocus: true,
        ),
        for (final era in _eraNames)
          checkItem(era, FacetHelper.buildEraFacet(era)),
      ],
      builder: (context, controller, child) => SizedBox(
        width: 32,
        height: 32,
        child: IconButton(
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          tooltip: 'סינון לפי מאפיין',
          color: activeCount > 0 ? cs.primary : cs.onSurfaceVariant,
          icon: Badge.count(
            count: activeCount,
            isLabelVisible: activeCount > 0,
            backgroundColor: cs.primaryContainer,
            textColor: cs.onPrimaryContainer,
            child: const Icon(FluentIcons.filter_24_regular, size: 20),
          ),
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
        ),
      ),
    );
  }
}
