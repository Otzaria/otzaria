import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/history/utils/history_location_resolver.dart';
import 'package:otzaria/history/view/history_time.dart';
import 'package:otzaria/bookmarks/view/bookmark_screen.dart'
    show BookmarkDateGroups;
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/search/view/search_history_menu.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/bookmarks/utils/bookmark_search_aliases.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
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

/// מחיקת כל ההיסטוריה. פעולה בלתי הפיכה ולכן מאושרת בדיאלוג אזהרה.
Future<void> confirmClearAllHistory(BuildContext context) async {
  final bloc = context.read<HistoryBloc>();
  final scope = WorkspaceScope.of(context);
  final confirmed = await showWarningDialog(
    context: context,
    title: 'למחוק את כל ההיסטוריה?',
    content: scope.activeId == null
        ? 'כל רשומות ההיסטוריה יימחקו.'
        : 'יימחקו רשומות הקריאה של שולחן העבודה הנבחר, '
              'רשומות הקריאה המשותפות והיסטוריית החיפוש.',
    subtitle: 'לא ניתן לשחזר היסטוריה שנמחקה.',
    confirmText: 'מחק',
  );
  if (confirmed != true) return;
  bloc.add(ClearHistory(scope: scope));
  UiSnack.show(NotesMessages.allHistoryDeleted);
}

enum _HistoryTab { all, books, searches, closed }

class HistoryDialog extends StatelessWidget {
  const HistoryDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      size: AppDialogSize.large,
      fitTitle: true,
      // הגוף והריפוד כמו ב־upstream (הערת בעל הפרויקט 4.11, DD-11).
      backgroundColor: AppSurfaces.cardDialogBackground(context),
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      title: 'היסטוריה',
      icon: FluentIcons.history_24_regular,
      panelActions: [
        AppIconButton(
          size: AppIconButtonSize.small,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          icon: const Icon(FluentIcons.delete_24_regular),
          tooltip: context.settingsText('מחק את כל ההיסטוריה'),
          onPressed: () => confirmClearAllHistory(context),
        ),
      ],
      child: HistoryView(),
    );
  }
}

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
  _HistoryTab _tab = _HistoryTab.all;
  final _dateGroups = BookmarkDateGroups();
  final FocusNode _searchFocusNode = FocusNode();
  late final HistoryLocationResolver _locations;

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
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _openBook(
    BuildContext context,
    Bookmark bookmark, {
    String? targetTitle,
  }) {
    final tab = tabFromBookmark(
      bookmark,
      screenWidth: readingLayoutWidthOf(context),
    );

    context.read<TabsBloc>().add(
      OpenOrFocusTab(
        tab,
        targetTitle: targetTitle,
        matchHistorySlot:
            !bookmark.isSearch &&
            bookmark.targetKind == BookmarkTargetKind.book,
      ),
    );
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.reading));
    DialogPanelScope.dismissIfShown(context);
  }

  Widget? _getLeadingIcon(Book book, bool isSearch) {
    if (isSearch) {
      return const Icon(OtzariaIcons.search_24_regular);
    }
    if (book is! PdfBook && book is! TextBook) return null;
    return Icon(bookFormatIcon(book));
  }

  Widget _buildTabs(BuildContext context) {
    final tabs = {
      _HistoryTab.all: context.settingsText('הכול'),
      _HistoryTab.books: context.settingsText('ספרים'),
      _HistoryTab.searches: context.settingsText('חיפושים'),
      _HistoryTab.closed: context.settingsText('נסגרו לאחרונה'),
    };
    return Container(
      margin: const EdgeInsets.only(top: AppTokens.spaceXS),
      width: double.infinity,
      alignment: AlignmentDirectional.centerStart,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: DefaultTabController(
        key: ValueKey(_tab),
        length: tabs.length,
        initialIndex: _tab.index,
        animationDuration: Duration.zero,
        child: TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicator: UnderlineTabIndicator(
            borderSide: BorderSide(
              color: Theme.of(context).colorScheme.primary,
              width: 3,
            ),
          ),
          indicatorSize: TabBarIndicatorSize.label,
          labelStyle: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          unselectedLabelStyle: Theme.of(context).textTheme.bodySmall,
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceSM),
          labelPadding: const EdgeInsets.symmetric(
            horizontal: AppTokens.spaceSM,
          ),
          onTap: (index) => setState(() => _tab = _HistoryTab.values[index]),
          tabs: [for (final label in tabs.values) Tab(text: label, height: 30)],
        ),
      ),
    );
  }

  /// הכרטיסיות שנסגרו (כמו בתפריט חיפוש הכרטיסיות), בתוך חלונית ההיסטוריה.
  Widget _buildClosedTabs(BuildContext context) {
    return BlocBuilder<TabsBloc, TabsState>(
      builder: (context, _) => ItemsListView(
        key: const ValueKey('closedTabs'),
        items: context.read<TabsBloc>().recentlyClosedTabs,
        belowSearch: _buildTabs(context),
        titleBuilder: (item) => (item as OpenedTab).title,
        searchKeyBuilder: (item) => (item as OpenedTab).title,
        leadingIconBuilder: (_) =>
            const Icon(FluentIcons.arrow_undo_24_regular),
        onItemTap: (ctx, item, _) {
          ctx.read<TabsBloc>().add(RestoreClosedTab(item as OpenedTab));
          ctx.read<NavigationBloc>().add(
            const NavigateToScreen(Screen.reading),
          );
          DialogPanelScope.dismissIfShown(ctx);
        },
        onDelete: null,
        onClearAll: (_) {},
        hintText: 'חפש בהיסטוריה...',
        searchIcon: OtzariaIcons.search_in_history_24_regular,
        emptyText: 'לא נסגרו כרטיסיות',
        notFoundText: 'לא נמצאו תוצאות',
        clearAllText: '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = DialogPanelScope.isCompactList(context);
    if (compact && _tab == _HistoryTab.closed) return _buildClosedTabs(context);
    final library = context.select<LibraryBloc?, Library?>(
      (bloc) => bloc?.state.library,
    );
    if (!identical(library, _library)) {
      _library = library;
      _scopeTreeRequestedFor = null;
      _locations.invalidate();
    }
    return BlocBuilder<HistoryBloc, HistoryState>(
      builder: (context, state) {
        // רשימות ומפות בתוך Bookmark ניתנות לשינוי גם בלי להחליף את הרשומה.
        // כל בנייה מה-state מתחילה snapshot חדש; בניות פנימיות של הרשימה חולקות אותו.
        _searchDisplayKeys = Expando<Object>();
        _searchDisplays.clear();

        // בחלונית שגובהה לפי התוכן, מחוון שממלא את הגובה היה פותח אותה
        // גדולה ומכווץ אותה בסוף הטעינה. רשימה שכבר טעונה נשארת על המסך.
        final shrink = DialogPanelScope.isShrinkToContent(context);
        if (state is HistoryLoading && !(shrink && state.history.isNotEmpty)) {
          const spinner = Center(child: CircularProgressIndicator());
          return shrink ? const SizedBox(height: 140, child: spinner) : spinner;
        }

        if (state is HistoryError) {
          return OtzariaErrorState(
            title: CommonMessages.loadFailed,
            details: state.message,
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

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              fit: DialogPanelScope.isShrinkToContent(context)
                  ? FlexFit.loose
                  : FlexFit.tight,
              child: ItemsListView(
                searchFocusNode: _searchFocusNode,
                items: state.history,
                additionalFilter: (item) {
                  final bookmark = item as Bookmark;
                  if (!isVisible(bookmark)) return false;
                  return switch (compact ? _tab : _HistoryTab.all) {
                    _HistoryTab.books => !bookmark.isSearch,
                    _HistoryTab.searches => bookmark.isSearch,
                    _ => true,
                  };
                },
                belowSearch: compact ? _buildTabs(context) : null,
                groupKeyBuilder: compact
                    ? (item) => _dateGroups.keyFor((item as Bookmark).createdAt)
                    : null,
                groupTitleBuilder: compact
                    ? (item) =>
                          _dateGroups.labelFor((item as Bookmark).createdAt)
                    : null,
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
                onItemTap: (ctx, item, originalIndex) {
                  if (item.isSearch) {
                    final tabsBloc = ctx.read<TabsBloc>();
                    final semantic = (item as Bookmark).semanticSearch;
                    if (semantic != null) {
                      tabsBloc.add(
                        AddTab(
                          SemanticSearchTab(
                            options: semantic.options,
                            lockedBookFacet: semantic.lockedBookFacet,
                            runOnFirstShow: true,
                          ),
                        ),
                      );
                      ctx.read<NavigationBloc>().add(
                        const NavigateToScreen(Screen.search),
                      );
                      DialogPanelScope.dismissIfShown(ctx);
                      return;
                    }
                    final scopeFacets =
                        (item.searchScopeFacets != null &&
                            item.searchScopeFacets!.isNotEmpty)
                        ? List<String>.from(item.searchScopeFacets!)
                        : const ['/'];
                    // ה-configuration מוזרקת בבנייה ולא דרך events אחרי AddTab,
                    // אחרת snapshot השמירה מצלם advanced והמצב אובד בהפעלה הבאה.
                    final searchTab = SearchingTab(
                      'חיפוש',
                      null,
                      initialConfiguration: item.restoredSearchConfiguration
                          .copyWith(
                            currentFacets:
                                item.searchFilterFacets ?? scopeFacets,
                            searchScopeFacets: scopeFacets,
                          ),
                    );

                    // Restore search query and options
                    searchTab.queryController.text = item.book.title;
                    searchTab.negativeQueryController.text =
                        item.negativeSearchText ?? '';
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
                    tabsBloc.add(AddTab(searchTab));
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
                        negativeAlternativeWords:
                            searchTab.negativeAlternativeWords,
                        negativeSearchOptions: searchTab
                            .effectiveNegativeSearchOptions(
                              query: searchTab.negativeQueryController.text,
                            ),
                      ),
                    );

                    // Navigate to search screen
                    ctx.read<NavigationBloc>().add(
                      const NavigateToScreen(Screen.search),
                    );
                    DialogPanelScope.dismissIfShown(ctx);
                    return;
                  }
                  _openBook(
                    ctx,
                    item,
                    targetTitle: item.ref,
                  );
                },
                onDelete: (ctx, originalIndex) {
                  ctx.read<HistoryBloc>().add(
                    RemoveHistory(
                      originalIndex,
                      bookmark: state.history[originalIndex],
                    ),
                  );
                  UiSnack.show(NotesMessages.historyEntryDeleted);
                },
                onClearAll: confirmClearAllHistory,
                hintText: 'חפש בהיסטוריה...',
                searchIcon: OtzariaIcons.search_in_history_24_regular,
                emptyText: 'אין היסטוריה',
                notFoundText: 'לא נמצאו תוצאות',
                clearAllText: 'מחק את כל ההיסטוריה',
                leadingIconBuilder: (item) =>
                    _getLeadingIcon(item.book, item.isSearch),
                // פריט חיפוש מציג ככותרת את השאילתה המפורמטת (אפשרויות
                // ומרווחים); ההגדרות הכלליות והקטגוריות יורדות לכותרת המשנה
                // כדי שלא ייראו כחלק מהשאילתה. פריט קריאה מציג את שם הספר.
                titleBuilder: (item) => (item.isSearch as bool)
                    ? item.ref as String
                    : item.book.title as String,
                titleSpanBuilder: (item) =>
                    searchTitleSpan(context, item as Bookmark),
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
              ),
            ),
          ],
        );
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
