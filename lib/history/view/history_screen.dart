import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/history/utils/history_location_resolver.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/search/view/search_history_menu.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/view/history_time.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/bookmarks/utils/bookmark_date_groups.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/bookmarks/utils/bookmark_search_aliases.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_header.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/inline_confirm.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

/// משחזר אפשרויות חיפוש שההיסטוריה שומרת תמיד פר-מילה. אפשרויות אחידות
/// מוחזרות למצב הגלובלי — אחרת הצ'יפים בדיאלוג העריכה מוצגים כבויים למרות
/// שהחיפוש עצמו רץ איתן.
void _restoreSearchOptions({
  required Map<String, Map<String, bool>>? saved,
  required Map<String, Map<String, bool>> perWord,
  required Map<String, bool> global,
  required ValueNotifier<bool> useGlobal,
}) {
  perWord.clear();
  global.clear();
  final savedOptions = saved ?? const <String, Map<String, bool>>{};
  final uniform = SearchQueryBuilder.globalOptionsFromPerWord(savedOptions);
  if (uniform != null) {
    global.addAll(uniform);
    useGlobal.value = true;
  } else {
    perWord.addAll(savedOptions);
    useGlobal.value = false;
  }
}

/// חיווי הגדרות החיפוש הכלליות (מ-[Bookmark.searchConfiguration]) לתצוגה
/// בכותרת המשנה של פריט היסטוריה. null כשאין הגדרות לא-ברירתיות או בפריט ישן.
String? _searchSettingsLabel(Map<String, dynamic>? config) {
  if (config == null) return null;
  final label = formatGeneralSearchSettings(
    SearchConfiguration.fromMap(config),
  );
  return label.isEmpty ? null : label;
}

enum _HistoryTab { all, books, searches, closed }

/// תוכן חלונית ההיסטוריה שנפתחת מפס הכותרת.
class HistoryView extends StatefulWidget {
  const HistoryView({super.key, this.createLocationResolver});

  @visibleForTesting
  final HistoryLocationResolver Function()? createLocationResolver;

  @override
  State<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<HistoryView> {
  static const _searchDisplayCapacity = 24;
  var _searchDisplayKeys = Expando<Object>();
  final _searchDisplays = <Object, ({String? subtitle, String? tooltip})>{};
  Library? _library;
  Library? _scopeTreeRequestedFor;
  late final HistoryLocationResolver _locations;
  _HistoryTab _tab = _HistoryTab.all;
  final _dateGroups = BookmarkDateGroups(periodCount: 5);
  InlineConfirm? _confirm;

  /// החיפוש נשמר במעבר בין הלשוניות.
  final _listKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _locations =
        widget.createLocationResolver?.call() ?? HistoryLocationResolver();
    _locations.addListener(_locationsChanged);
  }

  void _locationsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _locations.dispose();
    super.dispose();
  }

  void _open(BuildContext context, Object item, {bool inBackground = false}) {
    final tabs = context.read<TabsBloc>();
    var screen = Screen.reading;
    if (item is OpenedTab) {
      tabs.add(RestoreClosedTab(item));
    } else {
      final bookmark = item as Bookmark;
      if (bookmark.isSearch) {
        screen = Screen.search;
        _openSearch(tabs, bookmark, inBackground: inBackground);
      } else {
        tabs.add(
          OpenOrFocusTab(
            tabFromBookmark(
              bookmark,
              screenWidth: readingLayoutWidthOf(context),
            ),
            targetTitle: bookmark.ref,
            matchHistorySlot: bookmark.targetKind == BookmarkTargetKind.book,
            inBackground: inBackground,
          ),
        );
      }
    }
    // שחזור כרטיסייה שנסגרה תמיד עובר אליה.
    if (inBackground && item is! OpenedTab) return;
    context.read<NavigationBloc>().add(NavigateToScreen(screen));
    TitleBarFlyoutController.of(context).closeAfterOpening();
  }

  void _openSearch(
    TabsBloc tabs,
    Bookmark item, {
    required bool inBackground,
  }) {
    final semantic = item.semanticSearch;
    if (semantic != null) {
      tabs.add(
        AddTab(
          SemanticSearchTab(
            options: semantic.options,
            lockedBookFacet: semantic.lockedBookFacet,
            runOnFirstShow: true,
          ),
          inBackground: inBackground,
        ),
      );
      return;
    }
    final scopeFacets =
        (item.searchScopeFacets != null && item.searchScopeFacets!.isNotEmpty)
        ? List<String>.from(item.searchScopeFacets!)
        : const ['/'];
    // ה-configuration מוזרקת בבנייה ולא דרך events אחרי AddTab,
    // אחרת snapshot השמירה מצלם advanced והמצב אובד בהפעלה הבאה.
    final searchTab = SearchingTab(
      'חיפוש',
      null,
      initialConfiguration: item.restoredSearchConfiguration.copyWith(
        currentFacets: item.searchFilterFacets ?? scopeFacets,
        searchScopeFacets: scopeFacets,
      ),
    );

    // Restore search query and options
    searchTab.queryController.text = item.book.title;
    searchTab.negativeQueryController.text = item.negativeSearchText ?? '';
    _restoreSearchOptions(
      saved: item.searchOptions,
      perWord: searchTab.searchOptions,
      global: searchTab.globalSearchOptions,
      useGlobal: searchTab.useGlobalSearchOptions,
    );
    searchTab.alternativeWords.clear();
    searchTab.alternativeWords.addAll(
      item.alternativeWords ?? {},
    );
    searchTab.spacingValues.clear();
    searchTab.spacingValues.addAll(item.spacingValues ?? {});
    _restoreSearchOptions(
      saved: item.negativeSearchOptions,
      perWord: searchTab.negativeSearchOptions,
      global: searchTab.negativeGlobalSearchOptions,
      useGlobal: searchTab.useGlobalNegativeSearchOptions,
    );
    searchTab.negativeAlternativeWords.clear();
    searchTab.negativeAlternativeWords.addAll(
      item.negativeAlternativeWords ?? {},
    );
    searchTab.negativeSpacingValues.clear();
    searchTab.negativeSpacingValues.addAll(
      item.negativeSpacingValues ?? {},
    );
    // פריט שנשמר תחת חוקי-פיצול ישנים של המנוע ימופה
    // למילים הלא-נכונות — עדיף לנקות מאשר לזלוג.
    searchTab.dropStalePerWordStateIfNeeded();

    searchTab.updateTitleFromAppliedQuery(
      searchTab.queryController.text,
    );
    // AddTab רק אחרי שכל מצב הטאב מולא — saveTabs מצלם אותו כאן
    tabs.add(AddTab(searchTab, inBackground: inBackground));
    searchTab.searchBloc.add(
      UpdateSearchQuery(
        searchTab.queryController.text,
        negativeQuery: searchTab.negativeQueryController.text,
        customSpacing: searchTab.spacingValues,
        alternativeWords: searchTab.alternativeWords,
        // האפקטיביות ולא הפר-מיליות: במצב גלובלי משוחזר הן
        // מורחבות מהמפה הגלובלית לכל מילה.
        searchOptions: searchTab.effectiveSearchOptions(
          query: searchTab.queryController.text,
        ),
        negativeCustomSpacing: searchTab.negativeSpacingValues,
        negativeAlternativeWords: searchTab.negativeAlternativeWords,
        negativeSearchOptions: searchTab.effectiveNegativeSearchOptions(
          query: searchTab.negativeQueryController.text,
        ),
      ),
    );
  }

  void _askClearAll(BuildContext context) {
    final scope = WorkspaceScope.of(context);
    setState(
      () => _confirm = InlineConfirm(
        title: 'למחוק את כל ההיסטוריה?',
        message: scope.activeId == null
            ? 'כל רשומות ההיסטוריה יימחקו. לא ניתן לשחזר היסטוריה שנמחקה.'
            : 'יימחקו רשומות הקריאה של שולחן העבודה הנבחר, רשומות הקריאה '
                  'המשותפות והיסטוריית החיפוש. לא ניתן לשחזר היסטוריה שנמחקה.',
        onCancel: _closeConfirm,
        onConfirm: () {
          context.read<HistoryBloc>().add(ClearHistory(scope: scope));
          _closeConfirm();
          UiSnack.show(NotesMessages.allHistoryDeleted);
        },
      ),
    );
  }

  void _closeConfirm() => setState(() => _confirm = null);

  Widget? _getLeadingIcon(Book book, bool isSearch) {
    if (isSearch) {
      return const Icon(OtzariaIcons.search_24_regular);
    }
    if (book is! PdfBook && book is! TextBook) return null;
    return Icon(bookFormatIcon(book));
  }

  @override
  Widget build(BuildContext context) {
    final library = context.select<LibraryBloc?, Library?>(
      (bloc) => bloc?.state.library,
    );
    if (!identical(library, _library)) {
      _library = library;
      _scopeTreeRequestedFor = null;
      _locations.invalidate();
    }
    final docked = TitleBarFlyoutScope.maybeOf(context)?.isDocked ?? false;
    final closed = _tab == _HistoryTab.closed;
    return ListPanelBody(
      fill: docked,
      confirm: _confirm,
      header: TitleBarFlyoutHeader(
        title: context.settingsText('היסטוריה'),
        actions: [
          TitleBarFlyoutButton(
            icon: FluentIcons.delete_24_regular,
            tooltip: context.settingsText(
              closed ? 'נקה את הרשימה' : 'נקה את כל ההיסטוריה',
            ),
            onPressed: closed
                ? () => context.read<TabsBloc>().add(
                    const ClearRecentlyClosedTabs(),
                  )
                : () => _askClearAll(context),
          ),
        ],
      ),
      child: closed
          ? BlocBuilder<TabsBloc, TabsState>(
              builder: (context, _) => _buildClosedTabs(context, docked),
            )
          : BlocBuilder<HistoryBloc, HistoryState>(
              builder: (context, state) => _buildHistory(
                context,
                state,
                docked,
              ),
            ),
    );
  }

  Widget _buildTabs(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    primary: false,
    padding: const EdgeInsets.fromLTRB(
      AppTokens.spaceSM,
      AppTokens.spaceSM,
      AppTokens.spaceSM,
      0,
    ),
    child: Row(
      spacing: AppTokens.spaceXS,
      children: [
        for (final (index, label) in const [
          'הכול',
          'ספרים',
          'חיפושים',
          'נסגרו לאחרונה',
        ].indexed)
          _buildTab(context, _HistoryTab.values[index], label),
      ],
    ),
  );

  Widget _buildTab(BuildContext context, _HistoryTab tab, String label) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isSelected = tab == _tab;
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: isSelected ? cs.secondaryContainer : Colors.transparent,
        borderRadius: AppTokens.borderRadiusAll,
        child: InkWell(
          borderRadius: AppTokens.borderRadiusAll,
          hoverColor: AppSurfaces.hoverRow(cs),
          onTap: () => setState(() {
            _tab = tab;
            _confirm = null;
          }),
          child: Container(
            constraints: const BoxConstraints(minHeight: AppTokens.spaceXL),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
            child: Text(
              context.settingsText(label),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: isSelected ? FontWeight.w600 : null,
                color: isSelected
                    ? AppSurfaces.onSelectedTheme(theme).colorScheme.onSurface
                    : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// גובה קבוע וקטן, כדי שהחלונית לא תיפתח גדולה ותתכווץ בסוף הטעינה.
  Widget _buildMessage(bool docked, Widget child) =>
      docked ? child : SizedBox(height: 200, child: child);

  Widget _buildClosedTabs(BuildContext context, bool docked) => ItemsListView(
    key: _listKey,
    items: context.read<TabsBloc>().recentlyClosedTabs,
    shrinkWrap: !docked,
    belowSearch: _buildTabs(context),
    titleBuilder: (item) => (item as OpenedTab).title,
    searchKeyBuilder: (item) => (item as OpenedTab).title,
    leadingIconBuilder: (_) => const Icon(FluentIcons.arrow_undo_24_regular),
    onItemTap: (context, item, _) => _open(context, item as OpenedTab),
    onItemOpenInBackground: (context, item, _) =>
        _open(context, item as OpenedTab, inBackground: true),
    hintText: 'חיפוש בהיסטוריה',
    searchIcon: OtzariaIcons.search_in_history_24_regular,
    emptyText: 'לא נסגרו כרטיסיות',
    notFoundText: 'לא נמצאו תוצאות',
  );

  Widget _buildHistory(BuildContext context, HistoryState state, bool docked) {
    // רשימות ומפות בתוך Bookmark ניתנות לשינוי גם בלי להחליף את הרשומה.
    // כל בנייה מה-state מתחילה snapshot חדש; בניות פנימיות של הרשימה חולקות אותו.
    _searchDisplayKeys = Expando<Object>();
    _searchDisplays.clear();

    // רענון של רשימה שכבר נטענה משאיר אותה על המסך.
    if (state is HistoryLoading && state.history.isEmpty) {
      return _buildMessage(docked, const LoadingIndicator());
    }
    if (state is HistoryError) {
      return _buildMessage(
        docked,
        OtzariaErrorState(
          isCompact: true,
          title: CommonMessages.loadFailed,
          details: state.message,
        ),
      );
    }

    final scope = WorkspaceScope.of(context, listen: true);
    bool isVisible(Bookmark bookmark) =>
        bookmark.isSearch ||
        scope.isVisible(
          bookmark.workspaceId,
          legacyName: bookmark.workspaceName,
        );
    _locations.prepare(state.history.where(isVisible));

    return ItemsListView(
      key: _listKey,
      items: state.history,
      shrinkWrap: !docked,
      belowSearch: _buildTabs(context),
      additionalFilter: (item) {
        final bookmark = item as Bookmark;
        return switch (_tab) {
              _HistoryTab.books => !bookmark.isSearch,
              _HistoryTab.searches => bookmark.isSearch,
              _ => true,
            } &&
            isVisible(bookmark);
      },
      groupKeyBuilder: (item) =>
          _dateGroups.keyFor((item as Bookmark).createdAt),
      groupTitleBuilder: (item) =>
          _dateGroups.labelFor((item as Bookmark).createdAt),
      groupWhileSearching: false,
      trailingTextBuilder: (item) =>
          historyTimeLabel((item as Bookmark).createdAt),
      searchAliasesBuilder: bookmarkSearchAliases,
      searchTitleBuilder: bookmarkSearchTitle,
      searchKeyBuilder: (item) {
        final bookmark = item as Bookmark;
        final reference = _locations.referenceFor(bookmark);
        return [
          bookmark.ref,
          if (reference != bookmark.ref) reference,
          ?bookmark.semanticSearch?.options.query,
          ?bookmark.workspaceName,
        ].join(' ');
      },
      onItemTap: (context, item, _) => _open(context, item as Bookmark),
      onItemOpenInBackground: (context, item, _) =>
          _open(context, item as Bookmark, inBackground: true),
      actionsBuilder: (context, item) => [
        CompactRowAction(
          icon: FluentIcons.delete_24_regular,
          tooltip: context.settingsText('מחק'),
          isDestructive: true,
          onPressed: () {
            context.read<HistoryBloc>().add(
              RemoveHistory(
                state.history.indexOf(item as Bookmark),
                bookmark: item,
              ),
            );
            UiSnack.show(NotesMessages.historyEntryDeleted);
          },
        ),
      ],
      hintText: 'חיפוש בהיסטוריה',
      searchIcon: OtzariaIcons.search_in_history_24_regular,
      emptyText: 'אין היסטוריה',
      notFoundText: 'לא נמצאו תוצאות',
      leadingIconBuilder: (item) => _getLeadingIcon(item.book, item.isSearch),
      // פריט חיפוש מציג ככותרת את השאילתה המפורמטת (אפשרויות
      // ומרווחים); ההגדרות הכלליות והקטגוריות יורדות לכותרת המשנה
      // כדי שלא ייראו כחלק מהשאילתה. פריט קריאה מציג את שם הספר.
      titleBuilder: (item) => (item.isSearch as bool)
          ? item.ref as String
          : item.book.title as String,
      titleSpanBuilder: (item) => searchTitleSpan(context, item as Bookmark),
      subtitleBuilder: (item) {
        if (item.isSearch as bool) {
          return _searchDisplay(item as Bookmark).subtitle;
        }
        return bookmarkLocationSubtitle(
          item,
          reference: _locations.referenceFor(item),
        );
      },
      subtitleTooltipBuilder: (item) {
        if (!(item.isSearch as bool)) return null;
        return _searchDisplay(item as Bookmark).tooltip;
      },
    );
  }

  ({String? subtitle, String? tooltip}) _searchDisplay(Bookmark item) {
    // המפתח חלש כדי שהמטמון ישמור רק מחרוזות, בלי להחזיק ספרים ורשימות facets.
    final key = _searchDisplayKeys[item] ??= Object();
    final cached = _searchDisplays.remove(key);
    if (cached != null) {
      _searchDisplays[key] = cached;
      return cached;
    }

    final segments = <String>[];
    final semantic = item.semanticSearch?.options;
    if (semantic != null) {
      segments.add(
        semantic.includeLexical
            ? kSemanticSourceBothLabel
            : kSemanticSourceSemanticLabel,
      );
      if (semantic.groupIdenticalText) segments.add('איחוד טקסטים זהים');
    }
    final settings = _searchSettingsLabel(item.searchConfiguration);
    if (settings != null) segments.add('הגדרות: $settings');
    final filter = item.searchFilterFacets;
    final facets = semantic?.facets ?? filter ?? item.searchScopeFacets;
    String? tooltip;
    if (filter != null && filter.isEmpty) {
      segments.add('ללא ספרים מסומנים');
    } else if (facets != null && facets.isNotEmpty) {
      final allNames = _facetDisplayNames(facets);
      final displayed = allNames.length > 2
          ? '${allNames.take(2).join(', ')}...'
          : allNames.join(', ');
      if (allNames.length > 2) {
        tooltip = [
          ...segments,
          'בקטגוריות: ${allNames.join(', ')}',
        ].join('  •  ');
      }
      segments.add('בקטגוריות: $displayed');
    }
    final display = (
      subtitle: segments.isEmpty ? null : segments.join('  •  '),
      tooltip: tooltip,
    );
    _searchDisplays[key] = display;
    if (_searchDisplays.length > _searchDisplayCapacity) {
      _searchDisplays.remove(_searchDisplays.keys.first);
    }
    return display;
  }

  /// שמות היקף החיפוש להצגה. מפתח ספר ('id:5') נפתר לכותרת מעץ ההיקף; אם
  /// העץ טרם נבנה, הוא נבנה במנות והרשימה מתרעננת כשהוא מוכן.
  List<String> _facetDisplayNames(List<String> facets) {
    final library = _library;
    final tree = library == null ? null : ScopeTree.cachedFor(library);
    return facets.map((facet) {
      final name = ScopeTree.facetDisplayName(
        facet,
        tree: tree,
        allowLegacyFallback: false,
      );
      if (name != null) return name;
      if (!facet.split('/').any((segment) => segment.isNotEmpty)) return facet;
      if (tree == null && library != null) _requestScopeTree(library);
      return 'ספר';
    }).toList();
  }

  void _requestScopeTree(Library library) {
    if (identical(_scopeTreeRequestedFor, library)) return;
    _scopeTreeRequestedFor = library;
    ScopeTree.fromLibraryAsync(library).then((_) {
      if (mounted && identical(library, _library)) setState(() {});
    });
  }
}
